function Compare-TenantBriefReports {
    <#
    .SYNOPSIS
    Compares two TenantBrief JSON reports and lists improved and regressed controls.

    .DESCRIPTION
    Matches findings by canonical control and scope when available, otherwise by source and report control ID. A control that moves to Passed is reported as improved;
    a control that leaves Passed is reported as regressed. Use it for drift tracking between
    two assessment runs.

    .EXAMPLE
    Compare-TenantBriefReports -BaselineJsonPath .\old\TenantBriefReport-TR.json `
    -CurrentJsonPath .\new\TenantBriefReport-TR.json
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory = $true)]
        [string]$BaselineJsonPath,

        [Parameter(Mandatory = $true)]
        [string]$CurrentJsonPath
    )

    if (-not (Test-Path $BaselineJsonPath)) { throw "Baseline JSON not found: $BaselineJsonPath" }
    if (-not (Test-Path $CurrentJsonPath)) { throw "Current JSON not found: $CurrentJsonPath" }

    $base = Get-Content -Path $BaselineJsonPath -Raw -Encoding UTF8 | ConvertFrom-Json
    $curr = Get-Content -Path $CurrentJsonPath -Raw -Encoding UTF8 | ConvertFrom-Json

    function Get-FindingComparisonKey($finding) {
        $canonicalId = [string](Get-TenantBriefPropertyValue -Object $finding -Name 'CanonicalId')
        $id = [string](Get-TenantBriefPropertyValue -Object $finding -Name 'Id')
        if (-not $canonicalId -and -not $id) { return '' }
        $source = [string](Get-TenantBriefPropertyValue -Object $finding -Name 'Source')
        $observations = @(Get-TenantBriefPropertyValue -Object $finding -Name 'SourceObservations')
        $scope = if ($observations.Count -gt 0 -and $observations[0]) {
            [string](Get-TenantBriefPropertyValue -Object $observations[0] -Name 'Scope')
        } else { '' }
        $scopeKey = [Convert]::ToHexString([Text.Encoding]::UTF8.GetBytes($scope))
        if ($canonicalId) { return "CW:$canonicalId|$scopeKey" }
        return "RAW:$source|${id}|$scopeKey"
    }
    function Get-FindingIndex($findings) {
        $index = @{}
        foreach ($finding in @($findings)) {
            if (-not $finding) { continue }
            $key = Get-FindingComparisonKey $finding
            if (-not $key) { continue }
            if ($index.ContainsKey($key)) {
                # Do not silently match one of several indistinguishable rows.
                $index[$key] = $null
            } else {
                $index[$key] = $finding
            }
        }
        return $index
    }
    $baseMap = Get-FindingIndex $base.Findings
    $currentMap = Get-FindingIndex $curr.Findings

    $improved = @()
    $regressed = @()
    $unchanged = 0

    $baseById = @{}
    $currentById = @{}
    foreach ($finding in @($base.Findings)) {
        if ($finding.Id) { $baseById[[string]$finding.Id] = @($baseById[[string]$finding.Id] | Where-Object { $_ }) + $finding }
    }
    foreach ($finding in @($curr.Findings)) {
        if ($finding.Id) { $currentById[[string]$finding.Id] = @($currentById[[string]$finding.Id] | Where-Object { $_ }) + $finding }
    }
    $notComparable = 0
    foreach ($t in @($curr.Findings)) {
        $id = [string]$t.Id
        $key = Get-FindingComparisonKey $t
        $prev = if ($key -and $currentMap[$key]) { $baseMap[$key] } else { $null }
        if (-not $prev -and $id -and $baseById.ContainsKey($id) -and $currentById.ContainsKey($id) -and
            @($baseById[$id]).Count -eq 1 -and @($currentById[$id]).Count -eq 1) {
            $legacy = $baseById[$id][0]
            if ($legacy -and -not $legacy.PSObject.Properties['CanonicalId'] -and $key.EndsWith('|')) {
                $prev = $legacy
            }
        }
        if (-not $prev) { $notComparable++; continue }
        if ($t.Status -eq $prev.Status) { $unchanged++; continue }
        if ($t.Status -notin @('Passed', 'Failed') -or $prev.Status -notin @('Passed', 'Failed')) {
            $notComparable++
            continue
        }
        if ($prev.Status -ne 'Passed' -and $t.Status -eq 'Passed') {
            $improved += [PSCustomObject]@{ Id = $id; Title = $t.Title; From = $prev.Status; To = $t.Status; Risk = $t.Risk }
        } elseif ($prev.Status -eq 'Passed' -and $t.Status -ne 'Passed') {
            $regressed += [PSCustomObject]@{ Id = $id; Title = $t.Title; From = $prev.Status; To = $t.Status; Risk = $t.Risk }
        } else {
            $unchanged++
        }
    }

    return [PSCustomObject]@{
        BaselineTotal  = $base.Summary.Total
        CurrentTotal   = $curr.Summary.Total
        ImprovedCount  = $improved.Count
        RegressedCount = $regressed.Count
        UnchangedCount = $unchanged
        NotComparableCount = $notComparable
        Improved       = $improved
        Regressed      = $regressed
    }
}
