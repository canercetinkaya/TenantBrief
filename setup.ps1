<#
.SYNOPSIS
One-command zero-friction installer and runner for TenantBrief on Windows (PowerShell 5.1 or 7+).

.DESCRIPTION
Runs a complete 5-step guided flow from a single command:
  1. Checks PowerShell 7 (pwsh) and installs it automatically via winget if missing.
  2. Installs or updates the TenantBrief module into Documents\PowerShell\Modules\TenantBrief (no git required).
  3. Launches a clean isolated PowerShell 7 session to install/align all prerequisites
     (ZeroTrustAssessment 3.1.0+, pinned Microsoft.Graph.Authentication, ExchangeOnlineManagement,
     ScubaGear + OPA, ORCA, Maester, Teams, SPO) and verifies each item step-by-step.
  4. Connects to your Microsoft 365 tenant (reusing existing App Auth if configured, or running
     one-time Initialize-TenantBriefApp automatically).
  5. Runs a full TenantBrief assessment (-Framework All) and generates the HTML/JSON reports.

Use -InstallOnly to stop after step 3 without starting an assessment.
Use -RunAssessment to skip the confirmation prompt and start the full assessment immediately.

Inspect before running: https://github.com/canercetinkaya/TenantBrief/blob/master/setup.ps1

.EXAMPLE
irm https://raw.githubusercontent.com/canercetinkaya/TenantBrief/master/setup.ps1 | iex

.EXAMPLE
.\setup.ps1 -RunAssessment -Language tr

.EXAMPLE
.\setup.ps1 -InstallOnly -WhatIf
#>
[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [Parameter()]
    [string]$Branch = 'master',

    [Parameter()]
    [string]$InstallPath = (Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'PowerShell\Modules\TenantBrief'),

    [Parameter()]
    [ValidateSet('tr', 'en')]
    [string]$Language = 'tr',

    [Parameter()]
    [string]$OutputPath = (Join-Path $HOME 'TenantBriefReport'),

    [Parameter()]
    [switch]$CoreOnly,

    [Parameter()]
    [switch]$SkipPrerequisites,

    [Parameter()]
    [switch]$InstallOnly,

    [Parameter()]
    [switch]$RunAssessment
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Write-Information -MessageData '====================================================================' -InformationAction Continue
Write-Information -MessageData '  TenantBrief — Tek Komutla Kurulum ve Tam Degerlendirme (v2.1.2)   ' -InformationAction Continue
Write-Information -MessageData '====================================================================' -InformationAction Continue

# [1/5] Ensure PowerShell 7 (pwsh) is available
Write-Information -MessageData '[1/5] Checking PowerShell 7 (pwsh)...' -InformationAction Continue
$pwshCmd = Get-Command -Name 'pwsh' -ErrorAction SilentlyContinue
$pwshPath = if ($pwshCmd) { $pwshCmd.Source } else { $null }
if (-not $pwshPath) {
    $defaultPwsh = Join-Path $env:ProgramFiles 'PowerShell\7\pwsh.exe'
    if (Test-Path -LiteralPath $defaultPwsh) {
        $pwshPath = $defaultPwsh
    }
}

if (-not $pwshPath) {
    $winget = Get-Command -Name 'winget' -ErrorAction SilentlyContinue
    if (-not $winget) {
        throw 'PowerShell 7 (pwsh) is required and winget was not found. Install PowerShell 7 from https://aka.ms/powershell and re-run setup.ps1.'
    }
    if ($PSCmdlet.ShouldProcess('Microsoft.PowerShell (PowerShell 7)', 'Install via winget')) {
        Write-Information -MessageData '      PowerShell 7 not found. Installing automatically via winget...' -InformationAction Continue
        & winget install --id Microsoft.PowerShell -e --source winget --accept-package-agreements --accept-source-agreements
        $defaultPwsh = Join-Path $env:ProgramFiles 'PowerShell\7\pwsh.exe'
        if (Test-Path -LiteralPath $defaultPwsh) {
            $pwshPath = $defaultPwsh
        } else {
            throw 'PowerShell 7 installation finished, but pwsh.exe was not found yet. Open a new terminal and re-run setup.ps1.'
        }
    }
} else {
    Write-Information -MessageData "      OK: PowerShell 7 ready ($pwshPath)" -InformationAction Continue
}

# [2/5] Download or update TenantBrief into the PowerShell 7 Modules folder (zero git dependency)
Write-Information -MessageData "[2/5] Installing/updating TenantBrief module ($Branch)..." -InformationAction Continue
$zipUrl = "https://github.com/canercetinkaya/TenantBrief/archive/refs/heads/$Branch.zip"
if ($PSCmdlet.ShouldProcess($InstallPath, "Download and install TenantBrief ($Branch) from GitHub")) {
    $parentDir = Split-Path -Path $InstallPath -Parent
    if ($parentDir -and -not (Test-Path -LiteralPath $parentDir)) {
        $null = New-Item -ItemType Directory -Path $parentDir -Force
    }

    $gitCmd = Get-Command -Name 'git' -ErrorAction SilentlyContinue
    if ($gitCmd -and (Test-Path -LiteralPath (Join-Path $InstallPath '.git'))) {
        Write-Information -MessageData "      Updating existing git checkout at '$InstallPath'..." -InformationAction Continue
        & git -C $InstallPath pull --ff-only
    } else {
        $tmpRoot = Join-Path ([System.IO.Path]::GetTempPath()) ("tb-setup-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
        $zipFile = Join-Path $tmpRoot 'TenantBrief.zip'
        $extractDir = Join-Path $tmpRoot 'extract'
        try {
            $null = New-Item -ItemType Directory -Path $tmpRoot -Force
            Invoke-WebRequest -Uri $zipUrl -OutFile $zipFile -UseBasicParsing
            Expand-Archive -Path $zipFile -DestinationPath $extractDir -Force
            $innerDir = Get-ChildItem -LiteralPath $extractDir -Directory | Select-Object -First 1
            if (-not $innerDir) {
                throw 'Downloaded archive did not contain an expected TenantBrief directory.'
            }
            if (Test-Path -LiteralPath $InstallPath) {
                Remove-Item -LiteralPath $InstallPath -Recurse -Force
            }
            Move-Item -LiteralPath $innerDir.FullName -Destination $InstallPath -Force
            Write-Information -MessageData "      OK: Installed to '$InstallPath'" -InformationAction Continue
        } finally {
            if (Test-Path -LiteralPath $tmpRoot) {
                Remove-Item -LiteralPath $tmpRoot -Recurse -Force -ErrorAction SilentlyContinue
            }
        }
    }
}

# [3/5] Install/align prerequisites and verify step-by-step in a clean isolated PowerShell 7 session
$psd1Path = Join-Path $InstallPath 'TenantBrief.psd1'
$escapedPsd1 = $psd1Path -replace "'", "''"
if (-not $SkipPrerequisites -and $pwshPath) {
    Write-Information -MessageData '[3/5] Installing & verifying all prerequisites in an isolated PowerShell 7 session...' -InformationAction Continue
    $coreSwitch = if ($CoreOnly) { '-CoreOnly' } else { '' }
    $whatIfSwitch = if ($WhatIfPreference) { '-WhatIf' } else { '' }
    $bootstrapCmd = @"
Import-Module '$escapedPsd1' -Force
Install-TenantBriefPrerequisites -CleanGraphConflicts $coreSwitch $whatIfSwitch | Format-Table Component, Action, Status, Details -AutoSize
Test-TenantBriefPrerequisites | Format-Table Category, Name, Status, InstalledVersion, Details -AutoSize
"@
    if ($PSCmdlet.ShouldProcess('PowerShell 7 isolated session', 'Run Install-TenantBriefPrerequisites -CleanGraphConflicts')) {
        & $pwshPath -NoProfile -ExecutionPolicy Bypass -Command $bootstrapCmd
    }
}

# [4/5 & 5/5] Optionally connect & run full assessment right away in the same isolated PowerShell 7 session
$isInteractive = [Environment]::UserInteractive -and -not $env:CI -and -not $WhatIfPreference
$shouldRunNow = $false
if (-not $InstallOnly -and $pwshPath) {
    if ($RunAssessment) {
        $shouldRunNow = $true
    } elseif ($isInteractive) {
        Write-Information -MessageData '' -InformationAction Continue
        $answer = Read-Host 'Tum on gereksinimler hazir. Simdi tam kiraci degerlendirmesini (Full Assessment) baslatmak ister misiniz? [E/h]'
        if ([string]::IsNullOrWhiteSpace($answer) -or $answer -match '^(e|evet|y|yes)$') {
            $shouldRunNow = $true
        }
    }
}

if ($shouldRunNow -and $PSCmdlet.ShouldProcess('Microsoft 365 Tenant', 'Connect and run full TenantBrief assessment')) {
    Write-Information -MessageData '[4/5] Connecting to Microsoft 365 tenant (zero-popup App Auth)...' -InformationAction Continue
    Write-Information -MessageData '[5/5] Running full assessment (-Framework All)...' -InformationAction Continue
    $escapedOut = $OutputPath -replace "'", "''"
    $runCmd = @"
Import-Module '$escapedPsd1' -Force
`$appCfg = Join-Path `$HOME '.tenantbrief\app-auth.json'
if (-not (Test-Path -LiteralPath `$appCfg)) {
    Write-Information -MessageData '[TenantBrief] First-time setup: creating read-only Entra ID App Auth (1 admin consent)...' -InformationAction Continue
    Initialize-TenantBriefApp
}
Connect-TenantBrief -UseAppAuth
Invoke-TenantBriefAssessment -OutputPath '$escapedOut' -Language '$Language' -Framework All
"@
    & $pwshPath -NoProfile -ExecutionPolicy Bypass -Command $runCmd
} else {
    Write-Information -MessageData '' -InformationAction Continue
    Write-Information -MessageData '[TenantBrief Setup] Kurulum tamamlandi! Istediginiz zaman tek komutla taramayi baslatabilirsiniz:' -InformationAction Continue
    Write-Information -MessageData "  pwsh -Command `"Connect-TenantBrief -UseAppAuth; Invoke-TenantBriefAssessment -OutputPath '$OutputPath' -Language $Language -Framework All`"" -InformationAction Continue
}
