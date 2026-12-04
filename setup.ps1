<#
.SYNOPSIS
One-command zero-friction bootstrapper for TenantBrief on Windows (PowerShell 5.1 or 7+).

.DESCRIPTION
Installs PowerShell 7+ (via winget if missing), downloads or updates TenantBrief directly
into the current user's PowerShell 7 Modules folder (no git required), and launches a clean
isolated PowerShell 7 process to run Install-TenantBriefPrerequisites -CleanGraphConflicts
and Test-TenantBriefPrerequisites.

Inspect before running: https://github.com/canercetinkaya/TenantBrief/blob/master/setup.ps1

.EXAMPLE
irm https://raw.githubusercontent.com/canercetinkaya/TenantBrief/master/setup.ps1 | iex

.EXAMPLE
.\setup.ps1 -CoreOnly

.EXAMPLE
.\setup.ps1 -WhatIf
#>
[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [Parameter()]
    [string]$Branch = 'master',

    [Parameter()]
    [string]$InstallPath = (Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'PowerShell\Modules\TenantBrief'),

    [Parameter()]
    [switch]$CoreOnly,

    [Parameter()]
    [switch]$SkipPrerequisites
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Write-Information -MessageData '[TenantBrief Setup] Starting one-command bootstrap...' -InformationAction Continue

# 1. Ensure PowerShell 7 (pwsh) is available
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
        Write-Information -MessageData '[TenantBrief Setup] Installing PowerShell 7 via winget...' -InformationAction Continue
        & winget install --id Microsoft.PowerShell -e --source winget --accept-package-agreements --accept-source-agreements
        $defaultPwsh = Join-Path $env:ProgramFiles 'PowerShell\7\pwsh.exe'
        if (Test-Path -LiteralPath $defaultPwsh) {
            $pwshPath = $defaultPwsh
        } else {
            throw 'PowerShell 7 installation finished, but pwsh.exe was not found yet. Open a new terminal and re-run setup.ps1.'
        }
    }
}

# 2. Download or update TenantBrief into the PowerShell 7 Modules folder (zero git dependency)
$zipUrl = "https://github.com/canercetinkaya/TenantBrief/archive/refs/heads/$Branch.zip"
if ($PSCmdlet.ShouldProcess($InstallPath, "Download and install TenantBrief ($Branch) from GitHub")) {
    $parentDir = Split-Path -Path $InstallPath -Parent
    if ($parentDir -and -not (Test-Path -LiteralPath $parentDir)) {
        $null = New-Item -ItemType Directory -Path $parentDir -Force
    }

    $gitCmd = Get-Command -Name 'git' -ErrorAction SilentlyContinue
    if ($gitCmd -and (Test-Path -LiteralPath (Join-Path $InstallPath '.git'))) {
        Write-Information -MessageData "[TenantBrief Setup] Updating existing git checkout at '$InstallPath'..." -InformationAction Continue
        & git -C $InstallPath pull --ff-only
    } else {
        $tmpRoot = Join-Path ([System.IO.Path]::GetTempPath()) ("tb-setup-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
        $zipFile = Join-Path $tmpRoot 'TenantBrief.zip'
        $extractDir = Join-Path $tmpRoot 'extract'
        try {
            $null = New-Item -ItemType Directory -Path $tmpRoot -Force
            Write-Information -MessageData "[TenantBrief Setup] Downloading TenantBrief ($Branch) from GitHub..." -InformationAction Continue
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
            Write-Information -MessageData "[TenantBrief Setup] Installed TenantBrief module to '$InstallPath'." -InformationAction Continue
        } finally {
            if (Test-Path -LiteralPath $tmpRoot) {
                Remove-Item -LiteralPath $tmpRoot -Recurse -Force -ErrorAction SilentlyContinue
            }
        }
    }
}

# 3. Run Install-TenantBriefPrerequisites in a clean isolated PowerShell 7 process
if (-not $SkipPrerequisites -and $pwshPath) {
    $psd1Path = Join-Path $InstallPath 'TenantBrief.psd1'
    $coreSwitch = if ($CoreOnly) { '-CoreOnly' } else { '' }
    $whatIfSwitch = if ($WhatIfPreference) { '-WhatIf' } else { '' }
    $escapedPsd1 = $psd1Path -replace "'", "''"
    $bootstrapCmd = @"
Import-Module '$escapedPsd1' -Force
Install-TenantBriefPrerequisites -CleanGraphConflicts $coreSwitch $whatIfSwitch | Format-Table Component, Action, Status, Details -AutoSize
Test-TenantBriefPrerequisites | Format-Table Category, Name, Status, InstalledVersion, Details -AutoSize
"@
    if ($PSCmdlet.ShouldProcess('PowerShell 7 isolated session', 'Run Install-TenantBriefPrerequisites -CleanGraphConflicts')) {
        Write-Information -MessageData '[TenantBrief Setup] Aligning PowerShell modules in a clean PowerShell 7 session...' -InformationAction Continue
        & $pwshPath -NoProfile -ExecutionPolicy Bypass -Command $bootstrapCmd
    }
}

Write-Information -MessageData '' -InformationAction Continue
Write-Information -MessageData '[TenantBrief Setup] Ready! Open a fresh PowerShell 7 (pwsh) window and run:' -InformationAction Continue
Write-Information -MessageData '  Initialize-TenantBriefApp          # One-time setup (1 admin consent)' -InformationAction Continue
Write-Information -MessageData '  Connect-TenantBrief -UseAppAuth    # Zero-popup authentication' -InformationAction Continue
Write-Information -MessageData '  Invoke-TenantBriefAssessment -OutputPath "$HOME\TenantBriefReport" -Language tr -Framework All' -InformationAction Continue
