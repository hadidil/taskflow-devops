param(
    [ValidateSet('up', 'configure', 'recreate', 'plan', 'destroy', 'stop', 'start', 'ip')]
    [string]$Action = 'up',
    [string]$SourceIp,
    [string[]]$ApiRanges = @(),
    [string]$Az = 'az',
    [string]$Terraform = 'terraform',
    [string]$Image = 'taskflow:local'
)

$ErrorActionPreference = 'Stop'
$Root = Split-Path $PSScriptRoot
if ($Action -notin @('up', 'configure', 'recreate')) {
    & "$PSScriptRoot/infra.ps1" $Action -SourceIp $SourceIp -ApiRanges $ApiRanges -Az $Az -Terraform $Terraform
    exit
}

Push-Location $Root
try {
    New-Item -ItemType Directory -Force .taskflow | Out-Null
    if (!(Test-Path .taskflow/operator)) {
        ssh-keygen -q -t ed25519 -N '""' -f .taskflow/operator
        if ($LASTEXITCODE -ne 0) { throw 'Échec de la création de la clé SSH locale.' }
    }
    if ($Action -eq 'recreate') {
        & "$PSScriptRoot/infra.ps1" destroy -SourceIp $SourceIp -ApiRanges $ApiRanges -Az $Az -Terraform $Terraform
    }
    if ($Action -in @('up', 'recreate')) {
        & "$PSScriptRoot/infra.ps1" up -SourceIp $SourceIp -ApiRanges $ApiRanges -Az $Az -Terraform $Terraform
    }
    $Ip = & "$PSScriptRoot/infra.ps1" ip -Az $Az
    docker build -t taskflow-ansible:local infrastructure/ansible
    if ($LASTEXITCODE -ne 0) { throw 'Échec de la construction du contrôleur Ansible.' }
    if ($Image -eq 'taskflow:local') {
        docker build --build-arg APP_VERSION=local -t $Image .
        if ($LASTEXITCODE -ne 0) { throw 'Échec de la construction de TaskFlow.' }
        docker save -o .taskflow/taskflow.tar $Image
        if ($LASTEXITCODE -ne 0) { throw "Échec de l’export de l’image OCI." }
    }
    $DockerArgs = @('run', '--rm', '--env', 'SMTP_CIDR', '--env', 'SMTP_PORT',
        '--mount', "type=bind,source=$Root,target=/work",
        'taskflow-ansible:local', 'bash', 'scripts/configure.sh', $Ip, $Image)
    docker @DockerArgs
    if ($LASTEXITCODE -ne 0) { throw 'Échec de la configuration Ansible.' }
} finally {
    Pop-Location
}
