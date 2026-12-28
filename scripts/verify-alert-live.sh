#!/usr/bin/env bash
set -euo pipefail
kube=(/usr/local/bin/k3s kubectl)
ca=/opt/taskflow/ca.crt
test_started=false
portforward=''
restore() {
  if [[ $test_started == true ]]; then
    "${kube[@]}" apply -f /opt/taskflow/dev.yml >/dev/null
    test_started=false
  fi
}
cleanup() {
  restore
  if [[ -n $portforward ]]; then kill "$portforward" 2>/dev/null || true; fi
}
trap cleanup EXIT

# Port local dédié au test, sans interférer avec le tunnel de soutenance.
"${kube[@]}" -n monitoring port-forward svc/prometheus 19090:9090 >/tmp/taskflow-alert-forward.log 2>&1 &
portforward=$!
query() {
  local response
  response=$(curl -fsS --max-time 5 --cacert "$ca" -G --data-urlencode "query=$1" \
    https://127.0.0.1:19090/api/v1/query 2>/dev/null) || return 1
  python3 -c 'import json,sys; r=json.load(sys.stdin); sys.exit(not bool(r["data"]["result"]))' <<<"$response"
}
wait_query() {
  local deadline=$((SECONDS + $2))
  while ((SECONDS < deadline)); do
    if query "$1"; then return 0; fi
    sleep 4
  done
  return 1
}
wait_query 'max(up{job="taskflow",namespace="dev"}) == 1' 60
begin=$SECONDS
# Retire uniquement le flux de scrape de dev. Le flux Ingress reste présent.
"${kube[@]}" -n dev patch networkpolicy taskflow-https --type=json \
  -p '[{"op":"remove","path":"/spec/ingress/0/from/1"}]'
test_started=true
"${kube[@]}" -n dev rollout restart deployment/taskflow
"${kube[@]}" -n dev rollout status deployment/taskflow --timeout=120s
wait_query 'ALERTS{alertname="TaskFlowUnavailable",namespace="dev",alertstate="firing"}' 180
printf 'TaskFlowUnavailable détectée après %s secondes\n' "$((SECONDS - begin))"
restore
wait_query 'max(up{job="taskflow",namespace="dev"}) == 1' 60
printf 'Collecte dev rétablie\n'
