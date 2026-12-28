param(
    [ValidateSet('plan', 'up', 'destroy', 'stop', 'start', 'ip')]
    [string]$Action = 'plan',
    [string]$SourceIp,
    [string[]]$ApiRanges = @(),
    [string]$Az = 'az',
    [string]$Terraform = 'terraform'
)

$ErrorActionPreference = 'Stop'
$Root = Split-Path $PSScriptRoot
$Config = Join-Path $Root '.taskflow'
$TfRoot = Join-Path $Root 'infrastructure/terraform'
$Group = 'taskflow-rg'
$StateGroup = 'taskflow-state-rg'
$Region = 'swedencentral'
if ([IO.Path]::IsPathRooted($Az)) {
    $env:PATH = (Split-Path $Az) + [IO.Path]::PathSeparator + $env:PATH
}

function Invoke-Native($Executable, [string[]]$Arguments) {
    & $Executable @Arguments
    if ($LASTEXITCODE -ne 0) { throw "$Executable a renvoyé le code $LASTEXITCODE." }
}

function Invoke-Azure([string[]]$Arguments) {
    Invoke-Native $Az ($Arguments + @('--only-show-errors'))
}

function Invoke-Terraform([string[]]$Arguments) {
    Invoke-Native $Terraform (@("-chdir=$TfRoot") + $Arguments)
}

if ($Action -in @('start', 'stop')) {
    $Verb = if ($Action -eq 'stop') { 'deallocate' } else { 'start' }
    Invoke-Azure @('vm', $Verb, '-g', $Group, '-n', 'taskflow-k3s')
    exit
}
if ($Action -eq 'ip') {
    Invoke-Azure @('network', 'public-ip', 'show', '-g', $Group, '-n', 'taskflow-ip', '--query', 'ipAddress', '-o', 'tsv')
    exit
}

$Subscription = Invoke-Azure @('account', 'show', '--query', 'id', '-o', 'tsv')
$AccountName = Invoke-Azure @('account', 'show', '--query', 'name', '-o', 'tsv')
if ($AccountName -ne 'Azure for Students') { throw 'Sélectionner la souscription Azure for Students.' }
$env:ARM_SUBSCRIPTION_ID = $Subscription
$Account = 'tfst' + ($Subscription -replace '-', '').Substring(0, 16)
$Key = Join-Path $Config 'operator'
if (!(Test-Path -LiteralPath "$Key.pub") -or !(Test-Path -LiteralPath $Key)) {
    throw "Créer la paire SSH $Key avant de continuer."
}
if (!$SourceIp) { $SourceIp = (Invoke-RestMethod 'https://checkip.amazonaws.com').Trim() + '/32' }
$env:TF_VAR_ssh_source_ip = $SourceIp
$env:TF_VAR_ssh_public_key = (Get-Content -Raw -LiteralPath "$Key.pub").Trim()
$env:TF_VAR_api_source_ranges = ConvertTo-Json -InputObject @($ApiRanges) -Compress

if ($Action -ne 'destroy') {
    Invoke-Azure @('group', 'create', '-n', $StateGroup, '-l', $Region, '-o', 'none')
    $Accounts = Invoke-Azure @('storage', 'account', 'list', '-g', $StateGroup, '--query', '[].name', '-o', 'tsv')
    if ($Account -notin $Accounts) {
        Invoke-Azure @('storage', 'account', 'create', '-g', $StateGroup, '-n', $Account, '-l', $Region,
            '--sku', 'Standard_LRS', '--kind', 'StorageV2', '--https-only', 'true', '--min-tls-version', 'TLS1_2',
            '--allow-blob-public-access', 'false', '--allow-shared-key-access', 'false', '-o', 'none')
        Invoke-Azure @('storage', 'account', 'blob-service-properties', 'update', '-g', $StateGroup, '-n', $Account,
            '--enable-versioning', 'true', '--enable-delete-retention', 'true', '--delete-retention-days', '7', '-o', 'none')
    }
    # Create the private container via ARM. Terraform accesses its data plane with Entra.
    $Scope = "/subscriptions/$Subscription/resourceGroups/$StateGroup/providers/Microsoft.Storage/storageAccounts/$Account/blobServices/default/containers/tfstate"
    Invoke-Azure @('storage', 'container-rm', 'create', '-g', $StateGroup, '--storage-account', $Account,
        '-n', 'tfstate', '--public-access', 'off', '-o', 'none')
    $ObjectId = Invoke-Azure @('ad', 'signed-in-user', 'show', '--query', 'id', '-o', 'tsv')
    $ExistingRole = Invoke-Azure @('role', 'assignment', 'list', '--assignee-object-id', $ObjectId,
        '--role', 'Storage Blob Data Contributor', '--scope', $Scope, '--query', '[0].id', '-o', 'tsv')
    if (!$ExistingRole) {
        Invoke-Azure @('role', 'assignment', 'create', '--assignee-object-id', $ObjectId,
            '--assignee-principal-type', 'User', '--role', 'Storage Blob Data Contributor', '--scope', $Scope, '-o', 'none')
    }
}

Invoke-Terraform @('init', '-input=false', '-reconfigure', "-backend-config=storage_account_name=$Account")
Invoke-Terraform @('validate')
$Plan = Join-Path $Config 'azure.tfplan'
try {
    switch ($Action) {
        'plan' { Invoke-Terraform @('plan', '-input=false', '-lock-timeout=90s') }
        'up' {
            Invoke-Terraform @('plan', '-input=false', '-lock-timeout=90s', "-out=$Plan")
            Invoke-Terraform @('apply', '-input=false', '-lock-timeout=90s', $Plan)
            $Ip = Invoke-Terraform @('output', '-raw', 'public_ip')
            $PowerState = Invoke-Azure @('vm', 'get-instance-view', '-g', $Group, '-n', 'taskflow-k3s',
                '--query', "instanceView.statuses[?starts_with(code, 'PowerState/')].code | [0]", '-o', 'tsv')
            if ($PowerState -ne 'PowerState/running') {
                Invoke-Azure @('vm', 'start', '-g', $Group, '-n', 'taskflow-k3s')
            }
            $HostKey = Invoke-Azure @('vm', 'run-command', 'invoke', '-g', $Group, '-n', 'taskflow-k3s', '--command-id', 'RunShellScript',
                '--scripts', 'cat /etc/ssh/ssh_host_ed25519_key.pub', '--query', 'value[0].message', '-o', 'tsv') |
                Where-Object { $_ -match '^ssh-ed25519 ' } | Select-Object -First 1
            if (!$HostKey) { throw 'Clé SSH publique du serveur introuvable.' }
            Set-Content -Encoding ascii -LiteralPath (Join-Path $Config 'known_hosts') -Value "$Ip $HostKey"
        }
        'destroy' { Invoke-Terraform @('destroy', '-input=false', '-auto-approve', '-lock-timeout=90s') }
    }
} finally {
    if (Test-Path -LiteralPath $Plan) { Remove-Item -LiteralPath $Plan }
}
