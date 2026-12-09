function Test-TenantBriefPrerequisites {
    <#
    .SYNOPSIS
    Runs a strictly read-only preflight check of TenantBrief modules, OPA binary, and M365 sessions.

    .DESCRIPTION
    Inspects locally installed PowerShell modules (ZeroTrustAssessment, ScubaGear, ORCA, Maester,
    MicrosoftTeams, Microsoft.Online.SharePoint.PowerShell, powershell-yaml), the ScubaGear OPA
    executable, and active Microsoft Graph / Exchange Online / SharePoint Online / Teams sessions.
    Makes zero changes to the local machine or tenant.

    .EXAMPLE
    Test-TenantBriefPrerequisites | Format-Table Category, Name, Status, InstalledVersion, Details
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter()]
        [switch]$AuthPlan,

        [Parameter()]
        [Alias('Profile')]
        [ValidateSet('Quick', 'Full')]
        [string]$AuthProfile = 'Quick',

        [Parameter()]
        [switch]$IncludeAzure,

        [Parameter()]
        [switch]$SkipTeams,

        [Parameter()]
        [switch]$SkipSharePoint,

        [Parameter()]
        [switch]$ScubaInteractiveLogin,

        [Parameter()]
        [ValidateSet('aad', 'securitysuite', 'exo', 'sharepoint', 'teams', 'powerplatform', 'powerbi')]
        [string[]]$ScubaProducts = @('aad', 'securitysuite', 'exo', 'sharepoint', 'teams', 'powerplatform', 'powerbi')
    )

    if ($AuthPlan) {
        $plan = Get-TenantBriefAuthPlan `
            -AuthProfile $AuthProfile `
            -IncludeAzure:$IncludeAzure `
            -SkipTeams:$SkipTeams `
            -SkipSharePoint:$SkipSharePoint `
            -ScubaInteractiveLogin:$ScubaInteractiveLogin `
            -ScubaProducts $ScubaProducts
        Write-TenantBriefAuthBriefing -Plan $plan
        return $plan
    }

    $results = New-Object System.Collections.Generic.List[object]

    $psVer = $PSVersionTable.PSVersion
    $psStatus = if ($psVer.Major -ge 7 -and $psVer.Minor -ge 4) { 'Ready' } elseif ($psVer.Major -ge 7) { 'Warning' } else { 'Missing' }
    $results.Add([PSCustomObject]@{
        Category         = 'Runtime'
        Name             = 'PowerShell'
        Status           = $psStatus
        InstalledVersion = $psVer.ToString()
        Details          = if ($psStatus -eq 'Ready') { 'PowerShell 7.4+ detected' } elseif ($psStatus -eq 'Warning') { 'PowerShell 7.0-7.3 detected (7.4+ / 7.6+ recommended for live runs)' } else { 'Windows PowerShell 5.1 detected; PowerShell 7+ required for live runs' }
        Remedy           = if ($psStatus -eq 'Ready') { '' } else { 'winget install --id Microsoft.PowerShell -e --source winget' }
    })

    $moduleSpecs = @(
        @{ Name = 'ZeroTrustAssessment'; Required = $true;  MinVersion = '3.0.0'; InstallCmd = 'Install-TenantBriefPrerequisites' },
        @{ Name = 'ExchangeOnlineManagement'; Required = $false; MinVersion = ''; InstallCmd = 'Install-TenantBriefPrerequisites' },
        @{ Name = 'ScubaGear';           Required = $false; MinVersion = '2.0.0'; InstallCmd = 'Install-TenantBriefPrerequisites' },
        @{ Name = 'ORCA';                Required = $false; MinVersion = ''; InstallCmd = 'Install-TenantBriefPrerequisites' },
        @{ Name = 'Maester';             Required = $false; MinVersion = '3.0.0'; InstallCmd = 'Install-TenantBriefPrerequisites' },
        @{ Name = 'powershell-yaml';     Required = $false; MinVersion = ''; InstallCmd = 'Install-TenantBriefPrerequisites' },
        @{ Name = 'MicrosoftTeams';      Required = $false; MinVersion = ''; InstallCmd = 'Install-TenantBriefPrerequisites' },
        @{ Name = 'Microsoft.Online.SharePoint.PowerShell'; Required = $false; MinVersion = ''; InstallCmd = 'Install-TenantBriefPrerequisites' }
    )

    $allModNames = @($moduleSpecs | ForEach-Object { $_.Name })
    $installedByName = @{}
    foreach ($m in @(Get-Module -ListAvailable -Name $allModNames -ErrorAction SilentlyContinue)) {
        $key = $m.Name.ToLowerInvariant()
        if (-not $installedByName.ContainsKey($key) -or $m.Version -gt $installedByName[$key].Version) {
            $installedByName[$key] = $m
        }
    }

    # Fallback: PS 7 PSModulePath does not include user Documents\WindowsPowerShell\Modules where SPO is saved
    $spoKey = 'microsoft.online.sharepoint.powershell'
    if (-not $installedByName.ContainsKey($spoKey)) {
        $docsDir = [Environment]::GetFolderPath('MyDocuments')
        $winPsSpoDir = if ($docsDir) { Join-Path $docsDir 'WindowsPowerShell\Modules\Microsoft.Online.SharePoint.PowerShell' } else { Join-Path $HOME 'Documents\WindowsPowerShell\Modules\Microsoft.Online.SharePoint.PowerShell' }
        if (Test-Path -LiteralPath $winPsSpoDir) {
            $spoVerDir = Get-ChildItem -LiteralPath $winPsSpoDir -Directory -ErrorAction SilentlyContinue |
                Where-Object { $_.Name -match '^\d+\.\d+' } |
                Sort-Object { [version]$_.Name } -Descending |
                Select-Object -First 1
            if ($spoVerDir) {
                $installedByName[$spoKey] = [PSCustomObject]@{ Name = 'Microsoft.Online.SharePoint.PowerShell'; Version = [version]$spoVerDir.Name }
            }
        }
    }

    foreach ($spec in $moduleSpecs) {
        $key = $spec.Name.ToLowerInvariant()
        $found = if ($installedByName.ContainsKey($key)) { $installedByName[$key] } else { $null }
        $isOutdated = ($found -and $spec.MinVersion -and ($found.Version -lt [version]$spec.MinVersion))
        $status = if ($found -and -not $isOutdated) { 'Ready' } elseif ($isOutdated) { 'Warning' } elseif ($spec.Required) { 'Missing' } else { 'Warning' }
        $details = if ($found -and -not $isOutdated) {
            'Installed'
        } elseif ($isOutdated) {
            "Outdated v$($found.Version) (recommended >= v$($spec.MinVersion); older versions pin legacy Microsoft.Graph.Authentication)"
        } elseif ($spec.Required) {
            'Required module not found'
        } else {
            'Optional engine/module not installed'
        }
        $results.Add([PSCustomObject]@{
            Category         = 'Module'
            Name             = $spec.Name
            Status           = $status
            InstalledVersion = if ($found) { [string]$found.Version } else { '' }
            Details          = $details
            Remedy           = if ($found -and -not $isOutdated) { '' } else { $spec.InstallCmd }
        })
    }

    $pinInfo = Get-TenantBriefPinnedGraphVersion
    if (-not [string]::IsNullOrWhiteSpace($pinInfo.RequiredGraphVersion)) {
        $graphStatus = 'Ready'
        $graphDetails = "Aligned with ZeroTrustAssessment v$($pinInfo.ZtaVersion) (pins v$($pinInfo.RequiredGraphVersion))"
        $graphRemedy = ''
        if ($pinInfo.HasLoadedConflict) {
            $graphStatus = 'Warning'
            $graphDetails = "Assembly conflict in current session: loaded v$($pinInfo.LoadedGraphVersion), but ZeroTrustAssessment v$($pinInfo.ZtaVersion) requires v$($pinInfo.RequiredGraphVersion)"
            $graphRemedy = 'Install-TenantBriefPrerequisites -CleanGraphConflicts (then open a fresh PowerShell 7 window)'
        } elseif ($pinInfo.InstalledGraphVersions -notcontains $pinInfo.RequiredGraphVersion) {
            $graphStatus = 'Warning'
            $graphDetails = "Pinned v$($pinInfo.RequiredGraphVersion) not installed (found: $($pinInfo.InstalledGraphVersions -join ', '))"
            $graphRemedy = 'Install-TenantBriefPrerequisites'
        } elseif ($pinInfo.HasMultipleGraphCopies) {
            $graphStatus = 'Warning'
            $graphDetails = "Multiple versions installed ($($pinInfo.InstalledGraphVersions -join ', ')); ZeroTrustAssessment pins v$($pinInfo.RequiredGraphVersion)"
            $graphRemedy = 'Install-TenantBriefPrerequisites -CleanGraphConflicts'
        }
        $results.Add([PSCustomObject]@{
            Category         = 'Module'
            Name             = 'Microsoft.Graph.Authentication'
            Status           = $graphStatus
            InstalledVersion = if ($pinInfo.LoadedGraphVersion) { $pinInfo.LoadedGraphVersion } elseif ($pinInfo.InstalledGraphVersions.Count -gt 0) { $pinInfo.InstalledGraphVersions[0] } else { '' }
            Details          = $graphDetails
            Remedy           = $graphRemedy
        })
    }

    $opaExe = if ($env:USERPROFILE) { Join-Path $env:USERPROFILE '.scubagear\Tools\opa_windows_amd64.exe' } else { '' }
    $opaReady = ($opaExe -and (Test-Path -LiteralPath $opaExe))
    $results.Add([PSCustomObject]@{
        Category         = 'Binary'
        Name             = 'ScubaGear OPA'
        Status           = if ($opaReady) { 'Ready' } else { 'Warning' }
        InstalledVersion = ''
        Details          = if ($opaReady) { 'OPA executable present' } else { 'OPA executable not found under ~/.scubagear/Tools' }
        Remedy           = if ($opaReady) { '' } else { 'Install-OPAforSCuBA' }
    })

    $mgCtx = $null
    if (Get-Command Get-MgContext -ErrorAction SilentlyContinue) {
        try { $mgCtx = Get-MgContext -ErrorAction SilentlyContinue } catch { $mgCtx = $null }
    }
    $mgScopes = if ($mgCtx -and $mgCtx.PSObject.Properties['Scopes'] -and $mgCtx.Scopes) { @($mgCtx.Scopes) } else { @() }
    $results.Add([PSCustomObject]@{
        Category         = 'Session'
        Name             = 'Microsoft Graph'
        Status           = if ($mgCtx) { 'Ready' } else { 'NotConnected' }
        InstalledVersion = ''
        Details          = if ($mgCtx) { "Connected ($($mgScopes.Count) scopes)" } else { 'No active Microsoft Graph session' }
        Remedy           = if ($mgCtx) { '' } else { 'Connect-TenantBrief' }
    })

    $exoReady = $false
    if (Get-Command Get-ConnectionInformation -ErrorAction SilentlyContinue) {
        try { $exoReady = (@(Get-ConnectionInformation -ErrorAction SilentlyContinue | Where-Object { $_.State -eq 'Connected' }).Count -gt 0) } catch { $exoReady = $false }
    }
    $results.Add([PSCustomObject]@{
        Category         = 'Session'
        Name             = 'Exchange Online'
        Status           = if ($exoReady) { 'Ready' } else { 'NotConnected' }
        InstalledVersion = ''
        Details          = if ($exoReady) { 'Connected' } else { 'Not connected (required for ORCA and ScubaGear EXO/SecuritySuite)' }
        Remedy           = if ($exoReady) { '' } else { 'Connect-TenantBrief -Service ExchangeOnline' }
    })

    $spoReady = $false
    if (Get-Command Get-SPOTenant -ErrorAction SilentlyContinue) {
        try { $null = Get-SPOTenant -ErrorAction Stop; $spoReady = $true } catch { $spoReady = $false }
    }
    $results.Add([PSCustomObject]@{
        Category         = 'Session'
        Name             = 'SharePoint Online'
        Status           = if ($spoReady) { 'Ready' } else { 'NotConnected' }
        InstalledVersion = ''
        Details          = if ($spoReady) { 'Connected' } else { 'Not connected (SPO sharing checks will be skipped)' }
        Remedy           = if ($spoReady) { '' } else { 'Connect-TenantBrief -Service SharePointOnline' }
    })

    $teamsReady = $false
    if (Get-Command Get-CsTenant -ErrorAction SilentlyContinue) {
        try { $null = Get-CsTenant -ErrorAction Stop; $teamsReady = $true } catch { $teamsReady = $false }
    }
    $results.Add([PSCustomObject]@{
        Category         = 'Session'
        Name             = 'Microsoft Teams'
        Status           = if ($teamsReady) { 'Ready' } else { 'NotConnected' }
        InstalledVersion = ''
        Details          = if ($teamsReady) { 'Connected' } else { 'Not connected (Teams checks will be skipped)' }
        Remedy           = if ($teamsReady) { '' } else { 'Connect-MicrosoftTeams' }
    })

    return $results.ToArray()
}
