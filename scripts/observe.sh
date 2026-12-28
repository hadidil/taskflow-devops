#!/usr/bin/env bash
set -euo pipefail
kube=(/usr/local/bin/k3s kubectl -n monitoring)
pids=()
trap 'for pid in "${pids[@]}"; do kill "$pid" 2>/dev/null || true; done' EXIT
for pair in grafana:3000 prometheus:9090 alertmanager:9093 loki:3100; do
  "${kube[@]}" port-forward --address 127.0.0.1 "svc/${pair%:*}" "${pair#*:}" &
  pids+=("$!")
done
if "${kube[@]}" get svc mailpit >/dev/null 2>&1; then
  "${kube[@]}" port-forward --address 127.0.0.1 svc/mailpit 8025 &
  pids+=("$!")
fi
wait -n
