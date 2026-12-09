# Runs the real setup script against a local zip in an isolated PowerShell 7 process.
# Run only in a disposable Linux profile (setup's Windows user module-path write is not mocked).
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidOverwritingBuiltInCmdlets','',Justification='Disposable fixture deliberately replaces network and prompt commands.')]
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingInvokeExpression','',Justification='Exercises the public README setup entry point with local reviewed source in a disposable process.')]
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSReviewUnusedParameter','',Justification='Mock accepts parameters from the production built-in signature.')]
param([Parameter(Mandatory)][ValidateSet('Enter','InstallOnly','FailedPrerequisite','FailedImport','Locked','UnrecognizedPath','ExistingCheckout','DeclineTenant','RunAssessment','MissingTenant','MissingPrerequisite','WhatIf')][string]$Scenario)
$ErrorActionPreference = 'Stop'
if (-not $IsLinux -or -not $env:TB_FIXTURE_ROOT -or $HOME -ne $env:TB_FIXTURE_ROOT) {
    throw 'Use a disposable Linux HOME and set TB_FIXTURE_ROOT to that same directory.'
}
$setup = (Resolve-Path (Join-Path $PSScriptRoot '../../setup.ps1')).Path
$fixture = Join-Path $HOME 'fixture'
$staged = Join-Path $fixture 'archive/TenantBrief-fixture'
$env:LOCALAPPDATA = Join-Path $fixture 'local'
$env:TB_CASE = $Scenario
$env:TB_AUTH_LOG = Join-Path $fixture 'auth-called'
$env:TB_PREREQ_LOG = Join-Path $fixture 'prereq-called'
$env:TB_GRAPH_ROOT = Join-Path $fixture 'Documents/PowerShell/Modules/Microsoft.Graph.Authentication'
$legacy = Join-Path $fixture 'Documents/PowerShell/Modules/TenantBrief/sentinel.txt'
$oldCopies = @($legacy, (Join-Path $env:TB_GRAPH_ROOT '2.25.0/sentinel.txt'), (Join-Path $env:TB_GRAPH_ROOT '2.26.1/sentinel.txt'))
foreach ($file in $oldCopies) {
    $null = New-Item -ItemType Directory -Path (Split-Path $file -Parent) -Force
    Set-Content -LiteralPath $file -Value 'preserve me'
}
$null = New-Item -ItemType Directory -Path $staged -Force
$manifest = Join-Path $staged 'TenantBrief.psd1'
$moduleGuid = [guid]'b7e4c1a2-9d3f-4e8a-9b1c-5f2a8d4e6c10'
$installed = Join-Path $env:LOCALAPPDATA 'TenantBrief/Modules/TenantBrief'
$priorSentinel = Join-Path $installed 'sentinel.txt'
$null = New-Item -ItemType Directory -Path $installed -Force
Set-Content -LiteralPath $priorSentinel -Value 'old install'
if ($Scenario -ne 'UnrecognizedPath') {
    New-ModuleManifest -Path (Join-Path $installed 'TenantBrief.psd1') -RootModule 'TenantBrief.psm1' -ModuleVersion '0.9.0' -Guid $moduleGuid
}
if ($Scenario -eq 'ExistingCheckout') { $null = New-Item -ItemType Directory -Path (Join-Path $installed '.git') }
$rootModule = if ($Scenario -eq 'FailedImport') { 'missing.psm1' } else { 'TenantBrief.psm1' }
New-ModuleManifest -Path $manifest -RootModule $rootModule -ModuleVersion '1.0.0' -Guid $moduleGuid -FunctionsToExport @(
    'Install-TenantBriefPrerequisites', 'Test-TenantBriefPrerequisites', 'Connect-TenantBrief',
    'Initialize-TenantBriefApp', 'Invoke-TenantBriefAssessment'
)
@'
function Install-TenantBriefPrerequisites {
    param([switch]$CleanGraphConflicts, [switch]$CoreOnly)
    Set-Content -LiteralPath $env:TB_PREREQ_LOG -Value 'called'
    if ($CleanGraphConflicts) {
        Remove-Item -LiteralPath (Join-Path $env:TB_GRAPH_ROOT '2.25.0') -Recurse -Force
    }
    if ($env:TB_CASE -eq 'FailedPrerequisite') {
        [pscustomobject]@{ Component = 'Mock'; Action = 'Failed'; Status = 'Error'; Details = 'Synthetic error' }
    } elseif ($env:TB_CASE -eq 'Locked') {
        [pscustomobject]@{ Component = 'Mock'; Action = 'Locked'; Status = 'Warning'; Details = 'Synthetic lock' }
    } else {
        [pscustomobject]@{ Component = 'Mock'; Action = 'Skipped'; Status = 'Ready'; Details = 'Synthetic success' }
    }
}
function Test-TenantBriefPrerequisites {
    $status = if ($env:TB_CASE -eq 'MissingPrerequisite') { 'Missing' } else { 'Ready' }
    [pscustomobject]@{ Category = 'Module'; Name = 'Mock'; Status = $status; InstalledVersion = '1.0'; Details = 'Synthetic' }
}
function Connect-TenantBrief {
    param([string]$Tenant,[switch]$UseAppAuth)
    Set-Content -LiteralPath $env:TB_AUTH_LOG -Value "connect:$Tenant"
    if ($env:TB_CASE -ne 'RunAssessment' -or $Tenant -ne 'contoso.onmicrosoft.com' -or $UseAppAuth) { throw 'Unexpected authentication' }
}
function Initialize-TenantBriefApp { Set-Content -LiteralPath $env:TB_AUTH_LOG -Value 'init'; throw 'Unexpected app creation' }
function Invoke-TenantBriefAssessment {
    param([string]$OutputPath,[string]$Language,[string]$Framework)
    Add-Content -LiteralPath $env:TB_AUTH_LOG -Value 'assess'
    if ($env:TB_CASE -ne 'RunAssessment' -or $Framework -ne 'All') { throw 'Unexpected assessment' }
}
'@ | Set-Content -LiteralPath (Join-Path $staged 'TenantBrief.psm1')
$zip = Join-Path $fixture 'local.zip'
Compress-Archive -Path $staged -DestinationPath $zip

Remove-Item Env:CI -ErrorAction SilentlyContinue
if ($Scenario -eq 'MissingTenant') { $env:CI = 'true' }
$script:prompts = 0
function Invoke-WebRequest {
    param([string]$Uri,[string]$OutFile,[switch]$UseBasicParsing)
    if ($Uri -ne 'https://github.com/canercetinkaya/TenantBrief/archive/refs/heads/master.zip') { throw "Unexpected request: $Uri" }
    Copy-Item -LiteralPath $zip -Destination $OutFile
}
function Read-Host {
    param([string]$Prompt)
    $script:prompts++
    if ($Scenario -eq 'DeclineTenant') {
        if ($Prompt -like '*Enter = finish setup only*') { return 'y' }
        if ($Prompt -like '*exact tenant ID or domain*') { return 'contoso.onmicrosoft.com' }
        if ($Prompt -like "*Connect to tenant 'contoso.onmicrosoft.com'*") { return '' }
    }
    if ($Prompt -notlike '*Enter = finish setup only*') { throw "Unexpected prompt: $Prompt" }
    return ''
}

$log = Join-Path $fixture 'setup.log'
try {
    if ($Scenario -eq 'WhatIf') {
        & $setup -WhatIf -SkipPrerequisites *> $log
    } elseif ($Scenario -eq 'InstallOnly') {
        & $setup -InstallOnly *> $log
    } elseif ($Scenario -eq 'RunAssessment') {
        & $setup -RunAssessment -Tenant 'contoso.onmicrosoft.com' *> $log
    } elseif ($Scenario -eq 'MissingTenant') {
        & $setup -RunAssessment *> $log
    } else {
        Get-Content -LiteralPath $setup -Raw | Invoke-Expression *> $log
    }
    $failure = $null
} catch {
    $failure = $_.Exception.Message
}
$output = Get-Content -LiteralPath $log -Raw
$expectSuccess = $Scenario -in 'Enter','InstallOnly'
$expectedError = switch ($Scenario) {
    'FailedPrerequisite' { '*prerequisite setup failed*No assessment was started*' }
    'MissingPrerequisite' { '*prerequisite setup failed*No assessment was started*' }
    'FailedImport' { '*prerequisite setup failed*No assessment was started*' }
    'Locked' { '*[[]ACTION REQUIRED[]]*locked*' }
    'UnrecognizedPath' { '*not a recognized TenantBrief directory*' }
    'ExistingCheckout' { '*Refusing to modify the Git checkout*' }
    'MissingTenant' { '*explicit -Tenant is required*' }
    default { '' }
}
if ($expectedError -and $failure -notlike $expectedError) { throw "Unexpected error: $failure. $output" }
if (-not $expectedError -and $failure) { throw "Unexpected setup failure: $failure. $output" }
if (($output -match '\[TenantBrief Setup Complete\]') -ne $expectSuccess) { throw "Incorrect readiness. $output" }
$expectedPrompts = if ($Scenario -eq 'Enter') { 1 } elseif ($Scenario -eq 'DeclineTenant') { 3 } else { 0 }
if ($script:prompts -ne $expectedPrompts) { throw "Expected $expectedPrompts prompts; found $script:prompts" }
if ($Scenario -eq 'RunAssessment') {
    if ((Get-Content -LiteralPath $env:TB_AUTH_LOG) -join ',' -ne 'connect:contoso.onmicrosoft.com,assess') { throw 'Unexpected assessment flow.' }
} elseif (Test-Path -LiteralPath $env:TB_AUTH_LOG) { throw 'Setup attempted a tenant operation.' }
$shouldRunPrereq = $Scenario -notin @('FailedImport','UnrecognizedPath','ExistingCheckout','WhatIf')
if ((Test-Path -LiteralPath $env:TB_PREREQ_LOG) -ne $shouldRunPrereq) { throw 'Unexpected prerequisite execution' }
$priorRetainedInPlace = $Scenario -in @('FailedPrerequisite','FailedImport','Locked','UnrecognizedPath','ExistingCheckout','MissingPrerequisite','WhatIf')
$backups = @(Get-ChildItem -LiteralPath (Split-Path $installed -Parent) -Filter '.tenantbrief-backup-*' -Force)
if ($priorRetainedInPlace) {
    if (-not (Test-Path -LiteralPath $priorSentinel) -or $backups.Count -ne 0) { throw 'Failed installation displaced the prior copy.' }
} else {
    if ($backups.Count -ne 1 -or (Get-Content -LiteralPath (Join-Path $backups[0].FullName 'sentinel.txt')) -ne 'old install' -or (Test-Path -LiteralPath $priorSentinel)) {
        throw 'Successful upgrade did not preserve the previous local copy separately.'
    }
}
if (@(Get-ChildItem -LiteralPath (Split-Path $installed -Parent) -Filter '.tenantbrief-stage-*' -Force).Count) { throw 'Staging directory was not removed.' }
foreach ($file in $oldCopies) {
    if (-not (Test-Path -LiteralPath $file) -or (Get-Content -LiteralPath $file) -ne 'preserve me') { throw "Unexpected removal or edit of $file" }
}
"PASS $Scenario"
