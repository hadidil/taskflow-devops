#!/usr/bin/env bash
set -euo pipefail
kube=(/usr/local/bin/k3s kubectl -n dev)

baseline=$("${kube[@]}" get hpa taskflow -o jsonpath='{.status.currentReplicas}')
[[ $baseline == 1 ]] || { echo 'Attendre le retour du HPA dev à un seul réplica.' >&2; exit 1; }
pod=$("${kube[@]}" get pods -l app=taskflow -o jsonpath='{.items[0].metadata.name}')

# Charge CPU bornée au cgroup du seul pod dev. Elle s’arrête après 80 secondes.
"${kube[@]}" exec "$pod" -- python -c '
from time import monotonic
from hashlib import sha256

deadline = monotonic() + 80
block = b"TaskFlow" * 8192
while monotonic() < deadline:
    sha256(block).digest()
' &
load=$!
trap 'kill "$load" 2>/dev/null || true' EXIT

deadline=$((SECONDS + 110))
while ((SECONDS < deadline)); do
  "${kube[@]}" get hpa taskflow
  actual=$("${kube[@]}" get hpa taskflow -o jsonpath='{.status.currentReplicas}')
  if [[ $actual =~ ^[0-9]+$ ]] && (( actual > baseline )); then
    wait "$load"
    printf 'HPA dev : %s → %s réplicas observés\n' "$baseline" "$actual"
    exit 0
  fi
  sleep 8
done
echo 'Le HPA n’a pas augmenté le nombre de réplicas pendant le test.' >&2
exit 1
