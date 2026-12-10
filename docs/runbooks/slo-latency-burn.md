# Runbook: SLOErrorBudgetBurnFast / Slow (slo="latency")

**What it means.** Too many requests wait more than 2s for their first token (TTFT).

**User impact.** Chat feels frozen; streaming clients may time out.

## Triage

1. **Queueing?** "Saturation" panel: if `backend queued` > 0 for minutes, the model has no free slots. That is capacity, not a bug.
2. **One tenant sending huge prompts?** Long prompts mean slow prefill and high TTFT for everyone sharing the slot.
   ```promql
   topk(3, sum by (tenant) (rate(gateway_tokens_total{type="prompt"}[5m])))
   ```
3. **Node CPU throttled / noisy neighbour on the node?** Node exporter dashboard, CPU steal and throttling.

## Mitigate

- Add model replicas (or nodes, via the worker ASG on AWS).
- Temporarily lower the token quota (`tpm`) of the tenant driving prompt volume.
- Long term: separate pools for long-context and short-context traffic, or a priority queue per tier.
