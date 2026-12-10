# Runbook: SLOErrorBudgetBurnFast / Slow (slo="availability")

**What it means.** More than the allowed share of chat completion requests are failing with 5xx. `critical` = at this rate 2% of the monthly error budget is gone in 1h (or 5% in 6h): page. `warning` = slow burn, handle during working hours.

**User impact.** Customers get errors from `/v1/chat/completions`.

## Triage (first 5 minutes)

1. **Is it everyone or one tenant?** Grafana > *Inference API - SLOs* > "Requests/s by status code", then switch the `tenant` variable.
2. **Gateway or backend?**
   - `502` = gateway could not reach the model: go to [model-backend-down](model-backend-down.md).
   - `5xx` returned *by* the model (500/503): the backend is up but failing; check its logs.
3. **Did something change?** Argo CD > *History* for `gateway` and `model-backend`. Most incidents follow a change.
   ```bash
   kubectl -n argocd get applications
   kubectl -n inference rollout history deploy/model-backend
   ```
4. **Logs for one failing request:**
   ```logql
   {namespace="inference", app="gateway"} | json | code >= 500
   ```
   Click the `request_id` to see the full path of that request.

## Mitigate

| Cause | Action |
|---|---|
| Bad deploy | Revert the commit in git (Argo CD self-heals to it). Emergency only: `argocd app rollback <app>` + disable auto-sync, then fix git. |
| Backend overloaded (queueing, timeouts) | Scale `model-backend`; lower the heaviest tenant's quota temporarily. |
| Node failure | See [drill 01](../../drills/01-node-loss/README.md); cordon the node, check pods rescheduled. |

## After

Open a postmortem from [the template](../postmortems/TEMPLATE.md) if more than 5% of the monthly budget was consumed.
