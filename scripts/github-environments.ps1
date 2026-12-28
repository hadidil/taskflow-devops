param([string]$Repository = 'hadidil/taskflow-devops')

$ErrorActionPreference = 'Stop'
$Root = Split-Path $PSScriptRoot
$State = Join-Path $Root '.taskflow'
$KnownHosts = Join-Path $State 'known_hosts'
$Ip = ((Get-Content -LiteralPath $KnownHosts | Select-Object -First 1) -split ' ')[0]

function Invoke-GitHub([string[]]$Arguments) {
    gh @Arguments
    if ($LASTEXITCODE -ne 0) { throw 'La configuration GitHub a échoué.' }
}

$Owner = $Repository.Split('/')[0]
$Reviewer = [int](Invoke-GitHub @('api', "users/$Owner", '--jq', '.id'))
$SshArgs = @('-o', 'BatchMode=yes', '-o', 'StrictHostKeyChecking=yes',
    '-o', "UserKnownHostsFile=$KnownHosts", '-i', (Join-Path $State 'operator'), "azureuser@$Ip")
$ApiCa = ssh @SshArgs 'sudo base64 -w0 /var/lib/rancher/k3s/server/tls/server-ca.crt'
if ($LASTEXITCODE -ne 0 -or !$ApiCa) { throw "Certificat public de l’API K3s indisponible." }
$IngressCa = [Convert]::ToBase64String([IO.File]::ReadAllBytes((Join-Path $State 'pki/ca.crt')))

foreach ($Environment in @('dev', 'staging', 'prod')) {
    $Config = @{ deployment_branch_policy = @{ protected_branches = $true; custom_branch_policies = $false } }
    if ($Environment -eq 'prod') {
        $Config.reviewers = @(@{type = 'User'; id = $Reviewer})
        $Config.prevent_self_review = $false
    }
    $Payload = Join-Path $State "github-$Environment.json"
    $Config | ConvertTo-Json -Depth 5 | Set-Content -Encoding ascii -LiteralPath $Payload
    try {
        Invoke-GitHub @('api', '--method', 'PUT', "repos/$Repository/environments/$Environment",
            '--input', $Payload, '--jq', '{name,protection_rules}')
    } finally {
        Remove-Item -LiteralPath $Payload
    }
    foreach ($Variable in @{
        TASKFLOW_API = "https://${Ip}:6443"
        TASKFLOW_API_CA = $ApiCa
        TASKFLOW_CA = $IngressCa
        TASKFLOW_URL = "https://$Environment.$Ip.sslip.io"
    }.GetEnumerator()) {
        Invoke-GitHub @('variable', 'set', $Variable.Key, '--body', $Variable.Value,
            '--env', $Environment, '--repo', $Repository)
    }
}
