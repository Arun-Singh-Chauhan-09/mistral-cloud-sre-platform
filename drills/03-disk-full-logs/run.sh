#!/usr/bin/env bash
# Drill 03: run a log-flooding pod for DURATION seconds in a scratch namespace.
# The scratch namespace is outside the Kyverno-enforced "inference" namespace,
# but the pod still follows the same baseline (non-root, limits, pinned image).
set -euo pipefail

DURATION="${DURATION:-600}"
NS=drill-scratch

kubectl get ns "$NS" >/dev/null 2>&1 || kubectl create ns "$NS"

# Quoted heredoc: nothing is expanded by this shell; DURATION is injected by sed.
sed "s/__DURATION__/${DURATION}/" <<'EOF' | kubectl -n "$NS" apply -f -
apiVersion: v1
kind: Pod
metadata:
  name: log-flood
  labels:
    app: log-flood
spec:
  restartPolicy: Never
  activeDeadlineSeconds: __DURATION__
  securityContext:
    runAsNonRoot: true
    runAsUser: 65534
    seccompProfile:
      type: RuntimeDefault
  containers:
    - name: flood
      image: busybox:1.37
      command:
        - sh
        - -c
        - |
          pad=$(printf '%0700d' 0)
          yes "level=debug msg=$pad"
      securityContext:
        allowPrivilegeEscalation: false
        readOnlyRootFilesystem: true
        capabilities:
          drop: ["ALL"]
      resources:
        requests:
          cpu: 200m
          memory: 16Mi
        limits:
          memory: 32Mi
EOF

kubectl -n "$NS" wait --for=condition=Ready pod/log-flood --timeout=60s || true
NODE=$(kubectl -n "$NS" get pod log-flood -o jsonpath='{.spec.nodeName}')
echo "log-flood running on node: ${NODE:-<pending>} for ${DURATION}s"
echo "Watch: kubectl describe node ${NODE} | grep -A6 Conditions"
echo "Clean up early: kubectl delete ns ${NS}"
