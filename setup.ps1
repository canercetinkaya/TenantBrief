<#
.SYNOPSIS
One-command zero-friction installer and guided runner for TenantBrief on Windows (PowerShell 5.1 or 7+).

.DESCRIPTION
Designed to work cleanly across all user environments:
  - Fresh Windows 10/11 machine (no git, no PowerShell 7, no modules)
  - Existing admin workstation (older ZeroTrustAssessment 2.x, conflicting Graph/EXO versions)
  - Upgrade from older TenantBrief releases (installs locally and preserves the Documents/OneDrive copy)

Guided 5-step flow:
  1. Checks PowerShell 7 (pwsh) and installs it automatically via winget if missing.
  2. Installs or updates TenantBrief into %LOCALAPPDATA%\TenantBrief\Modules\TenantBrief (never synced to OneDrive)
     and registers the local module path. Existing Documents/OneDrive copies are not removed.
  3. Launches a clean isolated PowerShell 7 session to install/align all prerequisites
     (ZeroTrustAssessment 3.1.0+, pinned Microsoft.Graph.Authentication & ExchangeOnlineManagement,
     ScubaGear + OPA, ORCA, Maester 3.0+, MicrosoftTeams, SharePoint Online) and flags locked DLLs clearly.
  4. Optionally connects to an explicit tenant after confirmation ([y/N]); setup never creates Entra applications.
  5. Runs a full TenantBrief assessment (-Framework All) and generates HTML/JSON reports.

Use -InstallOnly to stop after step 3 without starting an assessment.
Use -RunAssessment -Tenant <tenant-id-or-domain> to start the full assessment after prerequisites succeed.
App-only provisioning is separate: use Initialize-TenantBriefApp in PowerShell 7 if you need it.

Inspect before running: https://github.com/canercetinkaya/TenantBrief/blob/master/setup.ps1

.EXAMPLE
irm https://raw.githubusercontent.com/canercetinkaya/TenantBrief/master/setup.ps1 | iex

.EXAMPLE
.\setup.ps1 -InstallOnly

.EXAMPLE
.\setup.ps1 -RunAssessment -Tenant contoso.onmicrosoft.com -Language en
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
    [switch]$RunAssessment,

    [Parameter()]
    [string]$Tenant
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
if ($Tenant -and $Tenant -notmatch '^[A-Za-z0-9][A-Za-z0-9.-]*$') {
    throw 'Enter a valid tenant ID or domain.'
}
if ($InstallOnly -and $RunAssessment) {
    throw 'Use either -InstallOnly or -RunAssessment, not both.'
}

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

# [1/5] Ensure PowerShell 7 (pwsh) is available (supports classic MSI, MSIX/WindowsApps alias, and AppxPackage)
Write-Information -MessageData '[Step 1/5] Checking PowerShell 7 (pwsh) runtime...' -InformationAction Continue

$resolvePwshPath = {
    # Refresh current process PATH from Machine + User environment so newly installed binaries resolve immediately
    $machinePath = [Environment]::GetEnvironmentVariable('Path', 'Machine')
    $userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
    $combined = @($machinePath, $userPath, $env:PATH) -join ';'
    $env:PATH = ($combined -split ';' | Where-Object { $_ } | Select-Object -Unique) -join ';'

    $cmd = Get-Command -Name 'pwsh' -ErrorAction SilentlyContinue
    if ($cmd -and $cmd.Source -and (Test-Path -LiteralPath $cmd.Source)) {
        return $cmd.Source
    }

    $candidates = @()
    if ($env:ProgramFiles) {
        $candidates += (Join-Path $env:ProgramFiles 'PowerShell\7\pwsh.exe')
        $candidates += (Join-Path $env:ProgramFiles 'PowerShell\7-preview\pwsh.exe')
    }
    if ($env:LOCALAPPDATA) {
        $candidates += (Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps\pwsh.exe')
    }

    foreach ($cand in $candidates) {
        if (Test-Path -LiteralPath $cand) {
            return $cand
        }
    }

    # Direct MSIX / Store package fallback (e.g. winget delivering PowerShell-7.7.x.msixbundle)
    $appxCmd = Get-Command -Name 'Get-AppxPackage' -ErrorAction SilentlyContinue
    if ($appxCmd) {
        try {
            $pkg = Get-AppxPackage -Name 'Microsoft.PowerShell*' -ErrorAction SilentlyContinue |
                Sort-Object -Property Version -Descending |
                Select-Object -First 1
            if ($pkg -and $pkg.InstallLocation) {
                $appxPwsh = Join-Path $pkg.InstallLocation 'pwsh.exe'
                if (Test-Path -LiteralPath $appxPwsh) {
                    return $appxPwsh
                }
            }
        } catch {
            # Ignore Appx query errors on restricted systems
        }
    }

    return $null
}

$pwshPath = & $resolvePwshPath

if (-not $pwshPath) {
    $winget = Get-Command -Name 'winget' -ErrorAction SilentlyContinue
    if (-not $winget) {
        throw 'PowerShell 7 (pwsh) is required and winget was not found. Install PowerShell 7 from https://aka.ms/powershell, open a new terminal, and re-run setup.ps1.'
    }
    if (& $shouldProceed 'Microsoft.PowerShell (PowerShell 7)' 'Install via winget') {
        Write-Information -MessageData '           PowerShell 7 not found. Installing automatically via winget...' -InformationAction Continue
        & winget install --id Microsoft.PowerShell -e --source winget --accept-package-agreements --accept-source-agreements
        for ($attempt = 1; $attempt -le 3; $attempt++) {
            $pwshPath = & $resolvePwshPath
            if ($pwshPath) { break }
            Start-Sleep -Seconds 2
        }
        if ($pwshPath) {
            Write-Information -MessageData "           OK: PowerShell 7 installed ($pwshPath)" -InformationAction Continue
        } else {
            throw 'PowerShell 7 installation finished, but pwsh.exe could not be located in Program Files, WindowsApps, or AppxPackage. Close this window, open a NEW terminal, and re-run setup.ps1.'
        }
    }
} else {
    Write-Information -MessageData "           OK: PowerShell 7 ready ($pwshPath)" -InformationAction Continue
}

# [2/5 & 3/5] Download and verify a replacement before moving the installed copy.
$InstallPath = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($InstallPath)
$pathRoot = [IO.Path]::GetPathRoot($InstallPath)
if ($InstallPath -eq $pathRoot) { throw 'InstallPath must name a TenantBrief module directory, not a filesystem root.' }
$InstallPath = $InstallPath.TrimEnd([char[]]@([IO.Path]::DirectorySeparatorChar, [IO.Path]::AltDirectorySeparatorChar))
$psd1Path = Join-Path $InstallPath 'TenantBrief.psd1'
$psModulePathUpdated = $false
if (-not (& $shouldProceed $InstallPath "Stage, verify and install TenantBrief ($Branch) from GitHub")) {
    return
}

$parentDir = Split-Path -Path $InstallPath -Parent
if (-not $parentDir) { throw 'InstallPath must name a TenantBrief module directory, not a filesystem root.' }
$moduleGuid = [guid]'b7e4c1a2-9d3f-4e8a-9b1c-5f2a8d4e6c10'
if (Test-Path -LiteralPath $InstallPath) {
    $existing = Get-Item -LiteralPath $InstallPath -Force
    if (-not $existing.PSIsContainer -or ($existing.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
        -not (Test-Path -LiteralPath $psd1Path -PathType Leaf)) {
        throw "Refusing to replace '$InstallPath': it is not a recognized TenantBrief directory."
    }
    if (Test-Path -LiteralPath (Join-Path $InstallPath '.git')) {
        throw "Refusing to modify the Git checkout at '$InstallPath'. Update it with Git or select another install path."
    }
    $installedManifest = Import-PowerShellDataFile -LiteralPath $psd1Path
    if (-not $installedManifest.ContainsKey('GUID') -or [string]$installedManifest.GUID -ne [string]$moduleGuid) {
        throw "Refusing to replace '$InstallPath': its manifest is not recognized as TenantBrief."
    }
}
if (-not (Test-Path -LiteralPath $parentDir)) {
    $null = New-Item -ItemType Directory -Path $parentDir -Force
}

$token = [guid]::NewGuid().ToString('N')
$stagePath = Join-Path $parentDir ".tenantbrief-stage-$token"
$backupPath = Join-Path $parentDir ".tenantbrief-backup-$token"
$zipPath = Join-Path $stagePath 'TenantBrief.zip'
$extractPath = Join-Path $stagePath 'extract'
$zipUrl = "https://github.com/canercetinkaya/TenantBrief/archive/refs/heads/$Branch.zip"

try {
    Write-Information -MessageData "[Step 2/5] Downloading TenantBrief ($Branch) into a local staging directory..." -InformationAction Continue
    $null = New-Item -ItemType Directory -Path $stagePath
    Invoke-WebRequest -Uri $zipUrl -OutFile $zipPath -UseBasicParsing
    Expand-Archive -LiteralPath $zipPath -DestinationPath $extractPath
    $roots = @(Get-ChildItem -LiteralPath $extractPath -Force)
    if ($roots.Count -ne 1 -or -not $roots[0].PSIsContainer) {
        throw 'Downloaded archive must contain exactly one TenantBrief directory.'
    }
    $modulePath = $roots[0].FullName
    $stagedManifestPath = Join-Path $modulePath 'TenantBrief.psd1'
    if (-not (Test-Path -LiteralPath $stagedManifestPath -PathType Leaf)) {
        throw 'Downloaded archive did not contain the TenantBrief module manifest.'
    }
    $stagedManifest = Import-PowerShellDataFile -LiteralPath $stagedManifestPath
    if (-not $stagedManifest.ContainsKey('GUID') -or [string]$stagedManifest.GUID -ne [string]$moduleGuid) {
        throw 'Downloaded module manifest does not identify TenantBrief.'
    }

    Write-Information -MessageData '[Step 3/5] Validating the staged module in an isolated PowerShell 7 session...' -InformationAction Continue
    $escapedStagedManifest = $stagedManifestPath -replace "'", "''"
    $coreSwitch = if ($CoreOnly) { '-CoreOnly' } else { '' }
    $prerequisiteCommand = if ($SkipPrerequisites) { '' } else {
@"
`$res = @(Install-TenantBriefPrerequisites $coreSwitch)
`$res | Format-Table Component, Action, Status, Details -AutoSize
if (@(`$res | Where-Object { `$_.Action -eq 'Locked' }).Count -gt 0) { exit 42 }
if (@(`$res | Where-Object { `$_.Status -eq 'Error' }).Count -gt 0) { exit 1 }
`$validation = @(Test-TenantBriefPrerequisites)
`$validation | Format-Table Category, Name, Status, InstalledVersion, Details -AutoSize
if (@(`$validation | Where-Object { `$_.Status -in @('Missing', 'Error') }).Count -gt 0) { exit 1 }
"@
    }
    $bootstrapCmd = @"
`$ErrorActionPreference = 'Stop'
Import-Module '$escapedStagedManifest' -Force -ErrorAction Stop
$prerequisiteCommand
exit 0
"@
    & $pwshPath -NoProfile -ExecutionPolicy Bypass -Command $bootstrapCmd
    if ($LASTEXITCODE -eq 42) {
        throw '[ACTION REQUIRED] Conflicting Graph or Exchange DLL is locked. Close other PowerShell sessions and retry. The existing installation was not replaced.'
    }
    if ($LASTEXITCODE -ne 0) {
        throw "TenantBrief prerequisite setup failed (PowerShell exit code $LASTEXITCODE). No assessment was started; the existing installation was not replaced."
    }

    # Both paths share a filesystem. Retain the previous valid installation; never delete it in setup.
    if (Test-Path -LiteralPath $InstallPath) {
        [IO.Directory]::Move($InstallPath, $backupPath)
    }
    try {
        [IO.Directory]::Move($modulePath, $InstallPath)
    } catch {
        if ((Test-Path -LiteralPath $backupPath) -and -not (Test-Path -LiteralPath $InstallPath)) {
            try {
                [IO.Directory]::Move($backupPath, $InstallPath)
            } catch {
                throw "Installation and automatic rollback failed. The previous copy remains at '$backupPath'. Restore it manually."
            }
        }
        if (Test-Path -LiteralPath $backupPath) {
            throw "Installation failed. The previous copy remains at '$backupPath'. The destination is occupied; review both paths before restoring."
        }
        throw
    }
    Write-Information -MessageData "           OK: Installed to '$InstallPath'" -InformationAction Continue
    if (Test-Path -LiteralPath $backupPath) {
        Write-Information -MessageData "           Previous copy retained at '$backupPath'" -InformationAction Continue
    }
} finally {
    if (Test-Path -LiteralPath $stagePath) {
        Remove-Item -LiteralPath $stagePath -Recurse -Force -ErrorAction SilentlyContinue
    }
}

# Register the local module root only after the staged module and requested prerequisites succeeded.
$localModRoot = Split-Path -Path $InstallPath -Parent
$separator = [IO.Path]::PathSeparator
$userModPath = [Environment]::GetEnvironmentVariable('PSModulePath', 'User')
$parts = @($userModPath -split [regex]::Escape([string]$separator) | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
if ($parts -notcontains $localModRoot) {
    [Environment]::SetEnvironmentVariable('PSModulePath', ((@($localModRoot) + $parts) -join $separator), 'User')
    $psModulePathUpdated = $true
    Write-Information -MessageData "           OK: Registered '$localModRoot' in User PSModulePath" -InformationAction Continue
}
if (($env:PSModulePath -split [regex]::Escape([string]$separator)) -notcontains $localModRoot) {
    $env:PSModulePath = "$localModRoot$separator$env:PSModulePath"
}
$escapedPsd1 = $psd1Path -replace "'", "''"

# [4/5 & 5/5] Optional read-only assessment. App provisioning is never part of setup.
$isInteractive = [Environment]::UserInteractive -and -not $env:CI
$appCfgPath = Join-Path $HOME '.tenantbrief/app-auth.json'
$savedTenantId = ''
$savedTenantName = ''
if (Test-Path -LiteralPath $appCfgPath -PathType Leaf) {
    try {
        $cfg = Get-Content -LiteralPath $appCfgPath -Raw | ConvertFrom-Json
        if ($cfg.PSObject.Properties['TenantId'] -and [string]$cfg.TenantId -match '^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$') {
            $savedTenantId = [string]$cfg.TenantId
            if ($cfg.PSObject.Properties['TenantDomain']) { $savedTenantName = [string]$cfg.TenantDomain }
            if (-not $savedTenantName -and $cfg.PSObject.Properties['Organization']) { $savedTenantName = [string]$cfg.Organization }
        }
    } catch {
        Write-Warning 'The saved App Auth profile could not be read. No app registration will be created by setup.'
    }
}
$useAppAuth = [bool]($savedTenantId -and (-not $Tenant -or $Tenant -eq $savedTenantId -or ($savedTenantName -and $Tenant -eq $savedTenantName)))
$resolvedTenant = if ($useAppAuth) { $savedTenantId } else { $Tenant }
$targetTenantLabel = if (-not $resolvedTenant) { 'Not selected; specify a tenant before sign-in' }
    elseif ($useAppAuth -and $savedTenantName) { "$savedTenantName ($resolvedTenant) [Saved App Auth]" }
    elseif ($useAppAuth) { "$resolvedTenant [Saved App Auth]" }
    else { $resolvedTenant }

$shouldRunNow = $false
if (-not $InstallOnly -and $pwshPath) {
    if ($RunAssessment) {
        $shouldRunNow = $true
    } elseif ($isInteractive) {
        Write-Information -MessageData '' -InformationAction Continue
        Write-Information -MessageData "Target Tenant : $targetTenantLabel" -InformationAction Continue
        Write-Information -MessageData "Report Output : $OutputPath (Language: $Language)" -InformationAction Continue
        $prereqLabel = if ($SkipPrerequisites) { 'Prerequisite verification was skipped.' } else { 'Prerequisites were verified.' }
        $answer = Read-Host "$prereqLabel Start a full read-only tenant assessment now? [y/N] (Enter = finish setup only)"
        if ($answer -match '^(y|yes)$') {
            $shouldRunNow = $true
        }
    }
}

if ($shouldRunNow -and -not $resolvedTenant) {
    if (-not $isInteractive) {
        throw 'An explicit -Tenant is required to run an assessment without a saved App Auth profile.'
    }
    $resolvedTenant = (Read-Host 'Enter the exact tenant ID or domain (Enter = cancel assessment)').Trim()
    if (-not $resolvedTenant) {
        Write-Information -MessageData 'Assessment cancelled; installation complete.' -InformationAction Continue
        return
    }
    if ($resolvedTenant -notmatch '^[A-Za-z0-9][A-Za-z0-9.-]*$') { throw 'Enter a valid tenant ID or domain.' }
    $targetTenantLabel = $resolvedTenant
    if ((Read-Host "Connect to tenant '$targetTenantLabel' for read-only assessment? [y/N]") -notmatch '^(y|yes)$') {
        Write-Information -MessageData 'Assessment cancelled; installation complete.' -InformationAction Continue
        return
    }
}

if ($shouldRunNow -and (& $shouldProceed $targetTenantLabel 'Connect and run full TenantBrief assessment')) {
    Write-Information -MessageData "[Step 4/5] Connecting to Microsoft 365 tenant ($targetTenantLabel)..." -InformationAction Continue
    Write-Information -MessageData "[Step 5/5] Running full 5-stage assessment (-Framework All -Language $Language)..." -InformationAction Continue
    $escapedOut = $OutputPath -replace "'", "''"
    $escapedTenant = $resolvedTenant -replace "'", "''"
    $connectBlock = if ($useAppAuth) {
        "Connect-TenantBrief -Tenant '$escapedTenant' -UseAppAuth"
    } else {
        "Connect-TenantBrief -Tenant '$escapedTenant'"
    }
    $runCmd = @"
`$ErrorActionPreference = 'Stop'
Import-Module '$escapedPsd1' -Force -ErrorAction Stop
$connectBlock
Invoke-TenantBriefAssessment -OutputPath '$escapedOut' -Language '$Language' -Framework All
"@
    & $pwshPath -NoProfile -ExecutionPolicy Bypass -Command $runCmd
    if ($LASTEXITCODE -ne 0) { throw "TenantBrief assessment failed (PowerShell exit code $LASTEXITCODE)." }
} else {
    Write-Information -MessageData '' -InformationAction Continue
    Write-Information -MessageData '========================================================================' -InformationAction Continue
    $completeMessage = if ($SkipPrerequisites) { 'TenantBrief Setup Complete (prerequisite checks skipped).' } else { '[TenantBrief Setup Complete] Prerequisites verified.' }
    Write-Information -MessageData "  $completeMessage" -InformationAction Continue
    if ($psModulePathUpdated) {
        Write-Information -MessageData '  NOTE: Open a FRESH PowerShell 7 (pwsh) window so the updated          ' -InformationAction Continue
        Write-Information -MessageData '        PSModulePath takes effect automatically.                      ' -InformationAction Continue
    }
    Write-Information -MessageData '  Next step (in a fresh pwsh window):                                   ' -InformationAction Continue
    if ($useAppAuth) {
        Write-Information -MessageData "    Connect-TenantBrief -UseAppAuth; Invoke-TenantBriefAssessment -OutputPath '$OutputPath' -Language $Language -Framework All" -InformationAction Continue
    } else {
        Write-Information -MessageData "    Connect-TenantBrief -Tenant <tenant-id-or-domain>; Invoke-TenantBriefAssessment -OutputPath '$OutputPath' -Language $Language -Framework All" -InformationAction Continue
        Write-Information -MessageData '  Optional one-time zero-popup setup: Initialize-TenantBriefApp         ' -InformationAction Continue
    }
    Write-Information -MessageData '========================================================================' -InformationAction Continue
}
