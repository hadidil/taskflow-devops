#!/usr/bin/env bash
set -euo pipefail

ip=${1:?Adresse publique requise}
kube=(/usr/local/bin/k3s kubectl)
ca=/opt/taskflow/ca.crt
node_ip=$(hostname -I | awk '{print $1}')
for ns in dev staging prod; do
  "${kube[@]}" -n "$ns" rollout status deployment/taskflow --timeout=120s
  host="$ns.$ip.sslip.io"
  for path in ready version; do
    printf '%s /%s ' "$ns" "$path"
    curl -fsS --max-time 10 --cacert "$ca" --resolve "$host:443:$node_ip" "https://$host/$path"
    printf '\n'
  done
  "${kube[@]}" -n "$ns" get hpa,pvc
done

"${kube[@]}" auth can-i patch deployment/taskflow -n staging --as=github-taskflow:staging
if "${kube[@]}" auth can-i patch deployment/taskflow -n prod --as=github-taskflow:staging; then
  echo 'RBAC : l’identité staging a accès à prod.' >&2
  exit 1
fi
if "${kube[@]}" auth can-i get secrets -n staging --as=github-taskflow:staging; then
  echo 'RBAC : l’identité staging a accès en lecture aux Secrets.' >&2
  exit 1
fi

target=$("${kube[@]}" -n staging get svc taskflow -o jsonpath='{.spec.clusterIP}')
"${kube[@]}" -n dev exec deployment/taskflow -- python -c '
import socket
import sys

try:
    connection = socket.create_connection((sys.argv[1], 443), timeout=4)
except (TimeoutError, ConnectionRefusedError):
    print("NetworkPolicy : dev vers staging bloqué")
else:
    connection.close()
    sys.exit("NetworkPolicy : dev a accès à staging")
' "$target"
printf 'UID conteneur applicatif : '
"${kube[@]}" -n prod exec deployment/taskflow -- id -u
