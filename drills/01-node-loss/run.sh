#!/usr/bin/env bash
# Drill 01: stop the kind node that runs a model-backend pod, keep it down for
# DOWN_SECONDS, then bring it back. Prints timestamps to fill the drill table.
set -euo pipefail

DOWN_SECONDS="${DOWN_SECONDS:-180}"
ts() { date +%H:%M:%S; }

NODE=$(kubectl -n inference get pods -l app.kubernetes.io/name=model-backend \
        -o jsonpath='{.items[0].spec.nodeName}')
[ -n "$NODE" ] || { echo "no model-backend pod found" >&2; exit 1; }

echo "[$(ts)] model-backend pods before:"
kubectl -n inference get pods -l app.kubernetes.io/name=model-backend -o wide

echo "[$(ts)] stopping node $NODE (simulated host failure)"
docker stop "$NODE" >/dev/null

echo "[$(ts)] waiting for NotReady..."
until kubectl get node "$NODE" -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}' | grep -qv True; do
  sleep 2
done
echo "[$(ts)] node $NODE is NotReady"

echo "[$(ts)] node stays down for ${DOWN_SECONDS}s; watching pods"
end=$((SECONDS + DOWN_SECONDS))
while [ $SECONDS -lt $end ]; do
  kubectl -n inference get pods -l app.kubernetes.io/name=model-backend --no-headers -o wide \
    | awk -v t="$(ts)" '{print "["t"]", $1, $2, $3, $7}'
  sleep 15
done

echo "[$(ts)] starting node $NODE again"
docker start "$NODE" >/dev/null
kubectl wait --for=condition=Ready "node/$NODE" --timeout=180s
echo "[$(ts)] node Ready. Final state:"
kubectl -n inference get pods -l app.kubernetes.io/name=model-backend -o wide
