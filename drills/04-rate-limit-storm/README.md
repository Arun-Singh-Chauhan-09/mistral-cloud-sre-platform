# Drill 04: a noisy neighbour floods the API

**Scenario.** One customer starts a batch job and sends 10x its normal traffic. Every tenant shares the same model capacity, so without isolation one customer's burst becomes every customer's latency incident.

**Hypothesis.** Per-tenant request and token buckets in the gateway return `429` with `Retry-After` to the noisy tenant only. The steady tenant keeps > 99% success and p95 TTFT < 2s. Because 429s are excluded from the availability SLO, no page fires; `TenantHeavilyRateLimited` opens a ticket (a sales conversation, not an incident).

## Run

```bash
make drill-04     # same as `make load`: acme steady at 1 rps, noisy ramps to 5 rps (quota: 0.5 rps)
```

## Signals to expect

- Dashboard "429 rate-limited/s by tenant": only `noisy`.
- "Time to first token": p95 stays flat for `acme`.
- k6 thresholds `checks{tenant:acme} > 99%` and `p(95) < 2s` pass.
- Logs: `{app="gateway"} | json | tenant="noisy" | code="429"`.

## Design notes and known limits

| Decision | Trade-off |
|---|---|
| Limits charged on **tokens**, not only requests | One request can cost 10 tokens or 4 000. Token buckets match the real cost of GPU time. |
| Token usage is charged *after* the response | A single huge request can overshoot the quota once; the tenant then carries a negative balance until it refills. |
| Buckets are in-memory per gateway replica | With 2 replicas the effective limit is 2x. Production: Redis or a central quota service (see `docs/adr/003-in-memory-rate-limits.md`). |

## Record your run

| Measure | Value |
|---|---|
| acme success rate | ___ % |
| acme p95 TTFT | ___ s |
| noisy share of 429 | ___ % |
