import json

import httpx
import pytest
from fastapi.testclient import TestClient

from app.config import hash_key
from app.ratelimit import TenantLimiter

API_KEY = "test-key-123"


@pytest.fixture()
def client(monkeypatch):
    monkeypatch.setenv(
        "TENANTS_JSON",
        json.dumps({hash_key(API_KEY): {"name": "acme", "tpm": 1000, "rpm": 2}}),
    )
    from app.main import app

    def backend(request: httpx.Request) -> httpx.Response:
        if request.url.path == "/health":
            return httpx.Response(200, json={"status": "ok"})
        body = json.loads(request.content)
        if body.get("stream"):
            sse = (
                'data: {"choices":[{"delta":{"content":"Bon"}}]}\n\n'
                'data: {"choices":[{"delta":{"content":"jour"}}],'
                '"usage":{"prompt_tokens":5,"completion_tokens":2}}\n\n'
                "data: [DONE]\n\n"
            )
            return httpx.Response(200, text=sse, headers={"content-type": "text/event-stream"})
        return httpx.Response(
            200,
            json={"choices": [{"message": {"content": "Bonjour"}}],
                  "usage": {"prompt_tokens": 5, "completion_tokens": 1}},
        )

    with TestClient(app) as c:
        app.state.client = httpx.AsyncClient(
            transport=httpx.MockTransport(backend), base_url="http://backend"
        )
        yield c


def auth():
    return {"authorization": f"Bearer {API_KEY}"}


def test_rejects_missing_key(client):
    r = client.post("/v1/chat/completions", json={"messages": []})
    assert r.status_code == 401
    assert "x-request-id" in r.headers


def test_rejects_wrong_key(client):
    r = client.post("/v1/chat/completions", json={}, headers={"authorization": "Bearer nope"})
    assert r.status_code == 401


def test_proxies_non_streaming(client):
    r = client.post("/v1/chat/completions", json={"messages": []}, headers=auth())
    assert r.status_code == 200
    assert r.json()["usage"]["completion_tokens"] == 1


def test_proxies_streaming(client):
    r = client.post("/v1/chat/completions", json={"stream": True, "messages": []}, headers=auth())
    assert r.status_code == 200
    assert "data: [DONE]" in r.text


def test_rate_limit_returns_429_with_retry_after(client):
    for _ in range(2):
        assert client.post("/v1/chat/completions", json={}, headers=auth()).status_code == 200
    r = client.post("/v1/chat/completions", json={}, headers=auth())
    assert r.status_code == 429
    assert int(r.headers["retry-after"]) >= 1


def test_invalid_json(client):
    r = client.post("/v1/chat/completions", content=b"{not json", headers=auth())
    assert r.status_code == 400


def test_health_and_ready(client):
    assert client.get("/healthz").status_code == 200
    assert client.get("/readyz").status_code == 200


def test_metrics_exposed(client):
    client.post("/v1/chat/completions", json={}, headers=auth())
    body = client.get("/metrics").text
    assert "gateway_requests_total" in body
    assert "gateway_time_to_first_token_seconds" in body


def test_token_bucket_refills():
    now = [0.0]
    limiter = TenantLimiter(clock=lambda: now[0])
    assert limiter.try_acquire("t", rpm=1, tpm=100) == (True, 0.0)
    allowed, retry = limiter.try_acquire("t", rpm=1, tpm=100)
    assert not allowed and retry == pytest.approx(60.0)
    now[0] = 60.0
    assert limiter.try_acquire("t", rpm=1, tpm=100)[0]


def test_token_debt_blocks_tenant():
    now = [0.0]
    limiter = TenantLimiter(clock=lambda: now[0])
    assert limiter.try_acquire("t", rpm=100, tpm=60)[0]
    limiter.charge_tokens("t", tpm=60, tokens=120)  # big answer -> bucket at -60
    assert not limiter.try_acquire("t", rpm=100, tpm=60)[0]
