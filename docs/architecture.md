# Architecture

```
                 clients / k6
                      |
                      v
   +--------------- Kubernetes (kubeadm-style, Cilium, no kube-proxy) ----------------+
   |                                                                                  |
   |  Gateway API (Cilium Envoy) --> inference gateway (FastAPI, 2+ replicas)          |
   |                                   - API key auth (SHA-256 hashed)                |
   |                                   - per-tenant request + token buckets           |
   |                                   - SLIs: requests by code, TTFT, tokens         |
   |                                   |                                              |
   |                                   v                                              |
   |                        model backend (llama.cpp server, 2 replicas,              |
   |                        OpenAI-compatible API, /metrics)                          |
   |                                                                                  |
   |  monitoring: Prometheus + Alertmanager (SLO burn-rate rules), Grafana,            |
   |              Loki (single binary) <- Grafana Alloy DaemonSet                     |
   |  platform:   Argo CD (app of apps), Kyverno (admission), Sealed Secrets          |
   +----------------------------------------------------------------------------------+
        ^                                              ^
        | kind (runs locally)                          | Terraform: VPC, NAT instance, internal NLB,
        |                                              | EC2 control plane, worker ASGs (CPU Spot mix, GPU 0)
```

## Request path

1. Client calls `POST /v1/chat/completions` with `Authorization: Bearer <key>`.
2. Envoy (Gateway API) routes `/v1/*` to the `gateway` Service. The CiliumNetworkPolicy only admits traffic from the ingress identity and Prometheus.
3. The gateway hashes the key, finds the tenant, checks both buckets. Over quota: `429` + `Retry-After`.
4. The request is proxied to `model-backend`; streaming responses are relayed line by line and TTFT is recorded on the first chunk.
5. Token usage from the response is charged to the tenant's token bucket and exported as `gateway_tokens_total` (the billing signal).

## Why the gateway is where SLIs are measured

It is the closest point to the user that we control. Backend metrics miss requests that failed before reaching the model (auth, network policy, no ready endpoints), and those count against users too.

## Reliability mechanisms

| Failure | Mechanism | Rehearsed in |
|---|---|---|
| Node dies | 2 model replicas spread across nodes, 30s eviction toleration, PDBs | drill 01 |
| Bad model version | RollingUpdate `maxUnavailable: 0`, startup/readiness probes, `ModelRolloutStuck`, git revert | drill 02 |
| Log flood | kubelet log rotation, Loki retention + ingestion limits, `predict_linear` disk alert | drill 03 |
| Noisy tenant | per-tenant request/token buckets, 429 excluded from SLO, `TenantHeavilyRateLimited` ticket | drill 04 |
| Insecure manifest | Kyverno enforce in `inference` (+ PSS `restricted`), kube-linter + `kyverno test` in CI | CI |

## Production gaps (deliberately out of scope)

- 3-node control plane, etcd snapshots to S3, `kubeadm upgrade` runbook
- Distributed rate limiting (ADR 003)
- TLS on the public Gateway (ADR 004)
- Loki in simple-scalable mode on S3; Prometheus long-term storage (Thanos/Mimir)
- GPU node pool with the NVIDIA GPU operator (ADR 002)
