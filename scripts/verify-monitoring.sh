#!/usr/bin/env bash
set -euo pipefail

ca=/opt/taskflow/ca.crt
run=$(date -u +%s)
namespace="demo-$run"
origin=https://127.0.0.1
curl_ca=(curl -fsS --max-time 10 --cacert "$ca")

for endpoint in 9090/-/ready 9093/-/ready 3100/ready 3000/api/health 8025/readyz; do
  "${curl_ca[@]}" "$origin:$endpoint" >/dev/null
  printf 'OK HTTPS %s\n' "$endpoint"
done

grafana() {
  printf 'user = "admin:%s"\n' "$(cat /opt/taskflow/grafana-password)" |
    "${curl_ca[@]}" --config - "$origin:3000/$1"
}

grafana api/dashboards/uid/taskflow |
  python3 -c 'import json,sys; d=json.load(sys.stdin)["dashboard"]; assert len(d["panels"]) == 6; print("Grafana : 6 panneaux présents")'
for datasource in prometheus loki; do
  grafana "api/datasources/uid/$datasource/health" |
    python3 -c 'import json,sys; d=json.load(sys.stdin); assert d["status"] == "OK", d; print(d["message"])'
done

for query in 'sum by (namespace) (up{job="taskflow"} == 1)' 'up{job="cadvisor"} == 1' \
  'sum by (namespace) (container_memory_working_set_bytes{container="taskflow"})' \
  'sum by (namespace) (rate(container_cpu_usage_seconds_total{container="taskflow"}[2m]))'; do
  "${curl_ca[@]}" -G --data-urlencode "query=$query" "$origin:9090/api/v1/query" |
    python3 -c 'import json,sys; r=json.load(sys.stdin); assert r["status"]=="success" and r["data"]["result"], r; print(r["data"]["result"][:4])'
done

"${curl_ca[@]}" -G --data-urlencode 'query={namespace=~"dev|staging|prod"} |= "http_request"' \
  --data-urlencode 'limit=5' "$origin:3100/loki/api/v1/query_range" |
  python3 -c 'import json,sys; r=json.load(sys.stdin); assert r["status"]=="success" and r["data"]["result"], r; print("Loki: journaux applicatifs présents")'

# Les expressions réelles sont évaluées séparément avec promtool. Ce test
# injecte les trois notifications dans Alertmanager et vérifie le transport SMTP.
python3 - "$namespace" <<'PY' | "${curl_ca[@]}" -H 'Content-Type: application/json' --data-binary @- "$origin:9093/api/v2/alerts"
import datetime
import json
import sys

now = datetime.datetime.now(datetime.timezone.utc)
alerts = [
    ("TaskFlowUnavailable", "critical"),
    ("TaskFlowHighErrorRate", "critical"),
    ("TaskFlowHighLatency", "warning"),
]
print(json.dumps([
    {
        "labels": {"alertname": name, "severity": severity, "namespace": sys.argv[1]},
        "annotations": {"summary": f"Test de livraison SMTP {name} {sys.argv[1]}"},
        "startsAt": now.isoformat(),
        "endsAt": (now + datetime.timedelta(minutes=2)).isoformat(),
    }
    for name, severity in alerts
]))
PY

deadline=$((SECONDS + 80))
while ((SECONDS < deadline)); do
  if "${curl_ca[@]}" -G --data-urlencode "query=$namespace" "$origin:8025/api/v1/search" |
     python3 -c '
import json
import sys
messages = json.load(sys.stdin)["messages"] or []
expected = {"TaskFlowUnavailable", "TaskFlowHighErrorRate", "TaskFlowHighLatency"}
subjects = [message["Subject"] for message in messages]
received = {name for name in expected if any(name in subject for subject in subjects)}
if received != expected:
    sys.exit(1)
for name in sorted(received):
    print(f"SMTP reçu : {name}")
'; then
    exit 0
  fi
  sleep 5
done
echo "Les trois e-mails de test ne sont pas arrivés dans Mailpit." >&2
exit 1
