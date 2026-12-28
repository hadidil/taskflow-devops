#!/usr/bin/env bash
set -euo pipefail
umask 077

ip=${1:?Indiquer l’adresse publique de la VM}
image=${2:-taskflow:local}
shift "$(( $# > 1 ? 2 : $# ))"
state=/work/.taskflow
pki=$state/pki
mkdir -p "$pki"

if [[ ! -s "$pki/ca.key" ]]; then
  if [[ -e "$pki/ca.crt" ]]; then
    echo "La clé privée de la CA locale est manquante." >&2
    exit 1
  fi
  openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:3072 -out "$pki/ca.key" 2>/dev/null
fi
if [[ ! -s "$pki/ca.crt" ]] ||
  ! openssl x509 -in "$pki/ca.crt" -noout -ext keyUsage | grep -q 'Certificate Sign'; then
  openssl req -x509 -key "$pki/ca.key" -days 3650 -subj '/CN=TaskFlow Academic CA' \
    -addext 'basicConstraints=critical,CA:TRUE,pathlen:0' \
    -addext 'keyUsage=critical,keyCertSign,cRLSign' \
    -addext 'subjectKeyIdentifier=hash' -out "$pki/ca.crt"
fi

for environment in dev staging prod monitoring; do
  if [[ $environment == monitoring ]]; then
    sans='DNS:localhost,IP:127.0.0.1,DNS:prometheus.monitoring.svc,DNS:alertmanager.monitoring.svc,DNS:grafana.monitoring.svc,DNS:loki.monitoring.svc,DNS:mailpit.monitoring.svc'
  else
    sans="DNS:$environment.$ip.sslip.io,DNS:taskflow.$environment.svc,DNS:metrics.taskflow.internal"
  fi
  identity="$sans|tls-profile-v2"
  if [[ ! -s "$pki/$environment.crt" || $(cat "$pki/$environment.sans" 2>/dev/null || true) != "$identity" ]] ||
    ! openssl x509 -checkend 604800 -noout -in "$pki/$environment.crt" >/dev/null; then
    openssl req -new -newkey rsa:2048 -noenc -subj "/CN=taskflow-$environment" \
      -keyout "$pki/$environment.key" -out "$pki/$environment.csr" 2>/dev/null
    printf 'subjectAltName=%s\nextendedKeyUsage=serverAuth\nbasicConstraints=critical,CA:FALSE\nkeyUsage=critical,digitalSignature,keyEncipherment\nauthorityKeyIdentifier=keyid,issuer\n' \
      "$sans" > "$pki/server.ext"
    openssl x509 -req -in "$pki/$environment.csr" -CA "$pki/ca.crt" -CAkey "$pki/ca.key" \
      -CAcreateserial -days 90 -extfile "$pki/server.ext" -out "$pki/$environment.crt"
    printf '%s\n' "$identity" > "$pki/$environment.sans"
    rm -f "$pki/$environment.csr" "$pki/server.ext"
  fi
done

if [[ ! -s "$pki/grafana-password" ]]; then
  printf '%s' "$(openssl rand -hex 24)" > "$pki/grafana-password"
fi

extra_vars=()
if [[ -s "$state/alertmanager.external.yml" ]]; then
  : "${SMTP_CIDR:?Définir SMTP_CIDR pour le relais externe}"
  cp "$state/alertmanager.external.yml" "$pki/alertmanager.yml"
  extra_vars=(-e smtp_demo=false -e "smtp_cidr=$SMTP_CIDR" -e "smtp_port=${SMTP_PORT:-587}")
else
  cp /work/monitoring/alertmanager.demo.yml "$pki/alertmanager.yml"
fi

key=$(mktemp)
trap 'rm -f "$key"' EXIT
cp "$state/operator" "$key"
export ANSIBLE_SSH_COMMON_ARGS="-o StrictHostKeyChecking=yes -o UserKnownHostsFile=$state/known_hosts"
export ANSIBLE_PIPELINING=true
ansible-playbook -i "$ip," -u azureuser --private-key "$key" \
  -e ansible_python_interpreter=/usr/bin/python3 -e "taskflow_image=$image" \
  "${extra_vars[@]}" infrastructure/ansible/site.yml "$@"
