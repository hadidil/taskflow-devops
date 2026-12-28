#!/usr/bin/env bash
set -euo pipefail

namespace=staging
kubectl=(/usr/local/bin/k3s kubectl -n "$namespace")
ip=${1:?Adresse publique requise}
host="$namespace.$ip.sslip.io"
ca=/opt/taskflow/ca.crt
url="https://$host/version"
node_ip=$(hostname -I | awk '{print $1}')
version() {
  curl -fsS --max-time 10 --cacert "$ca" --resolve "$host:443:$node_ip" "$url"
}
before=$(version)
started=$SECONDS
changed=false
restore() {
  if [[ $changed == true ]]; then
    "${kubectl[@]}" rollout undo deployment/taskflow
    changed=false
    "${kubectl[@]}" rollout status deployment/taskflow --timeout=120s
  fi
}
wait_version() {
  local expected=$1 observed
  local deadline=$((SECONDS + 30))
  while ((SECONDS < deadline)); do
    observed=$(version) || observed=''
    if [[ $observed == "$expected" ]]; then
      printf '%s\n' "$observed"
      return 0
    fi
    sleep 2
  done
  printf 'Version attendue %s, dernière réponse %s\n' "$expected" "$observed" >&2
  return 1
}
trap restore EXIT
"${kubectl[@]}" set env deployment/taskflow APP_VERSION=demo-rollback
changed=true
"${kubectl[@]}" rollout status deployment/taskflow --timeout=120s
candidate=$(wait_version '{"version":"demo-rollback"}')
printf 'Version candidate %s\n' "$candidate"
restore
after=$(wait_version "$before")
elapsed=$((SECONDS - started))
(( elapsed < 300 ))
printf 'Version restaurée %s en %s secondes\n' "$after" "$elapsed"
