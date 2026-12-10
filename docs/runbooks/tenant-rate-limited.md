# Runbook: TenantHeavilyRateLimited

**What it means.** More than half of one tenant's requests get `429`. The platform is working as designed (other tenants are protected), but this customer is unhappy or misconfigured.

## Steps

1. Check that it is real demand and not a retry storm: does the client honour `Retry-After`? A tight retry loop shows as a constant high request rate.
   ```logql
   sum by (code) (count_over_time({app="gateway"} | json | tenant="<tenant>" [5m]))
   ```
2. Tell the account owner. A quota increase is a business decision, not an on-call one.
3. Never raise a quota during an incident without checking backend headroom first (saturation panel).
