param(
    [Parameter(Mandatory)] [long]$RunId,
    [Parameter(Mandatory)] [ValidateSet('dev','staging','prod')] [string]$Target,
    [string]$Az = 'az'
)

$ErrorActionPreference = 'Stop'
$Repository = 'hadidil/taskflow-devops'
$Group = 'taskflow-rg'
$Nsg = 'taskflow-nsg'
$RunBranch = if ($Target -eq 'dev') { 'develop' } else { 'main' }
$JobName = @{ dev = 'development / deploy'; staging = 'staging / deploy'; prod = 'production / deploy' }[$Target]
$Priority = @{ dev = 125; staging = 126; prod = 127 }[$Target]
$Name = "GitHubDeployTemporary-$Target"
$Artifact = "taskflow-runner-cidr-$Target"
$Directory = Join-Path (Split-Path $PSScriptRoot) ('.taskflow/runner-' + [Guid]::NewGuid())

function Get-RunState {
    $Raw = gh run view $RunId --repo $Repository --json headBranch,event,status,workflowName,jobs
    if ($LASTEXITCODE -ne 0) { throw 'Lecture du workflow impossible.' }
    $Run = $Raw | ConvertFrom-Json
    if ($Run.headBranch -ne $RunBranch -or $Run.event -notin @('push','workflow_dispatch') -or
        $Run.workflowName -ne 'TaskFlow CI') { throw 'Branche ou workflow incompatible avec cet environnement.' }
    return $Run
}

function Invoke-Nsg([string[]]$Arguments) {
    & $Az network nsg rule @Arguments -g $Group --nsg-name $Nsg --only-show-errors
    if ($LASTEXITCODE -ne 0) { throw 'La commande NSG Azure a échoué.' }
}

$Deadline = [DateTime]::UtcNow.AddMinutes(12)
do {
    $Run = Get-RunState
    $Job = $Run.jobs | Where-Object name -eq $JobName | Select-Object -First 1
    if ($Run.status -eq 'completed' -or $Job.status -eq 'completed') { throw 'Le job de déploiement est déjà terminé.' }
    if ($Job.status -eq 'in_progress') {
        $RawArtifacts = gh api "repos/$Repository/actions/runs/$RunId/artifacts"
        if ($LASTEXITCODE -ne 0) { throw "Lecture de l’artefact GitHub impossible." }
        $Found = ($RawArtifacts | ConvertFrom-Json).artifacts |
            Where-Object { $_.name -eq $Artifact -and !$_.expired } | Select-Object -First 1
        if ($Found) { break }
    }
    Start-Sleep -Seconds 5
} while ([DateTime]::UtcNow -lt $Deadline)
if (!$Found) { throw 'Adresse du runner indisponible avant expiration du délai.' }

gh run download $RunId --repo $Repository --name $Artifact --dir $Directory
if ($LASTEXITCODE -ne 0) { throw 'Téléchargement du CIDR du runner impossible.' }
$Cidr = (Get-Content -Raw -LiteralPath (Join-Path $Directory 'taskflow-runner-cidr.txt')).Trim()
$Address = $null
if ($Cidr -notmatch '^([0-9]+\.[0-9]+\.[0-9]+\.[0-9]+)/32$' -or
    ![ipaddress]::TryParse($Matches[1], [ref]$Address) -or $Address.AddressFamily -ne 'InterNetwork') {
    throw "L’artefact doit contenir une seule adresse IPv4 /32."
}
if (Invoke-Nsg @('list', '--query', "[?name=='$Name'].name", '-o', 'tsv')) {
    throw 'Une ouverture temporaire existe déjà pour cet environnement.'
}

$Opened = $false
try {
    Invoke-Nsg @('create','-n',$Name,'--priority',"$Priority",'--direction','Inbound','--access','Allow',
        '--protocol','Tcp','--source-address-prefixes',$Cidr,'--source-port-ranges','*',
        '--destination-address-prefixes','10.0.1.0/24','--destination-port-ranges','6443',
        '--description',"TaskFlow job $RunId / $Target",'-o','none')
    $Opened = $true
    Write-Output "Règle temporaire $Name active pour le runner $Cidr."
    $Deadline = [DateTime]::UtcNow.AddMinutes(10)
    do {
        $Run = Get-RunState
        $Job = $Run.jobs | Where-Object name -eq $JobName | Select-Object -First 1
        if ($Job.status -eq 'completed') { break }
        Start-Sleep -Seconds 8
    } while ([DateTime]::UtcNow -lt $Deadline)
    if ($Job.conclusion -ne 'success') { throw "Job $JobName : $($Job.conclusion)." }
    Write-Output "Job $JobName réussi."
} finally {
    if ($Opened) {
        Invoke-Nsg @('delete','-n',$Name,'-o','none')
        Write-Output "Règle temporaire $Name supprimée."
    }
}
