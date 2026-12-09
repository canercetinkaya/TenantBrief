<#
.SYNOPSIS
One-command zero-friction installer and guided runner for TenantBrief on Windows (PowerShell 5.1 or 7+).

.DESCRIPTION
Designed to work cleanly across all user environments:
  - Fresh Windows 10/11 machine (no git, no PowerShell 7, no modules)
  - Existing admin workstation (older ZeroTrustAssessment 2.x, conflicting Graph/EXO versions)
  - Upgrade from older TenantBrief releases (automatically migrates out of OneDrive/Documents into %LOCALAPPDATA%)

Guided 5-step flow:
  1. Checks PowerShell 7 (pwsh) and installs it automatically via winget if missing.
  2. Installs or updates TenantBrief into %LOCALAPPDATA%\TenantBrief\Modules\TenantBrief (never synced to OneDrive)
     and registers it at the front of User PSModulePath, removing any legacy Documents/OneDrive copy.
  3. Launches a clean isolated PowerShell 7 session to install/align all prerequisites
     (ZeroTrustAssessment 3.1.0+, pinned Microsoft.Graph.Authentication & ExchangeOnlineManagement,
     ScubaGear + OPA, ORCA, Maester 3.0+, MicrosoftTeams, SharePoint Online) and flags locked DLLs clearly.
  4. Displays target tenant & asks for explicit confirmation ([y/N]) before connecting or creating any Entra ID App Registration.
  5. Runs a full TenantBrief assessment (-Framework All) and generates HTML/JSON reports.

Use -InstallOnly to stop after step 3 without starting an assessment.
Use -RunAssessment to start the full assessment after prerequisites succeed.

Inspect before running: https://github.com/canercetinkaya/TenantBrief/blob/master/setup.ps1

.EXAMPLE
irm https://raw.githubusercontent.com/canercetinkaya/TenantBrief/master/setup.ps1 | iex

.EXAMPLE
.\setup.ps1 -InstallOnly

.EXAMPLE
.\setup.ps1 -RunAssessment -Language en
#>
[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [Parameter()]
    [string]$Branch = 'master',

    [Parameter()]
    [string]$InstallPath = $(if ($env:LOCALAPPDATA) { Join-Path $env:LOCALAPPDATA 'TenantBrief\Modules\TenantBrief' } else { Join-Path $HOME '.local\share\TenantBrief\Modules\TenantBrief' }),

    [Parameter()]
    [ValidateSet('tr', 'en')]
    [string]$Language = 'en',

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

# Support both direct script invocation (.\setup.ps1 -WhatIf) and Invoke-Expression (irm ... | iex) where $PSCmdlet is not populated
$psCmdletVar = Get-Variable -Name 'PSCmdlet' -ErrorAction SilentlyContinue
$hasPSCmdlet = ($null -ne $psCmdletVar -and $null -ne $psCmdletVar.Value)
$whatIfVar   = Get-Variable -Name 'WhatIfPreference' -ErrorAction SilentlyContinue
$isWhatIf    = [bool](
    ($hasPSCmdlet -and $psCmdletVar.Value.MyInvocation.BoundParameters.ContainsKey('WhatIf') -and [bool]$psCmdletVar.Value.MyInvocation.BoundParameters['WhatIf']) -or
    ($whatIfVar -and [bool]$whatIfVar.Value)
)
$shouldProceed = {
    param([string]$Target, [string]$Action)
    if ($hasPSCmdlet) { return $psCmdletVar.Value.ShouldProcess($Target, $Action) }
    if ($isWhatIf) {
        Write-Information -MessageData "What if: Performing the operation `"$Action`" on target `"$Target`"." -InformationAction Continue
        return $false
    }
    return $true
}

Write-Information -MessageData '========================================================================' -InformationAction Continue
Write-Information -MessageData '  TenantBrief - Guided Setup & Multi-Engine M365 Assessment Bootstrap   ' -InformationAction Continue
Write-Information -MessageData '  Read-only assessment | Local install (outside OneDrive) | Zero-git    ' -InformationAction Continue
Write-Information -MessageData '========================================================================' -InformationAction Continue

# [1/5] Ensure PowerShell 7 (pwsh) is available
Write-Information -MessageData '[Step 1/5] Checking PowerShell 7 (pwsh) runtime...' -InformationAction Continue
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
        throw 'PowerShell 7 (pwsh) is required and winget was not found. Install PowerShell 7 from https://aka.ms/powershell, open a new terminal, and re-run setup.ps1.'
    }
    if (& $shouldProceed 'Microsoft.PowerShell (PowerShell 7)' 'Install via winget') {
        Write-Information -MessageData '           PowerShell 7 not found. Installing automatically via winget...' -InformationAction Continue
        & winget install --id Microsoft.PowerShell -e --source winget --accept-package-agreements --accept-source-agreements
        $defaultPwsh = Join-Path $env:ProgramFiles 'PowerShell\7\pwsh.exe'
        if (Test-Path -LiteralPath $defaultPwsh) {
            $pwshPath = $defaultPwsh
            Write-Information -MessageData "           OK: PowerShell 7 installed ($pwshPath)" -InformationAction Continue
        } else {
            throw 'PowerShell 7 installation finished, but pwsh.exe is not in PATH yet. Close this window, open a NEW terminal, and re-run setup.ps1.'
        }
    }
} else {
    Write-Information -MessageData "           OK: PowerShell 7 ready ($pwshPath)" -InformationAction Continue
}

# [2/5] Install or update TenantBrief locally (outside OneDrive) and register PSModulePath
Write-Information -MessageData "[Step 2/5] Installing/updating TenantBrief ($Branch) locally (outside OneDrive)..." -InformationAction Continue
$zipUrl = "https://github.com/canercetinkaya/TenantBrief/archive/refs/heads/$Branch.zip"
$psModulePathUpdated = $false
if (& $shouldProceed $InstallPath "Download and install TenantBrief ($Branch) from GitHub") {
    $parentDir = Split-Path -Path $InstallPath -Parent
    if ($parentDir -and -not (Test-Path -LiteralPath $parentDir)) {
        $null = New-Item -ItemType Directory -Path $parentDir -Force
    }

    $gitCmd = Get-Command -Name 'git' -ErrorAction SilentlyContinue
    if ($gitCmd -and (Test-Path -LiteralPath (Join-Path $InstallPath '.git'))) {
        Write-Information -MessageData "           Updating existing git checkout at '$InstallPath'..." -InformationAction Continue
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
            Write-Information -MessageData "           OK: Installed to '$InstallPath'" -InformationAction Continue
        } finally {
            if (Test-Path -LiteralPath $tmpRoot) {
                Remove-Item -LiteralPath $tmpRoot -Recurse -Force -ErrorAction SilentlyContinue
            }
        }
    }

    # Register local Modules root at the front of User PSModulePath
    $localModRoot = Split-Path -Path $InstallPath -Parent
    $userModPath = [Environment]::GetEnvironmentVariable('PSModulePath', 'User')
    $parts = @($userModPath -split ';' | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    if ($parts -notcontains $localModRoot) {
        $newUserModPath = (@($localModRoot) + $parts) -join ';'
        [Environment]::SetEnvironmentVariable('PSModulePath', $newUserModPath, 'User')
        if (($env:PSModulePath -split ';') -notcontains $localModRoot) {
            $env:PSModulePath = "$localModRoot;$env:PSModulePath"
        }
        $psModulePathUpdated = $true
        Write-Information -MessageData "           OK: Registered '$localModRoot' in User PSModulePath" -InformationAction Continue
    }

    # Clean legacy OneDrive/Documents copy of TenantBrief so older versions cannot shadow the local install
    $legacyDocsMod = Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'PowerShell\Modules\TenantBrief'
    if ($legacyDocsMod -and ($legacyDocsMod -ne $InstallPath) -and (Test-Path -LiteralPath $legacyDocsMod)) {
        if (& $shouldProceed $legacyDocsMod 'Remove legacy TenantBrief copy from Documents/OneDrive') {
            try {
                Remove-Item -LiteralPath $legacyDocsMod -Recurse -Force -ErrorAction Stop
                Write-Information -MessageData "           OK: Removed legacy copy from '$legacyDocsMod'" -InformationAction Continue
            } catch {
                Write-Warning "[ACTION NEEDED] Could not remove legacy TenantBrief folder '$legacyDocsMod' because another PowerShell window is using it. Close all other PowerShell windows and re-run setup.ps1."
            }
        }
    }
}

# [3/5] Install/align prerequisites and verify step-by-step in a clean isolated PowerShell 7 session
$psd1Path = Join-Path $InstallPath 'TenantBrief.psd1'
$escapedPsd1 = $psd1Path -replace "'", "''"
$hasLockedDll = $false
if (-not $SkipPrerequisites -and $pwshPath) {
    Write-Information -MessageData '[Step 3/5] Aligning all M365 security engines & pinned Graph/EXO versions in an isolated PowerShell 7 session...' -InformationAction Continue
    $coreSwitch = if ($CoreOnly) { '-CoreOnly' } else { '' }
    $whatIfSwitch = if ($isWhatIf) { '-WhatIf' } else { '' }
    $bootstrapCmd = @"
Import-Module '$escapedPsd1' -Force
`$res = @(Install-TenantBriefPrerequisites -CleanGraphConflicts $coreSwitch $whatIfSwitch)
`$res | Format-Table Component, Action, Status, Details -AutoSize
Test-TenantBriefPrerequisites | Format-Table Category, Name, Status, InstalledVersion, Details -AutoSize
if (@(`$res | Where-Object { `$_.Action -eq 'Locked' }).Count -gt 0) { exit 42 }
"@
    if (& $shouldProceed 'PowerShell 7 isolated session' 'Run Install-TenantBriefPrerequisites -CleanGraphConflicts') {
        & $pwshPath -NoProfile -ExecutionPolicy Bypass -Command $bootstrapCmd
        if ($LASTEXITCODE -eq 42) {
            $hasLockedDll = $true
        }
    }
}

if ($hasLockedDll) {
    Write-Information -MessageData '' -InformationAction Continue
    Write-Information -MessageData '========================================================================' -InformationAction Continue
    Write-Information -MessageData '  [ACTION REQUIRED] Conflicting Graph or Exchange DLL is locked in RAM  ' -InformationAction Continue
    Write-Information -MessageData '  Another open PowerShell window is holding an older/newer module DLL.  ' -InformationAction Continue
    Write-Information -MessageData '  1. Close ALL open PowerShell windows (including this one).            ' -InformationAction Continue
    Write-Information -MessageData '  2. Open a FRESH PowerShell 7 (pwsh) window and re-run setup.ps1.      ' -InformationAction Continue
    Write-Information -MessageData '========================================================================' -InformationAction Continue
    return
}

# [4/5 & 5/5] Safe opt-in assessment runner (Enter = No, explicit target tenant & App Registration consent)
$isInteractive = [Environment]::UserInteractive -and -not $env:CI -and -not $isWhatIf
$appCfgPath = Join-Path $HOME '.tenantbrief\app-auth.json'
$hasAppAuth = Test-Path -LiteralPath $appCfgPath
$targetTenantLabel = 'Not selected yet (will prompt during sign-in)'
if ($hasAppAuth) {
    try {
        $cfg = Get-Content -LiteralPath $appCfgPath -Raw | ConvertFrom-Json
        $tName = if ($cfg.PSObject.Properties['TenantDomain'] -and $cfg.TenantDomain) { $cfg.TenantDomain } elseif ($cfg.PSObject.Properties['TenantId'] -and $cfg.TenantId) { $cfg.TenantId } else { 'Unknown' }
        $tId = if ($cfg.PSObject.Properties['TenantId'] -and $cfg.TenantId) { $cfg.TenantId } else { '' }
        $targetTenantLabel = if ($tId -and $tName -ne $tId) { "$tName ($tId) [Saved App Auth]" } else { "$tName [Saved App Auth]" }
    } catch {
        $targetTenantLabel = 'Saved App Auth profile could not be parsed'
    }
}

$shouldRunNow = $false
if (-not $InstallOnly -and $pwshPath) {
    if ($RunAssessment) {
        $shouldRunNow = $true
    } elseif ($isInteractive) {
        Write-Information -MessageData '' -InformationAction Continue
        Write-Information -MessageData "Target Tenant : $targetTenantLabel" -InformationAction Continue
        Write-Information -MessageData "Report Output : $OutputPath (Language: $Language)" -InformationAction Continue
        $answer = Read-Host 'All prerequisites are ready. Start a full read-only tenant assessment now? [y/N] (Enter = finish setup only)'
        if ($answer -match '^(y|yes)$') {
            $shouldRunNow = $true
        }
    }
}

if ($shouldRunNow -and (& $shouldProceed $targetTenantLabel 'Connect and run full TenantBrief assessment')) {
    $useAppAuth = $hasAppAuth
    $approveAppRegistration = $false
    if (-not $hasAppAuth -and $isInteractive) {
        Write-Information -MessageData '' -InformationAction Continue
        Write-Information -MessageData '[Notice] Assessments are 100% read-only. However, one-time App Auth setup (Initialize-TenantBriefApp) creates a read-only Entra ID App Registration and grants read-only API permissions in your tenant.' -InformationAction Continue
        $appAnswer = Read-Host 'Create a read-only Entra ID App Registration for zero-popup sign-in? [y/N] (Enter = No, use interactive browser sign-in with zero tenant changes)'
        if ($appAnswer -match '^(y|yes)$') {
            $approveAppRegistration = $true
            $useAppAuth = $true
        }
    }

    Write-Information -MessageData "[Step 4/5] Connecting to Microsoft 365 tenant ($targetTenantLabel)..." -InformationAction Continue
    Write-Information -MessageData "[Step 5/5] Running full 5-stage assessment (-Framework All -Language $Language)..." -InformationAction Continue
    $escapedOut = $OutputPath -replace "'", "''"
    $connectBlock = if ($approveAppRegistration) {
        "Initialize-TenantBriefApp`nConnect-TenantBrief -UseAppAuth"
    } elseif ($useAppAuth) {
        'Connect-TenantBrief -UseAppAuth'
    } else {
        'Connect-TenantBrief'
    }
    $runCmd = @"
Import-Module '$escapedPsd1' -Force
$connectBlock
Invoke-TenantBriefAssessment -OutputPath '$escapedOut' -Language '$Language' -Framework All
"@
    & $pwshPath -NoProfile -ExecutionPolicy Bypass -Command $runCmd
} else {
    Write-Information -MessageData '' -InformationAction Continue
    Write-Information -MessageData '========================================================================' -InformationAction Continue
    Write-Information -MessageData '  [TenantBrief Setup Complete] Everything is aligned and ready!         ' -InformationAction Continue
    if ($psModulePathUpdated) {
        Write-Information -MessageData '  NOTE: Open a FRESH PowerShell 7 (pwsh) window so the updated          ' -InformationAction Continue
        Write-Information -MessageData '        PSModulePath takes effect automatically.                      ' -InformationAction Continue
    }
    Write-Information -MessageData '  Next step (in a fresh pwsh window):                                   ' -InformationAction Continue
    if ($hasAppAuth) {
        Write-Information -MessageData "    Connect-TenantBrief -UseAppAuth; Invoke-TenantBriefAssessment -OutputPath '$OutputPath' -Language $Language -Framework All" -InformationAction Continue
    } else {
        Write-Information -MessageData "    Connect-TenantBrief; Invoke-TenantBriefAssessment -OutputPath '$OutputPath' -Language $Language -Framework All" -InformationAction Continue
        Write-Information -MessageData '  Optional one-time zero-popup setup: Initialize-TenantBriefApp         ' -InformationAction Continue
    }
    Write-Information -MessageData '========================================================================' -InformationAction Continue
}
