#!/usr/bin/env bash
set -euo pipefail

namespace=${1:?Namespace requis}
target=${2:?Image ou rollback requis}
base_url=${TASKFLOW_URL:?URL HTTPS requise}
ca=${TASKFLOW_CA:?Certificat CA requis}
case "$namespace" in dev|staging|prod) ;; *) exit 2 ;; esac

current=$(kubectl --request-timeout=8s -n "$namespace" get deployment taskflow -o json)
before=$(jq -er '.spec.template.spec.containers[] | select(.name=="taskflow").image' <<<"$current")
previous=$(jq -r '.metadata.annotations["taskflow.io/previous-image"] // ""' <<<"$current")
rollback=false
if [[ $target == rollback ]]; then
  target=${previous:?Aucun déploiement antérieur enregistré}
  rollback=true
fi
if [[ ! $target =~ ^ghcr\.io/hadidil/taskflow-devops@sha256:[0-9a-f]{64}$ && $rollback != true ]]; then
  echo 'Un digest GHCR TaskFlow est requis.' >&2
  exit 2
fi

patch_registry() {
  jq -c '{stringData: {".dockerconfigjson": (. | tojson)}}' |
    kubectl --request-timeout=8s -n "$namespace" patch secret taskflow-ghcr \
      --type=merge --patch-file=/dev/stdin -o name
}

if [[ -n ${TASKFLOW_GHCR_TOKEN:-} ]]; then
  trap 'printf "%s\n" "{\"auths\":{}}" | patch_registry >/dev/null || echo "Échec du nettoyage du Secret GHCR." >&2' EXIT
  jq -n '{auths: {"ghcr.io": {
    auth: ((env.TASKFLOW_GHCR_USER + ":" + env.TASKFLOW_GHCR_TOKEN) | @base64)
  }}}' | patch_registry >/dev/null
fi

set_release() {
  local image=$1 retained=$2
  local patch
  patch=$(jq -nc --arg image "$image" --arg previous "$retained" '{
    metadata: {annotations: {"taskflow.io/previous-image": $previous}},
    spec: {template: {spec: {containers: [{name: "taskflow", image: $image}]}}}
  }')
  kubectl --request-timeout=8s -n "$namespace" patch deployment taskflow --type=strategic -p "$patch"
}

verify_release() {
  local timeout=$1 expected=${2:-}
  local deadline=$((SECONDS + timeout))
  while ((SECONDS < deadline)); do
    if kubectl --request-timeout=5s -n "$namespace" get deployment taskflow -o json |
       jq -e '
         .status.observedGeneration >= .metadata.generation
         and .status.updatedReplicas == .spec.replicas
         and .status.replicas == .spec.replicas
         and .status.availableReplicas == .spec.replicas
       ' >/dev/null &&
       curl --fail --silent --show-error --max-time 5 --cacert "$ca" "$base_url/ready" >/dev/null; then
      if [[ -z $expected ]] || curl --fail --silent --show-error --max-time 5 --cacert "$ca" \
        "$base_url/version" | jq -e --arg version "$expected" '.version == $version' >/dev/null; then
        return 0
      fi
    fi
    sleep 4
  done
  return 1
}

if [[ $target == "$before" ]]; then
  verify_release 20 "${TASKFLOW_VERSION:-}"
  exit
fi
set_release "$target" "$before"
if ! verify_release 155 "${TASKFLOW_VERSION:-}"; then
  echo 'Déploiement non validé. Restauration de la version précédente.' >&2
  set_release "$before" "$previous"
  verify_release 100
  exit 1
fi
