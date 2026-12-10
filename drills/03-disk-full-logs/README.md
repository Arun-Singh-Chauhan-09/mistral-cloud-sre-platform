# Drill 03: a log flood fills the node disk

**Scenario.** A debug log level left on in production, or a crash loop that logs a stack trace every second. On bare metal there is no "just attach a bigger volume", so the disk fills, the kubelet hits `DiskPressure`, and it starts evicting pods, including healthy model servers.

**Hypothesis.** `NodeDiskWillFillIn6Hours` (a `predict_linear` alert, not a static threshold) warns before `DiskPressure`. Container log rotation and Loki retention keep the damage bounded.

## Run

```bash
make drill-03     # starts a pod that writes ~5 MB/s of logs on one worker for 10 min
```

Watch:

- Grafana > Node Exporter / Nodes > disk space on that worker
- `kubectl describe node <worker> | grep -A5 Conditions`
- Loki ingestion: `sum(rate(loki_distributor_bytes_received_total[1m]))`

## Signals to expect

- Node filesystem usage climbs. `predict_linear` crosses zero and `NodeDiskWillFillIn6Hours` fires (warning) well before eviction.
- Kubelet container-log rotation (default 10 MiB x 5 files per container) caps the raw log file size, so most growth shows up in Loki's PVC.
- Loki's ingestion rate limit (8 MB/s) protects Loki itself; anything above it is dropped with 429s from Loki to Alloy.
- On kind, the node disk is your laptop disk. If it has more than 40% free, the alert's second condition keeps it quiet. The growth rate is still visible, and you can temporarily raise `0.4` to see it fire.

## What the first version got wrong (and the fix in git)

| Before | Problem | Fix |
|---|---|---|
| Loki `retention_period` unset | Chunks are kept forever, so Loki's volume only ever grows | `retention_period: 72h` + compactor retention (`deploy/platform/loki.yaml`) |
| Static "disk > 90%" alert | Fires too late on a fast flood, and pages for slow, harmless growth | `predict_linear` over 1h, projected 6h ahead |
| No ingestion limits | One noisy pod can starve logging for the whole cluster | `ingestion_rate_mb` / `ingestion_burst_size_mb` / `max_line_size` |

## Record your run

| Measure | Value |
|---|---|
| Disk growth rate | ___ MB/min |
| Time from start to `NodeDiskWillFillIn6Hours` | ___ min |
| Any pod evictions? | yes / no |
