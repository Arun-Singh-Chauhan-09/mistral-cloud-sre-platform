# Runbook: ModelBackendDown

**What it means.** No gateway replica can reach `/health` on the model backend. All inference traffic fails with 502.

## Triage

```bash
kubectl -n inference get pods -l app.kubernetes.io/name=model-backend -o wide
kubectl -n inference describe pod <pod>          # events: OOMKilled? probe failures? Pending?
kubectl -n inference logs <pod> --previous       # crash reason
kubectl -n inference get endpointslices -l kubernetes.io/service-name=model-backend
```

| Symptom | Likely cause | Action |
|---|---|---|
| `Pending` | No node with free CPU/memory, or a node is down | `kubectl describe pod`; check `kubectl get nodes` |
| `OOMKilled` | Context size x parallel slots exceeds the memory limit | Raise the memory limit or lower `--ctx-size` / `--parallel` |
| Crash on start, 404 in logs | Model file name wrong | Revert the model change in git ([drill 02](../../drills/02-bad-model-rollout/README.md)) |
| Pods Ready but gateway says down | Network policy or DNS | `hubble observe --to-label app.kubernetes.io/name=model-backend --verdict DROPPED` |
