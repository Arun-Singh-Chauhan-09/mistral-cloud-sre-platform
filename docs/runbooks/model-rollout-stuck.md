# Runbook: ModelRolloutStuck

**What it means.** A Deployment in `inference` exceeded its `progressDeadlineSeconds`: the new pods never became Ready. With `maxUnavailable: 0` the old version is still serving, so this is a ticket, not a page.

## Steps

1. Which change? `kubectl -n inference rollout history deploy/<name>` and Argo CD history.
2. Why is the new pod failing? `kubectl -n inference logs <newest pod>`, `describe` for probe failures.
3. Fix forward or revert **in git**. Do not `kubectl rollout undo`: Argo CD self-heal would re-apply the broken commit.
4. Confirm the old ReplicaSet is scaled down only after the new one is Ready.

Rehearsed in [drill 02](../../drills/02-bad-model-rollout/README.md).
