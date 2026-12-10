# mistral-cloud-sre-platform

**Running an LLM inference API the way an SRE team would:** self-managed Kubernetes (kubeadm-style, no EKS), a tenant-aware inference gateway, SLOs with multi-window burn-rate alerts, GitOps, admission policies, and four failure drills with runbooks.

> Personal proof-of-work project written for the *Site Reliability Engineer, Mistral Cloud* application.
> **Not affiliated with, endorsed by, or using any code from Mistral AI.** The model served here is an open-weight Qwen 0.5B model on CPU (see [ADR 002](docs/adr/002-cpu-inference-for-the-demo.md)).

[![ci-app](https://github.com/Arun-Singh-Chauhan-09/mistral-cloud-sre-platform/actions/workflows/ci-app.yml/badge.svg)](.github/workflows/ci-app.yml)
[![ci-k8s](https://github.com/Arun-Singh-Chauhan-09/mistral-cloud-sre-platform/actions/workflows/ci-k8s.yml/badge.svg)](.github/workflows/ci-k8s.yml)
[![ci-iac](https://github.com/Arun-Singh-Chauhan-09/mistral-cloud-sre-platform/actions/workflows/ci-iac.yml/badge.svg)](.github/workflows/ci-iac.yml)

---

## The problem

An inference API has reliability problems a normal web API does not have:

- **Latency users feel is time to first token**, not request duration. A 30-second streamed answer is fine; 5 seconds of silence before it is not.
- **Request cost varies ~1000x** with prompt and answer length, so fair sharing between customers has to be on tokens, not requests.
- **Model rollouts are the riskiest change**: big artefacts, slow start-up, and often no room in (GPU) memory to run old and new side by side.
- **Capacity sits on bare metal / GPU clouds**, so the team owns nodes, control plane and networking itself.

This repo builds a small platform that handles each of those, then breaks it on purpose to prove it.

## Architecture

```mermaid
flowchart LR
  C[Clients / k6] --> GW[Gateway API<br/>Cilium Envoy]
  subgraph K8s["Kubernetes: kubeadm-style, Cilium, no kube-proxy"]
    GW --> G[Inference gateway<br/>FastAPI: auth, token quotas, SLIs]
    G --> M[Model backend<br/>llama.cpp, 2 replicas]
    P[Prometheus + Alertmanager<br/>SLO burn-rate rules] -.scrape.-> G
    P -.scrape.-> M
    A[Alloy] -.logs.-> L[Loki]
    GR[Grafana] --- P
    GR --- L
    AR[Argo CD app-of-apps] -.reconciles.-> K8s
    KY[Kyverno] -.admission.-> K8s
  end
  TF[Terraform: VPC, NAT instance,<br/>internal NLB, EC2 CP, worker ASGs] -.AWS.-> K8s
  KIND[kind 1 CP + 2 workers] -.local.-> K8s
```

Details: [docs/architecture.md](docs/architecture.md).

| Layer | Choice | Why |
|---|---|---|
| Cluster | **kubeadm on EC2** (Terraform), **kind** locally | Bare-metal operating model: we own bootstrap, join tokens, CNI, upgrades. [ADR 001](docs/adr/001-kubeadm-on-ec2-not-eks.md) |
| Network | Cilium (kube-proxy replacement, Gateway API, Hubble) | One component for CNI, L7 routing and flow visibility. [ADR 004](docs/adr/004-gateway-api-instead-of-ingress-nginx.md) |
| Gateway | Python / FastAPI | API key auth (hashed), per-tenant **request + token** buckets, streaming relay, TTFT metric |
| Model | llama.cpp server, Qwen2.5-0.5B Q4 | OpenAI-compatible, Prometheus metrics, runs on a laptop |
| Metrics / alerts | kube-prometheus-stack | SLOs as generated recording rules + multi-window burn-rate alerts |
| Logs | Loki + Grafana Alloy | JSON logs with `request_id`, click-through from Grafana |
| Delivery | Argo CD app-of-apps with sync waves | Git is the only way to change the cluster, so rollback is `git revert` |
| Policy | Kyverno + Pod Security `restricted` | Bad manifests are rejected at admission and in CI |
| Supply chain | Trivy, Checkov, kube-linter, kubeconform, cosign keyless, SBOM, Renovate, gitleaks | Security checks run before merge, not after an incident |

## SLOs

Measured at the gateway (closest point to the user that we control), for `POST /v1/chat/completions`:

| SLO | Target (30d) | Bad event |
|---|---|---|
| Availability | 99.5% | response is 5xx (429 and other 4xx are not counted) |
| Latency | 95% | time to first token >= 2s |

Alerts follow the Google SRE Workbook multi-window, multi-burn-rate pattern. A page fires at 14.4x burn over 1h/5m or 6x over 6h/30m; a ticket fires at 3x over 1d/2h or 1x over 3d/6h. Rules are **generated** by [`scripts/gen_slo_rules.py`](scripts/gen_slo_rules.py), and CI fails if the committed YAML drifts from the generator. Every alert links to a [runbook](docs/runbooks/).

## Failure drills

Each drill has a hypothesis, the signals to watch, the config that was wrong in the first version, the fix now in git, and a table to record measured results.

| # | Failure | What it proves |
|---|---|---|
| [01](drills/01-node-loss/README.md) | Worker node dies | 2 spread replicas + 30s eviction toleration (default is 300s) keep serving |
| [02](drills/02-bad-model-rollout/README.md) | Broken model version via GitOps | `maxUnavailable: 0` keeps the old model serving (vs `Recreate` = outage); `ModelRolloutStuck`; fix by `git revert` |
| [03](drills/03-disk-full-logs/README.md) | Log flood fills the disk | `predict_linear` warns before `DiskPressure`; Loki retention + ingestion limits |
| [04](drills/04-rate-limit-storm/README.md) | Noisy neighbour, 10x its quota | Token buckets isolate tenants; the steady tenant keeps its SLO; no page, just a ticket |

## Found by the pipeline

Not every break was planned:

- **48 fixable HIGH CVEs in the base image.** The first gateway image used `distroless/python3-debian12`. Trivy failed the build: glibc, expat, krb5 and libpython3.11 were behind Debian's security updates. The image is now `python:3.12-slim` with OS patches applied at build time, pip removed from the runtime, non-root, read-only root filesystem. Trivy still blocks any fixable HIGH/CRITICAL. Lesson: "distroless" reduces attack surface but does not guarantee patches; scan results decide, not the image's reputation.
- **PDBs without `unhealthyPodEvictionPolicy`.** kube-linter flagged it: with the default, a crash-looping pod counts against the budget and can block `kubectl drain` during node maintenance. Both PDBs now set `AlwaysAllow`.

## Run it locally

Needs: Docker, kind, kubectl, helm (and k6 for load tests). About 8 GB free RAM.

```bash
make kind-up        # kind + Cilium + Argo CD; Argo CD then syncs everything else (~10 min first time)
make smoke          # one chat completion through Gateway API -> gateway -> model
make load           # two tenants, one of them noisy
make drill-01       # ...drill-04
make kind-down
```

Grafana: `kubectl -n monitoring port-forward svc/kube-prometheus-stack-grafana 3000:80`, then open the dashboard *Inference API - SLOs and golden signals*.

## AWS (code only, never applied)

`infra/terraform/envs/aws` builds the same cluster on EC2 in `eu-central-1`:

- private subnets only, **NAT instance** (t4g.nano) instead of a NAT Gateway, free S3 gateway endpoint, VPC flow logs (rejects) encrypted with a CMK
- **internal NLB** for the API server; control plane on EC2 bootstrapped with `kubeadm init` + Cilium
- workers in an **ASG with Spot/On-Demand mix** (1 on-demand base) and capacity rebalancing; a **GPU pool** defined with 0 nodes, tainted `nvidia.com/gpu`
- workers join with a 24h kubeadm token that the control plane publishes to **SSM Parameter Store** (SecureString) and refreshes every 12h. IAM allows the CP to write only that one parameter and workers to read only that one.
- **no SSH**: SSM Session Manager; IMDSv2 with hop limit 1; encrypted gp3 volumes; AWS Budget alert

It is **validated, linted and security-scanned in CI only** (`terraform validate`, tflint, Trivy, Checkov, Infracost on PRs when a key is configured). I chose not to pay for a running cluster for a demo.

## Repository layout

```
apps/gateway/            FastAPI gateway, tests, hardened Dockerfile
deploy/argocd/           root app + child Applications (sync waves)
deploy/charts/gateway/   Helm chart (PDB, HPA, ServiceMonitor, CiliumNetworkPolicy, HTTPRoute)
deploy/apps/             model-backend, namespaces + Gateway
deploy/platform/         values for kube-prometheus-stack, Loki, Alloy, Cilium
observability/           generated SLO rules, cause-based alerts, Grafana dashboard
policies/kyverno/        admission policies + `kyverno test` cases
infra/terraform/         network + cluster modules, envs/aws
infra/kind/              local cluster definition
drills/                  four failure drills (run.sh + README)
docs/                    architecture, ADRs, runbooks, postmortem template
```

## Known limits

Listed on purpose. Knowing what is missing is part of the job.

- Rate limits are per gateway replica ([ADR 003](docs/adr/003-in-memory-rate-limits.md)).
- Single control plane in the Terraform; production needs 3 plus etcd snapshots ([ADR 001](docs/adr/001-kubeadm-on-ec2-not-eks.md)).
- No TLS on the lab Gateway ([ADR 004](docs/adr/004-gateway-api-instead-of-ingress-nginx.md)).
- CPU inference only ([ADR 002](docs/adr/002-cpu-inference-for-the-demo.md)).
- Helm chart versions in Argo CD use major-version ranges; Renovate is configured to pin and bump them.

## Author

Arun Singh Chauhan, DevOps / Cloud Engineer, Berlin. [LinkedIn](https://www.linkedin.com/in/arun-singh-chauhan-4aa91b143)
