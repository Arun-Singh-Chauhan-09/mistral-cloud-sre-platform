# Runbook: ModelBackendSaturated

**What it means.** Requests wait in llama.cpp's queue (`llamacpp:requests_deferred`) because all parallel slots are busy. TTFT is rising; the latency SLO will start burning soon.

## Steps

1. Confirm it is demand, not slowness: compare `rate(gateway_requests_total[5m])` with last week.
2. Short term: `kubectl -n inference scale deploy/model-backend --replicas=<n+1>`, then commit the same number to git.
3. If one tenant drives it: lower its quota in the tenants secret.
4. Capacity plan: tokens/s per replica (`llamacpp:predicted_tokens_seconds`) x replicas must stay above the peak token rate with ~30% headroom.
