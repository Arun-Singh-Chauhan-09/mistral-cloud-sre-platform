# ADR 003: In-memory, per-replica rate limits in the gateway

**Status:** accepted for the lab, to be replaced in production

## Context

Tenants must be isolated: one customer's burst must not raise latency for everyone (drill 04). Limits need to be on tokens as well as requests, because the cost of a request varies about 1000x with prompt and completion length.

## Decision

Two token buckets per tenant (requests/min, tokens/min) held in each gateway process. Token usage is charged after the response, using the `usage` block from the backend (or one token per SSE chunk if the stream reports none).

## Consequences

- (+) Zero extra dependencies, no network call on the hot path, simple to test (`tests/test_gateway.py`).
- (-) With N replicas the effective limit is N x the configured value, and the HPA changes N.
- (-) Limits reset when a pod restarts.

**Production path:** a shared store (Redis with a Lua token-bucket script, or Envoy's global rate-limit service) keyed by tenant, with a local fallback so a Redis outage degrades to per-replica limits instead of failing open or closed.
