function Get-TenantBriefCrosswalkMap {
    [CmdletBinding()]
    param()

    if ($null -ne $script:CrosswalkMapCache) { return $script:CrosswalkMapCache }
    $map = @{}
    if (Test-Path -LiteralPath $script:CrosswalkPath) {
        $cw = Get-Content -LiteralPath $script:CrosswalkPath -Raw -Encoding UTF8 | ConvertFrom-Json
        foreach ($control in @($cw.controls)) {
            $related = @(if ($control.PSObject.Properties['relatedIds']) { $control.relatedIds })
            foreach ($id in @(@($control.ids) + $related)) {
                $key = ([string]$id).Trim().ToUpperInvariant()
                if (-not $key) { continue }
                if ($map.ContainsKey($key)) { throw "Duplicate control alias in TenantBrief crosswalk: $key" }
                $map[$key] = [PSCustomObject]@{
                    CanonicalId = if ($id -in $control.ids) { [string]$control.canonicalId } else { '' }
                    FamilyId = if ($related.Count) { [string]$control.canonicalId } else { '' }
                }
            }
        }
        if ($cw.PSObject.Properties['controlFamilies']) {
            foreach ($family in $cw.controlFamilies) {
                foreach ($id in $family.ids) {
                    $key = ([string]$id).Trim().ToUpperInvariant()
                    if (-not $key) { continue }
                    if ($map.ContainsKey($key)) {
                        $map[$key].FamilyId = [string]$family.familyId
                    } else {
                        $map[$key] = [PSCustomObject]@{ CanonicalId = ''; FamilyId = [string]$family.familyId }
                    }
                }
            }
        }
    }
    $script:CrosswalkMapCache = $map
    return $map
}
