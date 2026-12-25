function Get-TenantBriefPinnedGraphVersion {
    <#
    .SYNOPSIS
    Inspects the installed ZeroTrustAssessment manifest and current AppDomain for Microsoft.Graph.Authentication version alignment.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param()

    $ztAvail = Get-Module -ListAvailable -Name 'ZeroTrustAssessment' -ErrorAction SilentlyContinue |
        Sort-Object Version -Descending | Select-Object -First 1

    $reqGraph = ''
    $reqGraphBetaTeams = ''
    $reqExo = ''
    $reqSpo = ''
    $ztaVersion = if ($ztAvail) { [string]$ztAvail.Version } else { '' }
    $hasOutdatedZta = $false

    if ($ztAvail) {
        if ($ztAvail.Version -lt [version]'3.0.0') {
            $hasOutdatedZta = $true
        }
        try {
            $ztManifest = Import-PowerShellDataFile -Path $ztAvail.Path -ErrorAction Stop
            if ($ztManifest.PrivateData -and $ztManifest.PrivateData.XPlatPowerShellRequiredModules) {
                $xplat = @($ztManifest.PrivateData.XPlatPowerShellRequiredModules)
                $gSpec = $xplat | Where-Object { $_ -and $_.ModuleName -eq 'Microsoft.Graph.Authentication' } | Select-Object -First 1
                if ($gSpec -and $gSpec.RequiredVersion) { $reqGraph = [string]$gSpec.RequiredVersion }
                $gbtSpec = $xplat | Where-Object { $_ -and $_.ModuleName -eq 'Microsoft.Graph.Beta.Teams' } | Select-Object -First 1
                if ($gbtSpec -and $gbtSpec.RequiredVersion) { $reqGraphBetaTeams = [string]$gbtSpec.RequiredVersion }
                $eSpec = $xplat | Where-Object { $_ -and $_.ModuleName -eq 'ExchangeOnlineManagement' } | Select-Object -First 1
                if ($eSpec -and $eSpec.RequiredVersion) { $reqExo = [string]$eSpec.RequiredVersion }
            }
            if (-not $reqGraph -and $ztManifest.RequiredModules) {
                foreach ($rm in @($ztManifest.RequiredModules)) {
                    if ($rm -is [hashtable] -and $rm.ModuleName -eq 'Microsoft.Graph.Authentication') {
                        if ($rm.RequiredVersion) { $reqGraph = [string]$rm.RequiredVersion }
                        elseif ($rm.ModuleVersion) { $reqGraph = [string]$rm.ModuleVersion }
                    }
                }
            }
            if ($ztManifest.PrivateData -and $ztManifest.PrivateData.WindowsPowerShellRequiredModules) {
                $spoSpec = @($ztManifest.PrivateData.WindowsPowerShellRequiredModules) |
                    Where-Object { $_ -and $_.ModuleName -eq 'Microsoft.Online.SharePoint.PowerShell' } |
                    Select-Object -First 1
                if ($spoSpec -and $spoSpec.RequiredVersion) { $reqSpo = [string]$spoSpec.RequiredVersion }
            }
        } catch {
            # Manifest read failure is non-fatal; fall back to empty pinned version
            $null = $_
        }
    }

    $installedGraph = @(
        Get-Module -ListAvailable -Name 'Microsoft.Graph.Authentication' -ErrorAction SilentlyContinue |
            Sort-Object Version -Descending |
            ForEach-Object { [string]$_.Version } |
            Select-Object -Unique
    )

    $loadedGraph = ''
    try {
        $loadedAsm = [System.AppDomain]::CurrentDomain.GetAssemblies() |
            Where-Object { $_.GetName().Name -eq 'Microsoft.Graph.Authentication' } |
            Select-Object -First 1
        if ($loadedAsm) {
            $v = $loadedAsm.GetName().Version
            $loadedGraph = "$($v.Major).$($v.Minor).$($v.Build)"
        }
    } catch {
        $loadedGraph = ''
    }

    $hasLoadedConflict = $false
    if (-not [string]::IsNullOrWhiteSpace($loadedGraph) -and -not [string]::IsNullOrWhiteSpace($reqGraph)) {
        try {
            $loadedVer = [version]$loadedGraph
            $reqVer = [version]$reqGraph
            if ($loadedVer.Major -ne $reqVer.Major -or $loadedVer.Minor -ne $reqVer.Minor -or $loadedVer.Build -ne $reqVer.Build) {
                $hasLoadedConflict = $true
            }
        } catch {
            if ($loadedGraph -ne $reqGraph) { $hasLoadedConflict = $true }
        }
    }

    return [PSCustomObject]@{
        ZtaVersion                      = $ztaVersion
        HasOutdatedZta                  = $hasOutdatedZta
        RequiredGraphVersion            = $reqGraph
        RequiredGraphBetaTeamsVersion   = $reqGraphBetaTeams
        RequiredExoVersion              = $reqExo
        RequiredSpoVersion              = $reqSpo
        InstalledGraphVersions          = $installedGraph
        LoadedGraphVersion              = $loadedGraph
        HasLoadedConflict               = $hasLoadedConflict
        HasMultipleGraphCopies          = ($installedGraph.Count -gt 1)
    }
}

function Import-TenantBriefPinnedGraphModule {
    <#
    .SYNOPSIS
    Pre-imports the exact Microsoft.Graph.Authentication and ExchangeOnlineManagement versions pinned by ZeroTrustAssessment before newer versions auto-load.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param()

    $info = Get-TenantBriefPinnedGraphVersion

    # Pre-import pinned ExchangeOnlineManagement if not yet loaded to prevent RestApiClient assembly collision
    if (-not [string]::IsNullOrWhiteSpace($info.RequiredExoVersion) -and -not (Get-Module -Name 'ExchangeOnlineManagement' -ErrorAction SilentlyContinue)) {
        $hasPinnedExo = @(Get-Module -ListAvailable -Name 'ExchangeOnlineManagement' -ErrorAction SilentlyContinue | Where-Object { $_.Version.ToString() -eq $info.RequiredExoVersion }).Count -gt 0
        if ($hasPinnedExo) {
            Set-StrictMode -Off
            try {
                Import-Module -Name 'ExchangeOnlineManagement' -RequiredVersion $info.RequiredExoVersion -Global -ErrorAction SilentlyContinue -WarningAction SilentlyContinue 2>$null 3>$null | Out-Null
            } finally {
                Set-StrictMode -Version Latest
            }
        }
    }
    if (-not [string]::IsNullOrWhiteSpace($info.LoadedGraphVersion)) {
        if ($info.HasLoadedConflict) {
            Write-Warning "[TenantBrief] Microsoft.Graph.Authentication v$($info.LoadedGraphVersion) is already loaded in this PowerShell session, but installed ZeroTrustAssessment v$($info.ZtaVersion) pins v$($info.RequiredGraphVersion). Run Install-TenantBriefPrerequisites and open a fresh PowerShell 7 window if Stage 1 fails."
        }
        return $info
    }

    if (-not [string]::IsNullOrWhiteSpace($info.RequiredGraphVersion) -and ($info.InstalledGraphVersions -contains $info.RequiredGraphVersion)) {
        Set-StrictMode -Off
        try {
            Import-Module -Name 'Microsoft.Graph.Authentication' -RequiredVersion $info.RequiredGraphVersion -Global -ErrorAction SilentlyContinue -WarningAction SilentlyContinue 2>$null 3>$null | Out-Null
        } finally {
            Set-StrictMode -Version Latest
        }
        return (Get-TenantBriefPinnedGraphVersion)
    }

    return $info
}
