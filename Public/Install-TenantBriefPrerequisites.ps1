function Install-TenantBriefPrerequisites {
    <#
    .SYNOPSIS
    Installs and updates all PowerShell modules and binaries required for a clean, conflict-free TenantBrief run.

    .DESCRIPTION
    Explicitly installs or updates ZeroTrustAssessment (v3.1.0+), aligns the exact pinned
    Microsoft.Graph.Authentication version required by ZeroTrustAssessment to prevent
    .NET AppDomain assembly version collisions, installs ExchangeOnlineManagement, and
    (unless -CoreOnly is specified) installs ScubaGear + OPA, ORCA, Maester, powershell-yaml,
    MicrosoftTeams, and Microsoft.Online.SharePoint.PowerShell into CurrentUser scope.

    TenantBrief never modifies local modules automatically unless you explicitly run this
    command or pass -AutoFixDependencies to Connect-TenantBrief. Supports -WhatIf.

    .EXAMPLE
    Install-TenantBriefPrerequisites

    .EXAMPLE
    Install-TenantBriefPrerequisites -CoreOnly -WhatIf

    .EXAMPLE
    Install-TenantBriefPrerequisites -CleanGraphConflicts
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseSingularNouns', '', Justification = 'Public API name aligned with Test-TenantBriefPrerequisites.')]
    [CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'Medium')]
    [OutputType([PSCustomObject])]
    param(
        [Parameter()]
        [switch]$CoreOnly,

        [Parameter()]
        [switch]$CleanGraphConflicts
    )

    if ($PSVersionTable.PSVersion.Major -lt 7) {
        Write-Warning "[TenantBrief] PowerShell $($PSVersionTable.PSVersion) detected. Live TenantBrief runs require PowerShell 7+ (recommended 7.6+). Install via: winget install --id Microsoft.PowerShell -e --source winget"
    }

    $actions = New-Object System.Collections.Generic.List[object]

    $installOrUpdate = {
        param(
            [string]$ModuleName,
            [string]$MinimumVersion = '',
            [string]$RequiredVersion = ''
        )

        $installed = @(Get-Module -ListAvailable -Name $ModuleName -ErrorAction SilentlyContinue | Sort-Object Version -Descending)
        $latestLocal = if ($installed.Count -gt 0) { $installed[0] } else { $null }

        $needsAction = $false
        $reason = 'Already installed'
        if (-not $latestLocal) {
            $needsAction = $true
            $reason = 'Not installed'
        } elseif (-not [string]::IsNullOrWhiteSpace($RequiredVersion)) {
            $hasExact = @($installed | Where-Object { $_.Version.ToString() -eq $RequiredVersion }).Count -gt 0
            if (-not $hasExact) {
                $needsAction = $true
                $reason = "Pinned v$RequiredVersion missing (installed: $($latestLocal.Version))"
            }
        } elseif (-not [string]::IsNullOrWhiteSpace($MinimumVersion)) {
            if ($latestLocal.Version -lt [version]$MinimumVersion) {
                $needsAction = $true
                $reason = "Outdated v$($latestLocal.Version) (< v$MinimumVersion)"
            }
        }

        if (-not $needsAction) {
            $actions.Add([PSCustomObject]@{ Component = $ModuleName; Action = 'Skipped'; Status = 'Ready'; Details = "v$($latestLocal.Version) ($reason)" })
            return
        }

        $targetDesc = if ($RequiredVersion) { "$ModuleName v$RequiredVersion" } elseif ($MinimumVersion) { "$ModuleName (>= v$MinimumVersion)" } else { $ModuleName }
        if (-not $PSCmdlet.ShouldProcess($targetDesc, "Install/Update module from PSGallery (CurrentUser)")) {
            $actions.Add([PSCustomObject]@{ Component = $ModuleName; Action = 'WhatIf'; Status = 'Planned'; Details = $reason })
            return
        }

        Write-Information -MessageData "[TenantBrief] Installing/updating $targetDesc ($reason)..." -InformationAction Continue
        try {
            $params = @{
                Name         = $ModuleName
                Repository   = 'PSGallery'
                Scope        = 'CurrentUser'
                Force        = $true
                AllowClobber = $true
                ErrorAction  = 'Stop'
            }
            if (-not [string]::IsNullOrWhiteSpace($RequiredVersion)) {
                $params['RequiredVersion'] = $RequiredVersion
            }
            Install-Module @params
            $after = Get-Module -ListAvailable -Name $ModuleName -ErrorAction SilentlyContinue | Sort-Object Version -Descending | Select-Object -First 1
            $verStr = if ($after) { "v$($after.Version)" } else { 'installed' }
            $actions.Add([PSCustomObject]@{ Component = $ModuleName; Action = 'Installed'; Status = 'Ready'; Details = $verStr })
        } catch {
            Write-Warning "[TenantBrief] Failed to install/update '$ModuleName': $($_.Exception.Message)"
            $actions.Add([PSCustomObject]@{ Component = $ModuleName; Action = 'Failed'; Status = 'Error'; Details = $_.Exception.Message })
        }
    }

    # 1. Core: ZeroTrustAssessment (>= 3.1.0)
    & $installOrUpdate 'ZeroTrustAssessment' '3.1.0' ''

    # 2. Ensure exact Microsoft.Graph.Authentication & ExchangeOnlineManagement versions pinned by ZeroTrustAssessment are installed
    $pinInfo = Get-TenantBriefPinnedGraphVersion
    if (-not [string]::IsNullOrWhiteSpace($pinInfo.RequiredGraphVersion)) {
        & $installOrUpdate 'Microsoft.Graph.Authentication' '' $pinInfo.RequiredGraphVersion
    }
    if (-not [string]::IsNullOrWhiteSpace($pinInfo.RequiredExoVersion)) {
        & $installOrUpdate 'ExchangeOnlineManagement' '' $pinInfo.RequiredExoVersion
    } else {
        & $installOrUpdate 'ExchangeOnlineManagement' '3.5.0' ''
    }

    # 3. Full 5-stage optional engines (unless -CoreOnly)
    if (-not $CoreOnly) {
        $graphBetaTeamsPin = if ($pinInfo.PSObject.Properties['RequiredGraphBetaTeamsVersion'] -and -not [string]::IsNullOrWhiteSpace($pinInfo.RequiredGraphBetaTeamsVersion)) {
            [string]$pinInfo.RequiredGraphBetaTeamsVersion
        } elseif (-not [string]::IsNullOrWhiteSpace($pinInfo.RequiredGraphVersion)) {
            [string]$pinInfo.RequiredGraphVersion
        } else {
            ''
        }
        $engineSpecs = @(
            @{ Name = 'ScubaGear';                  Min = '2.0.0'; Req = '' },
            @{ Name = 'ORCA';                       Min = '2.8.1'; Req = '' },
            @{ Name = 'Maester';                    Min = '3.0.0'; Req = '' },
            @{ Name = 'powershell-yaml';            Min = '';      Req = '' },
            @{ Name = 'MicrosoftTeams';             Min = '8.1.0'; Req = '' },
            @{ Name = 'Microsoft.Graph.Beta.Teams'; Min = '';      Req = $graphBetaTeamsPin }
        )
        foreach ($es in $engineSpecs) {
            & $installOrUpdate $es.Name $es.Min $es.Req
        }

        # SharePoint Online module in WindowsPowerShell\Modules for PS7/WinPS5 compatibility
        $docsDir = [Environment]::GetFolderPath('MyDocuments')
        $winPsModDir = if ($docsDir) { Join-Path $docsDir 'WindowsPowerShell\Modules' } else { Join-Path $HOME 'Documents\WindowsPowerShell\Modules' }
        $spoReq = if ($pinInfo.RequiredSpoVersion) { $pinInfo.RequiredSpoVersion } else { '16.0.27612.12000' }
        $spoTarget = Join-Path $winPsModDir "Microsoft.Online.SharePoint.PowerShell\$spoReq"
        if (-not (Test-Path -LiteralPath $spoTarget)) {
            if ($PSCmdlet.ShouldProcess("Microsoft.Online.SharePoint.PowerShell v$spoReq", "Save module into $winPsModDir")) {
                try {
                    if (-not (Test-Path -LiteralPath $winPsModDir)) {
                        $null = New-Item -ItemType Directory -Path $winPsModDir -Force -ErrorAction Stop
                    }
                    Save-Module -Name 'Microsoft.Online.SharePoint.PowerShell' -RequiredVersion $spoReq -Repository PSGallery -Path $winPsModDir -Force -ErrorAction Stop
                    $actions.Add([PSCustomObject]@{ Component = 'Microsoft.Online.SharePoint.PowerShell'; Action = 'Installed'; Status = 'Ready'; Details = "v$spoReq in WindowsPowerShell\Modules" })
                } catch {
                    Write-Warning "[TenantBrief] Could not save Microsoft.Online.SharePoint.PowerShell v${spoReq}: $($_.Exception.Message)"
                    $actions.Add([PSCustomObject]@{ Component = 'Microsoft.Online.SharePoint.PowerShell'; Action = 'Failed'; Status = 'Warning'; Details = $_.Exception.Message })
                }
            } else {
                $actions.Add([PSCustomObject]@{ Component = 'Microsoft.Online.SharePoint.PowerShell'; Action = 'WhatIf'; Status = 'Planned'; Details = "Would save v$spoReq into WindowsPowerShell\Modules" })
            }
        } else {
            $actions.Add([PSCustomObject]@{ Component = 'Microsoft.Online.SharePoint.PowerShell'; Action = 'Skipped'; Status = 'Ready'; Details = "v$spoReq present" })
        }

        # ScubaGear OPA executable
        $opaExe = if ($env:USERPROFILE) { Join-Path $env:USERPROFILE '.scubagear\Tools\opa_windows_amd64.exe' } else { '' }
        if ($opaExe -and -not (Test-Path -LiteralPath $opaExe) -and (Get-Module -ListAvailable -Name 'ScubaGear' -ErrorAction SilentlyContinue)) {
            if ($PSCmdlet.ShouldProcess('ScubaGear OPA executable', 'Download via Install-OPAforSCuBA')) {
                try {
                    Set-StrictMode -Off
                    Import-Module ScubaGear -ErrorAction SilentlyContinue -WarningAction SilentlyContinue 6>$null 3>$null 2>$null | Out-Null
                    Install-OPAforSCuBA | Out-Null
                    $actions.Add([PSCustomObject]@{ Component = 'ScubaGear OPA'; Action = 'Installed'; Status = 'Ready'; Details = $opaExe })
                } catch {
                    Write-Warning "[TenantBrief] Could not install OPA: $($_.Exception.Message)"
                    $actions.Add([PSCustomObject]@{ Component = 'ScubaGear OPA'; Action = 'Failed'; Status = 'Warning'; Details = $_.Exception.Message })
                } finally {
                    Set-StrictMode -Version Latest
                }
            } else {
                $actions.Add([PSCustomObject]@{ Component = 'ScubaGear OPA'; Action = 'WhatIf'; Status = 'Planned'; Details = 'Would download OPA via Install-OPAforSCuBA' })
            }
        } elseif ($opaExe -and (Test-Path -LiteralPath $opaExe)) {
            $actions.Add([PSCustomObject]@{ Component = 'ScubaGear OPA'; Action = 'Skipped'; Status = 'Ready'; Details = 'OPA executable present' })
        }
    }

    # 4. Final Graph & EXO conflict cleanup AFTER all optional engines (e.g. Maester 3.0) finish installing dependencies
    $pinnedCleanupPairs = @()
    if (-not [string]::IsNullOrWhiteSpace($pinInfo.RequiredGraphVersion)) {
        $pinnedCleanupPairs += @{ Name = 'Microsoft.Graph.Authentication'; Pinned = $pinInfo.RequiredGraphVersion }
    }
    if ($pinInfo.PSObject.Properties['RequiredGraphBetaTeamsVersion'] -and -not [string]::IsNullOrWhiteSpace($pinInfo.RequiredGraphBetaTeamsVersion)) {
        $pinnedCleanupPairs += @{ Name = 'Microsoft.Graph.Beta.Teams'; Pinned = $pinInfo.RequiredGraphBetaTeamsVersion }
    } elseif (-not [string]::IsNullOrWhiteSpace($pinInfo.RequiredGraphVersion)) {
        $pinnedCleanupPairs += @{ Name = 'Microsoft.Graph.Beta.Teams'; Pinned = $pinInfo.RequiredGraphVersion }
    }
    if (-not [string]::IsNullOrWhiteSpace($pinInfo.RequiredExoVersion)) {
        $pinnedCleanupPairs += @{ Name = 'ExchangeOnlineManagement'; Pinned = $pinInfo.RequiredExoVersion }
    }
    if ($CleanGraphConflicts) {
        foreach ($pair in $pinnedCleanupPairs) {
            $allCopies = @(Get-Module -ListAvailable -Name $pair.Name -ErrorAction SilentlyContinue)
            foreach ($gm in $allCopies) {
                if ($gm.Version.ToString() -ne $pair.Pinned -and $gm.ModuleBase -like "$($env:USERPROFILE)*") {
                    if ($PSCmdlet.ShouldProcess($gm.ModuleBase, "Remove conflicting $($pair.Name) v$($gm.Version) (keep pinned v$($pair.Pinned))")) {
                        try {
                            Remove-Item -LiteralPath $gm.ModuleBase -Recurse -Force -ErrorAction Stop
                            $actions.Add([PSCustomObject]@{ Component = "$($pair.Name) v$($gm.Version)"; Action = 'Removed'; Status = 'Cleaned'; Details = "Aligned to v$($pair.Pinned)" })
                        } catch {
                            Write-Warning "[TenantBrief] Could not remove '$($gm.ModuleBase)' (close other PowerShell windows holding the DLL): $($_.Exception.Message)"
                            $actions.Add([PSCustomObject]@{ Component = "$($pair.Name) v$($gm.Version)"; Action = 'Locked'; Status = 'Warning'; Details = $_.Exception.Message })
                        }
                    } else {
                        $actions.Add([PSCustomObject]@{ Component = "$($pair.Name) v$($gm.Version)"; Action = 'WhatIf'; Status = 'Planned'; Details = "Would remove to align with v$($pair.Pinned)" })
                    }
                }
            }
        }
    }

    $postPin = Get-TenantBriefPinnedGraphVersion
    if ($postPin.HasLoadedConflict) {
        Write-Warning "[TenantBrief] A different Microsoft.Graph.Authentication assembly (v$($postPin.LoadedGraphVersion)) is already loaded in this PowerShell window. Open a FRESH PowerShell 7 window before running Initialize-TenantBriefApp or Connect-TenantBrief."
    } else {
        Write-Information -MessageData '[TenantBrief] Prerequisite bootstrap complete. Next: Initialize-TenantBriefApp (one-time) -> Connect-TenantBrief -UseAppAuth -> Invoke-TenantBriefAssessment' -InformationAction Continue
    }

    return $actions.ToArray()
}
