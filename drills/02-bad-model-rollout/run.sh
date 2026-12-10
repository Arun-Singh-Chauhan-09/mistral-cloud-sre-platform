#!/usr/bin/env bash
# Drill 02 observer: the change itself is made through git (see README.md).
# This script shows that old pods keep serving while the new ReplicaSet fails.
set -euo pipefail

ts() { date +%H:%M:%S; }
NS=inference
SEL=app.kubernetes.io/name=model-backend

echo "[$(ts)] Argo CD revision for model-backend:"
kubectl -n argocd get application model-backend -o jsonpath='{.spec.source.targetRevision}{"\n"}'

for _ in $(seq 1 40); do
  echo "---- [$(ts)]"
  kubectl -n "$NS" get rs -l "$SEL" \
    -o custom-columns=REPLICASET:.metadata.name,DESIRED:.spec.replicas,READY:.status.readyReplicas --no-headers
  kubectl -n "$NS" get pods -l "$SEL" --no-headers \
    -o custom-columns=POD:.metadata.name,READY:.status.containerStatuses[0].ready,RESTARTS:.status.containerStatuses[0].restartCount
  kubectl -n "$NS" get deploy model-backend \
    -o jsonpath='Progressing={.status.conditions[?(@.type=="Progressing")].status} reason={.status.conditions[?(@.type=="Progressing")].reason}{"\n"}'
  sleep 15
done

echo
echo "Newest failing pod logs (look for the 404 on the model file):"
POD=$(kubectl -n "$NS" get pods -l "$SEL" --sort-by=.metadata.creationTimestamp -o name | tail -1)
kubectl -n "$NS" logs "$POD" --tail=20 || true
