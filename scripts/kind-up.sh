#!/usr/bin/env bash
# Bootstrap the local cluster. Only the pieces that must exist before GitOps
# can run are installed imperatively (CNI, Argo CD, the tenants Secret);
# everything else is reconciled by Argo CD from deploy/argocd.
set -euo pipefail

CLUSTER=inference-sre
CILIUM_VERSION="${CILIUM_VERSION:-1.17.6}"
GATEWAY_API_VERSION="${GATEWAY_API_VERSION:-v1.2.1}"
ARGOCD_CHART_VERSION="${ARGOCD_CHART_VERSION:-^8.0.0}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"

need() { command -v "$1" >/dev/null || { echo "missing tool: $1" >&2; exit 1; }; }
for t in kind kubectl helm docker; do need "$t"; done

if ! kind get clusters | grep -qx "$CLUSTER"; then
  kind create cluster --config "$ROOT/infra/kind/cluster.yaml"
fi

echo "==> Gateway API CRDs ($GATEWAY_API_VERSION)"
kubectl apply -f "https://github.com/kubernetes-sigs/gateway-api/releases/download/${GATEWAY_API_VERSION}/standard-install.yaml"

echo "==> Cilium $CILIUM_VERSION"
helm repo add cilium https://helm.cilium.io/ >/dev/null 2>&1 || true
helm repo add argo https://argoproj.github.io/argo-helm >/dev/null 2>&1 || true
helm repo update >/dev/null
helm upgrade --install cilium cilium/cilium --version "$CILIUM_VERSION" \
  --namespace kube-system -f "$ROOT/deploy/platform/cilium-kind.yaml" --wait
kubectl wait --for=condition=Ready nodes --all --timeout=300s

echo "==> Gateway image (built locally, loaded into the kind nodes)"
docker build -t gateway:dev "$ROOT/apps/gateway"
kind load docker-image gateway:dev --name "$CLUSTER"

echo "==> Tenants secret"
"$ROOT/scripts/seed-tenants.sh"

echo "==> Argo CD"
helm upgrade --install argocd argo/argo-cd --version "$ARGOCD_CHART_VERSION" \
  --namespace argocd --create-namespace \
  --set configs.params."server\.insecure"=true \
  --set dex.enabled=false --wait
kubectl apply -f "$ROOT/deploy/argocd/root.yaml"

cat <<EOF

Done. Argo CD is now syncing the platform (first sync takes ~5-10 min,
the model download is the slowest part). Watch it with:

  kubectl -n argocd get applications -w

Argo CD UI : kubectl -n argocd port-forward svc/argocd-server 8081:80
             password: kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d
Grafana    : kubectl -n monitoring port-forward svc/kube-prometheus-stack-grafana 3000:80   (admin / change-me-local-only)
API        : make smoke
EOF
