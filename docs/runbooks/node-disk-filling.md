# Runbook: NodeDiskWillFillIn6Hours

**What it means.** At the current write rate, the root filesystem of a node will be full within 6 hours. At `DiskPressure` the kubelet starts evicting pods.

## Find the writer

```bash
# on the node (kind: docker exec -it <node> bash, AWS: aws ssm start-session)
du -xh --max-depth=2 /var/log/pods | sort -h | tail
du -xh --max-depth=2 /var/lib/containerd | sort -h | tail
crictl images | sort -k4 -h | tail        # old model / image layers
```

| Writer | Action |
|---|---|
| One pod's logs | Find its owner, lower the log level. Kubelet rotation caps the file, so check Loki's volume too. |
| Loki chunks | Check `retention_period` and that the compactor runs. |
| Images / model cache | `crictl rmi --prune`; check `imageGCHighThresholdPercent`. |

Rehearsed in [drill 03](../../drills/03-disk-full-logs/README.md).
