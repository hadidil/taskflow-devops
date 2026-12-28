#!/usr/bin/env bash
set -euo pipefail

operation=${1:?Operation requise}
case "$operation" in
  address)
    address=$(curl -4fsS --max-time 8 https://checkip.amazonaws.com ||
      curl -4fsS --max-time 8 https://api.ipify.org)
    python3 -c '
import ipaddress
import sys
address = ipaddress.IPv4Address(sys.argv[1].strip())
if not address.is_global:
    sys.exit("Adresse IPv4 publique requise.")
print(f"{address}/32")
' "$address"
    exit
    ;;
  open) access=Allow; source=${RUNNER_CIDR:?IPv4 du runner requise} ;;
  close) access=Deny; source=192.0.2.1/32 ;;
  *) exit 2 ;;
esac

rule=${AZURE_NSG_RULE:?Règle NSG requise}
priority=${AZURE_NSG_PRIORITY:?Priorité NSG requise}
[[ "$rule" =~ ^/subscriptions/[0-9a-f-]+/resourceGroups/taskflow-rg/providers/Microsoft\.Network/networkSecurityGroups/taskflow-nsg/securityRules/GitHubDeploy-(dev|staging|prod)$ ]]
case "${rule##*-}:$priority" in dev:121|staging:122|prod:123) ;; *) exit 2 ;; esac
python3 -c 'import ipaddress,sys; a=ipaddress.IPv4Network(sys.argv[1]); assert a.prefixlen==32' "$source"

body=$(jq -nc --arg source "$source" --arg access "$access" --argjson priority "$priority" '{
  properties: {
    protocol: "Tcp", sourcePortRange: "*", destinationPortRange: "6443",
    sourceAddressPrefix: $source, destinationAddressPrefix: "10.0.1.0/24",
    priority: $priority, direction: "Inbound", access: $access
  }
}')
az rest --method put --url "https://management.azure.com$rule?api-version=2024-05-01" \
  --body "$body" --only-show-errors --output none
