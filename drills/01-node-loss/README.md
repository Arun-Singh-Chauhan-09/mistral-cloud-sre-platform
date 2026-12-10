# Drill 01: a worker node disappears

**Scenario.** A bare-metal or EC2 node dies (hardware fault, kernel panic, Spot reclaim). On kind we simulate it by stopping the node's container, so the kubelet stops heartbeating, exactly like a host that loses power.

**Hypothesis.** One model replica keeps serving. The gateway's readiness only fails if *no* backend answers, so the availability SLO should see a short error spike at most, not an outage.

## Run

```bash
make drill-01          # stops the node hosting a model-backend pod, waits, starts it again
```

Watch at the same time:

```bash
kubectl get nodes -w
kubectl -n inference get pods -o wide -w
# Grafana -> "Inference API - SLOs and golden signals"
```

with `make load` running in another terminal so there is traffic to measure.

## Signals to expect

| Time | Signal |
|---|---|
| ~40s | node `NotReady` (kubelet heartbeat timeout) |
| +30s | pods on the node get evicted (`tolerationSeconds: 30` on the model pods) |
| next | replacement pod `Pending -> ContainerCreating`, model download, `startupProbe` passes |
| during | 5xx only for requests that were in flight on the dead node; `SLOErrorBudgetBurnFast` should **not** fire |

## What the first version got wrong (and the fix in git)

| Before | Problem | Fix |
|---|---|---|
| `replicas: 1` | Node loss = full outage until reschedule + model download | `replicas: 2` + `topologySpreadConstraints` across nodes |
| default tolerations (300s) | A dead node keeps its pods "Running" for 5 min, so nothing gets rescheduled | `tolerationSeconds: 30` for `not-ready` / `unreachable` |
| `emptyDir` model cache | Each new pod downloads the weights again | Accepted for the lab. Production: node-local NVMe cache or a pre-pulled model image |

## Record your run

Fill this in after running it, then copy it into `docs/postmortems/01-node-loss.md`.

| Measure | Value |
|---|---|
| Node NotReady after | ___ s |
| Replacement pod Ready after | ___ s |
| 5xx during the drill | ___ requests (___ % of total) |
| Error budget consumed | ___ % |
