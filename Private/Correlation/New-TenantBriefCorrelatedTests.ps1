function New-TenantBriefCorrelatedTests {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [AllowEmptyCollection()]
        [object[]]$Tests
    )

    # Skipped and Planned are not measured evidence and must never mask a measured result.
    $statusRank = @{ 'Planned' = 0; 'Skipped' = 1; 'Passed' = 2; 'Investigate' = 3; 'Error' = 4; 'Failed' = 5 }
    $riskRank = @{ 'Low' = 0; 'Medium' = 1; 'High' = 2; 'Critical' = 3 }
    $metadata = @('TestTitle', 'TestCategory', 'TestSfiPillar', 'TestImplementationCost', 'TestMinimumLicense', 'SkippedReason', 'TestResult', 'TestImpact', 'TestDescription')
    $crosswalkMap = Get-TenantBriefCrosswalkMap
    $buckets = [ordered]@{}
    $seq = 0
    foreach ($t in $Tests) {
        if ($null -eq $t) { continue }
        $seq++
        $id = ([string](Get-TenantBriefPropertyValue -Object $t -Name 'TestId')).Trim()
        $idKey = $id.ToUpperInvariant()
        $sources = @(Resolve-TenantBriefSourceTag -Test $t)
        $status = [string](Get-TenantBriefPropertyValue -Object $t -Name 'TestStatus')
        if (-not $statusRank.ContainsKey($status)) { $status = 'Investigate' }
        $scope = [string](Get-TenantBriefPropertyValue -Object $t -Name 'AssessmentScope')
        $version = [string](Get-TenantBriefPropertyValue -Object $t -Name 'EngineVersion')
        $expectedSource = switch -Regex ($idKey) {
            '^SCUBA-' { 'CISA SCuBA'; break }
            '^ORCA-' { 'MDO / ORCA'; break }
            '^MT\.' { 'Maester'; break }
            '^CIS\.M365\.' { 'CIS M365'; break }
            '^EIDSCA\.' { 'EIDSCA'; break }
            '^\d+$' { 'ZeroTrust'; break }
        }
        $declaredSource = [string](Get-TenantBriefPropertyValue -Object $t -Name 'TestSource')
        # Some reports import an upstream pack under the host engine without an explicit TestSource.
        if ($idKey -and $expectedSource -and $declaredSource -and $declaredSource -ne $expectedSource) {
            $entry = $null
        } elseif ($idKey -and $crosswalkMap.ContainsKey($idKey)) {
            $entry = $crosswalkMap[$idKey]
        } else { $entry = $null }
        $canonical = if ($entry) { [string]$entry.CanonicalId } else { '' }
        $family = if ($entry) { [string]$entry.FamilyId } else { '' }
        $key = if ($canonical) {
            "CW:$canonical"
        } elseif ($idKey) {
            "RAW:$(($sources -join '+').ToUpperInvariant())|$idKey"
        } else {
            "SEQ:$seq"
        }
        # An explicitly reported scope is never merged with a different or unstated scope.
        if ($scope) { $key += "|SCOPE:$([Convert]::ToHexString([Text.Encoding]::UTF8.GetBytes($scope)))" }
        if (-not $buckets.Contains($key)) { $buckets[$key] = [System.Collections.Generic.List[object]]::new() }

        $observed = [ordered]@{
            Id = $id
            Source = [string]($sources | Select-Object -First 1)
            Status = $status
            Risk = [string](Get-TenantBriefPropertyValue -Object $t -Name 'TestRisk')
            EngineVersion = $version
            Scope = $scope
        }
        foreach ($field in $metadata) {
            $name = $field -replace '^Test', ''
            $observed[$name] = [string](Get-TenantBriefPropertyValue -Object $t -Name $field)
        }
        $buckets[$key].Add([PSCustomObject]@{
            CanonicalId = $canonical
            FamilyId = $family
            Sources = $sources
            Pillars = @(ConvertTo-TenantBriefPillarList -PillarValue (Get-TenantBriefPropertyValue -Object $t -Name 'TestPillar'))
            Observation = [PSCustomObject]$observed
        })
    }

    foreach ($bucket in $buckets.Values) {
        $entries = @($bucket | Sort-Object -Property `
            @{ Expression = { $statusRank[$_.Observation.Status] }; Descending = $true }, `
            @{ Expression = { $riskRank[$_.Observation.Risk] ?? 0 }; Descending = $true }, `
            @{ Expression = { -not [string]::IsNullOrWhiteSpace($_.Observation.Result) }; Descending = $true }, `
            @{ Expression = { $_.Observation.Source } }, `
            @{ Expression = { $_.Observation.Id } }, `
            @{ Expression = { $_.Observation | ConvertTo-Json -Compress } })
        $winner = $entries[0]
        $top = $winner.Observation
        $sourceStatuses = [ordered]@{}
        foreach ($row in $entries) {
            foreach ($source in $row.Sources) {
                if ($source -and -not $sourceStatuses.Contains($source)) {
                    $sourceStatuses[$source] = $row.Observation.Status
                }
            }
        }
        $observations = @($entries | ForEach-Object Observation)
        $measured = @($observations | Where-Object { $_.Status -notin @('Skipped', 'Planned') })
        $riskPool = if ($measured.Count -gt 0) { $measured } else { $observations }
        $maxRisk = $riskPool | Sort-Object -Property @{ Expression = { $riskRank[$_.Risk] ?? 0 }; Descending = $true }, Risk | Select-Object -First 1
        $statuses = @($measured | ForEach-Object Status | Sort-Object -Unique)
        $result = [ordered]@{
            CanonicalId        = $winner.CanonicalId
            ControlFamilyId    = $winner.FamilyId
            TestId             = $top.Id
            CorrelatedIds      = @($observations.Id | Where-Object { $_ } | Select-Object -Unique)
            TestStatus         = $top.Status
            TestRisk           = $maxRisk.Risk
            TestPillar         = @($entries | ForEach-Object Pillars | Where-Object { $_ } | Select-Object -Unique)
            TestSources        = @($sourceStatuses.Keys)
            SourceStatuses     = $sourceStatuses
            SourceObservations = $observations
            StatusConflict     = ($statuses.Count -gt 1)
        }
        # Never borrow result, description or skip rationale from a different observation.
        foreach ($field in $metadata) {
            $name = $field -replace '^Test', ''
            $result[$field] = $top.$name
        }
        [PSCustomObject]$result
    }
}
