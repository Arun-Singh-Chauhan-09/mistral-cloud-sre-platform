#!/usr/bin/env bash
# Drill 04: run the two-tenant k6 scenario and summarise per-tenant results.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
command -v k6 >/dev/null || { echo "k6 is required: https://grafana.com/docs/k6/latest/set-up/install-k6/" >&2; exit 1; }
[ -f "$ROOT/.local/keys.env" ] || { echo "run 'make seed-tenants' first" >&2; exit 1; }

make -C "$ROOT" load
