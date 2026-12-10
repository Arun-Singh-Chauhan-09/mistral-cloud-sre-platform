#!/usr/bin/env bash
# Create two demo tenants with random API keys.
#   acme  - a normal customer       (120 req/min, 60k tokens/min)
#   noisy - a customer who bursts   ( 30 req/min,  6k tokens/min)
# Plain keys go to .local/keys.env (gitignored) for the load test; the cluster
# only ever sees SHA-256 hashes. On a shared cluster this Secret would be a
# SealedSecret committed to git instead.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
mkdir -p "$ROOT/.local"
KEYS="$ROOT/.local/keys.env"

if [ ! -f "$KEYS" ]; then
  umask 077
  {
    echo "ACME_KEY=sk-acme-$(openssl rand -hex 16)"
    echo "NOISY_KEY=sk-noisy-$(openssl rand -hex 16)"
  } >"$KEYS"
fi
# shellcheck disable=SC1090
source "$KEYS"

sha() { printf %s "$1" | sha256sum | cut -d' ' -f1; }

TENANTS_JSON=$(cat <<EOF
{"$(sha "$ACME_KEY")": {"name": "acme", "rpm": 120, "tpm": 60000},
 "$(sha "$NOISY_KEY")": {"name": "noisy", "rpm": 30, "tpm": 6000}}
EOF
)

kubectl get namespace inference >/dev/null 2>&1 || kubectl create namespace inference
kubectl -n inference create secret generic gateway-tenants \
  --from-literal=TENANTS_JSON="$TENANTS_JSON" \
  --dry-run=client -o yaml | kubectl apply -f -

echo "tenants seeded; keys in .local/keys.env"
