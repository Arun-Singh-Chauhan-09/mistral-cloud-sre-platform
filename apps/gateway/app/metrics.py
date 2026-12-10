"""Prometheus metrics. Names follow <namespace>_<subsystem>_<name>_<unit>."""

from prometheus_client import Counter, Gauge, Histogram

REQUESTS = Counter(
    "gateway_requests_total",
    "Inference requests by tenant, route and HTTP status code.",
    ["tenant", "route", "code"],
)

REQUEST_DURATION = Histogram(
    "gateway_request_duration_seconds",
    "End-to-end request duration seen by the gateway.",
    ["route"],
    buckets=(0.1, 0.25, 0.5, 1, 2, 4, 8, 15, 30, 60, 120),
)

# Time to first token: the latency users actually feel on streaming APIs.
TTFT = Histogram(
    "gateway_time_to_first_token_seconds",
    "Time from request received to first byte streamed back from the model.",
    ["route"],
    buckets=(0.05, 0.1, 0.25, 0.5, 1, 1.5, 2, 3, 5, 10),
)

TOKENS = Counter(
    "gateway_tokens_total",
    "Tokens processed, split by prompt/completion, per tenant (billing signal).",
    ["tenant", "type"],
)

RATE_LIMITED = Counter(
    "gateway_rate_limited_total",
    "Requests rejected with 429 per tenant.",
    ["tenant"],
)

IN_FLIGHT = Gauge(
    "gateway_in_flight_requests",
    "Requests currently being proxied to the model backend.",
)

BACKEND_UP = Gauge(
    "gateway_backend_up",
    "1 if the last readiness probe reached the model backend, else 0.",
)
