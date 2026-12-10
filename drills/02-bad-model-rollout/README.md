# Drill 02: a broken model version is rolled out

**Scenario.** A new model release points at weights that do not exist (a typo in the file name, a model not yet uploaded). This is the most likely bad deploy for an inference platform: new model versions ship far more often than new infrastructure.

**Hypothesis.** The new pods never pass their `startupProbe`. Because the rollout uses `maxUnavailable: 0`, the old pods keep serving. Users see nothing. `ModelRolloutStuck` opens a ticket after the 10 min progress deadline, and the fix is a `git revert`.

## Run (GitOps, through git like a real change)

```bash
git switch -c drill/bad-model
sed -i 's/qwen2.5-0.5b-instruct-q4_k_m.gguf/qwen2.5-0.5b-instruct-DOES-NOT-EXIST.gguf/' \
  deploy/apps/model-backend/deployment.yaml
git commit -am "drill 02: roll out a model file that does not exist"
git push -u origin drill/bad-model
# point the model-backend Application at the branch for the drill:
kubectl -n argocd patch application model-backend --type merge \
  -p '{"spec":{"source":{"targetRevision":"drill/bad-model"}}}'
make drill-02     # watches the rollout and prints what to look for
```

**Roll back** the way you would in production:

```bash
kubectl -n argocd patch application model-backend --type merge \
  -p '{"spec":{"source":{"targetRevision":"main"}}}'
git switch main && git branch -D drill/bad-model && git push origin --delete drill/bad-model
```

## Signals to expect

- New pod: `CrashLoopBackOff` or `startupProbe` failures. `kubectl logs` shows the 404 from Hugging Face.
- Old pods: still `Running`/`Ready`. Request rate and TTFT on the dashboard stay flat.
- After `progressDeadlineSeconds: 600`: the Deployment condition `Progressing=False` fires `ModelRolloutStuck` (warning, not a page, because users are not affected).

## What the first version got wrong (and the fix in git)

| Before | Problem | Fix |
|---|---|---|
| `strategy: Recreate` (common for model servers, because two copies rarely fit in GPU memory) | Old pods are killed *before* the new one is ready. A broken model means a full outage. | `RollingUpdate` with `maxSurge: 1`, `maxUnavailable: 0`, and one pod's worth of headroom kept on purpose |
| No alert on stuck rollouts | A broken rollout could sit unnoticed for days, blocking the next release | `ModelRolloutStuck` on `kube_deployment_status_condition` |

## Record your run

| Measure | Value |
|---|---|
| User-facing 5xx during drill | ___ |
| Time until `ModelRolloutStuck` fired | ___ min |
| Time from revert to healthy | ___ s |
