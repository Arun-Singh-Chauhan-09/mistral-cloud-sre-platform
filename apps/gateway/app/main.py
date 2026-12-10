"""Inference gateway: the thin, reliability-focused layer in front of the model.

Responsibilities (and nothing else):
  * authenticate API keys (hashed) and map them to tenants
  * per-tenant request + token rate limits (429 with Retry-After)
  * proxy OpenAI-compatible calls to the model backend, streaming included
  * emit the SLIs we alert on: availability, latency, time to first token
  * structured JSON logs with a request id that is returned to the caller
"""

from __future__ import annotations

import contextlib
import json
import logging
import time
import uuid
from collections.abc import AsyncIterator
from contextlib import asynccontextmanager

import httpx
from fastapi import FastAPI, HTTPException, Request, Response
from fastapi.responses import JSONResponse, StreamingResponse
from prometheus_client import CONTENT_TYPE_LATEST, generate_latest

from . import metrics
from .config import Settings, Tenant, hash_key
from .ratelimit import TenantLimiter

ROUTE = "/v1/chat/completions"


class JsonFormatter(logging.Formatter):
    def format(self, record: logging.LogRecord) -> str:
        payload = {
            "ts": self.formatTime(record, "%Y-%m-%dT%H:%M:%S%z"),
            "level": record.levelname.lower(),
            "msg": record.getMessage(),
            "logger": record.name,
        }
        payload.update(getattr(record, "extra_fields", {}))
        return json.dumps(payload)


handler = logging.StreamHandler()
handler.setFormatter(JsonFormatter())
log = logging.getLogger("gateway")
log.addHandler(handler)
log.setLevel(logging.INFO)
log.propagate = False


def log_event(msg: str, **fields) -> None:
    log.info(msg, extra={"extra_fields": fields})


@asynccontextmanager
async def lifespan(app: FastAPI):
    app.state.settings = Settings.from_env()
    app.state.limiter = TenantLimiter()
    app.state.client = httpx.AsyncClient(
        base_url=app.state.settings.backend_url,
        timeout=httpx.Timeout(app.state.settings.request_timeout_s, connect=3.0),
    )
    log_event("gateway started", tenants=len(app.state.settings.tenants))
    yield
    await app.state.client.aclose()


app = FastAPI(title="inference-gateway", lifespan=lifespan, docs_url=None, redoc_url=None)


def authenticate(request: Request) -> Tenant:
    auth = request.headers.get("authorization", "")
    if not auth.lower().startswith("bearer "):
        raise HTTPException(status_code=401, detail="missing bearer token")
    tenant = request.app.state.settings.tenants.get(hash_key(auth[7:].strip()))
    if tenant is None:
        raise HTTPException(status_code=401, detail="invalid api key")
    return tenant


@app.get("/healthz")
async def healthz() -> dict:
    # Liveness: the process is up. Never depends on the backend,
    # otherwise a backend outage restarts every gateway pod.
    return {"status": "ok"}


@app.get("/readyz")
async def readyz(request: Request) -> Response:
    # Readiness: only take traffic if the model backend answers.
    try:
        r = await request.app.state.client.get("/health", timeout=2.0)
        ok = r.status_code == 200
    except httpx.HTTPError:
        ok = False
    metrics.BACKEND_UP.set(1 if ok else 0)
    return JSONResponse({"backend": "up" if ok else "down"}, status_code=200 if ok else 503)


@app.get("/metrics")
async def prometheus_metrics() -> Response:
    return Response(generate_latest(), media_type=CONTENT_TYPE_LATEST)


@app.post(ROUTE)
async def chat_completions(request: Request) -> Response:
    started = time.perf_counter()
    request_id = request.headers.get("x-request-id") or str(uuid.uuid4())
    settings: Settings = request.app.state.settings

    try:
        tenant = authenticate(request)
    except HTTPException as exc:
        metrics.REQUESTS.labels("unknown", ROUTE, str(exc.status_code)).inc()
        return JSONResponse({"error": exc.detail}, status_code=exc.status_code,
                            headers={"x-request-id": request_id})

    body = await request.body()
    if len(body) > settings.max_body_bytes:
        metrics.REQUESTS.labels(tenant.name, ROUTE, "413").inc()
        return JSONResponse({"error": "request body too large"}, status_code=413,
                            headers={"x-request-id": request_id})
    try:
        payload = json.loads(body)
    except json.JSONDecodeError:
        metrics.REQUESTS.labels(tenant.name, ROUTE, "400").inc()
        return JSONResponse({"error": "invalid json"}, status_code=400,
                            headers={"x-request-id": request_id})

    limiter: TenantLimiter = request.app.state.limiter
    allowed, retry_after = limiter.try_acquire(
        tenant.name, tenant.requests_per_minute, tenant.tokens_per_minute
    )
    if not allowed:
        metrics.RATE_LIMITED.labels(tenant.name).inc()
        metrics.REQUESTS.labels(tenant.name, ROUTE, "429").inc()
        return JSONResponse(
            {"error": "rate limit exceeded"},
            status_code=429,
            headers={"retry-after": str(max(1, int(retry_after + 0.5))), "x-request-id": request_id},
        )

    client: httpx.AsyncClient = request.app.state.client
    upstream_req = client.build_request(
        "POST", ROUTE, json=payload, headers={"x-request-id": request_id}
    )

    metrics.IN_FLIGHT.inc()
    try:
        upstream = await client.send(upstream_req, stream=True)
    except httpx.HTTPError as exc:
        metrics.IN_FLIGHT.dec()
        metrics.REQUESTS.labels(tenant.name, ROUTE, "502").inc()
        log_event("backend unreachable", request_id=request_id, tenant=tenant.name,
                  error=type(exc).__name__)
        return JSONResponse({"error": "model backend unavailable"}, status_code=502,
                            headers={"x-request-id": request_id})

    code = str(upstream.status_code)

    def finish(prompt_tokens: int, completion_tokens: int) -> None:
        metrics.IN_FLIGHT.dec()
        duration = time.perf_counter() - started
        metrics.REQUESTS.labels(tenant.name, ROUTE, code).inc()
        metrics.REQUEST_DURATION.labels(ROUTE).observe(duration)
        metrics.TOKENS.labels(tenant.name, "prompt").inc(prompt_tokens)
        metrics.TOKENS.labels(tenant.name, "completion").inc(completion_tokens)
        limiter.charge_tokens(tenant.name, tenant.tokens_per_minute, prompt_tokens + completion_tokens)
        log_event(
            "request completed",
            request_id=request_id, tenant=tenant.name, code=int(code),
            duration_ms=round(duration * 1000, 1),
            prompt_tokens=prompt_tokens, completion_tokens=completion_tokens,
            stream=bool(payload.get("stream")),
        )

    if not payload.get("stream"):
        raw = await upstream.aread()
        await upstream.aclose()
        metrics.TTFT.labels(ROUTE).observe(time.perf_counter() - started)
        usage: dict = {}
        with contextlib.suppress(json.JSONDecodeError, AttributeError):
            usage = json.loads(raw).get("usage", {}) or {}
        finish(int(usage.get("prompt_tokens", 0)), int(usage.get("completion_tokens", 0)))
        return Response(raw, status_code=upstream.status_code,
                        media_type="application/json", headers={"x-request-id": request_id})

    async def relay() -> AsyncIterator[bytes]:
        first = True
        prompt_tokens = completion_tokens = 0
        chunks = 0
        try:
            async for line in upstream.aiter_lines():
                if first:
                    metrics.TTFT.labels(ROUTE).observe(time.perf_counter() - started)
                    first = False
                if line.startswith("data: ") and line != "data: [DONE]":
                    chunks += 1
                    with contextlib.suppress(json.JSONDecodeError, AttributeError):
                        usage = json.loads(line[6:]).get("usage") or {}
                        prompt_tokens = int(usage.get("prompt_tokens", prompt_tokens))
                        completion_tokens = int(usage.get("completion_tokens", completion_tokens))
                yield (line + "\n").encode()
        finally:
            await upstream.aclose()
            # If the backend did not report usage, one SSE chunk ~ one token.
            finish(prompt_tokens, completion_tokens or chunks)

    return StreamingResponse(relay(), status_code=upstream.status_code,
                             media_type="text/event-stream", headers={"x-request-id": request_id})
