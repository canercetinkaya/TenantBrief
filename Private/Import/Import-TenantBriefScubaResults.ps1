function Import-TenantBriefScubaResults {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string]$Path)

    if (-not (Test-Path $Path)) { return @() }
    $scubaJson = if (Test-Path $Path -PathType Leaf) {
        Get-Item $Path
    } else {
        $f = Get-ChildItem -Path $Path -Filter 'ScubaResults*.json' -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1
        if (-not $f) { $f = Get-ChildItem -Path $Path -Filter '*Report.json' -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1 }
        $f
    }
    if (-not $scubaJson) { return @() }

    $scubaData = Get-Content -Path $scubaJson.FullName -Raw -Encoding UTF8 | ConvertFrom-Json
    $scCount = 0
    $scubaControlList = [System.Collections.Generic.List[object]]::new()
    if ($scubaData -and $scubaData.PSObject.Properties['Results'] -and $null -ne $scubaData.Results) {
        if ($scubaData.Results -is [System.Array]) {
            foreach ($grp in @($scubaData.Results)) {
                if ($null -eq $grp) { continue }
                if ($grp.PSObject.Properties['Controls']) {
                    foreach ($c in @($grp.Controls)) {
                        if ($null -ne $c) { $scubaControlList.Add($c) }
                    }
                } else {
                    $scubaControlList.Add($grp)
                }
            }
        } else {
            foreach ($prop in $scubaData.Results.PSObject.Properties) {
                if ($null -eq $prop.Value) { continue }
                foreach ($entry in @($prop.Value)) {
                    if ($null -eq $entry) { continue }
                    if ($entry.PSObject.Properties['Controls']) {
                        foreach ($c in @($entry.Controls)) {
                            if ($null -ne $c) { $scubaControlList.Add([PSCustomObject]@{ Cat = [string]$prop.Name; Item = $c }) }
                        }
                    } else {
                        $scubaControlList.Add([PSCustomObject]@{ Cat = [string]$prop.Name; Item = $entry })
                    }
                }
            }
        }
    }

    $out = [System.Collections.Generic.List[object]]::new()
    foreach ($wrap in $scubaControlList) {
        if ($null -eq $wrap) { continue }
        $cat  = if ($wrap.PSObject.Properties['Cat']) { [string]$wrap.Cat } else { 'AAD' }
        $item = if ($wrap.PSObject.Properties['Item']) { $wrap.Item } else { $wrap }
        if ($null -eq $item) { continue }
        $ctrl = if ($item.PSObject.Properties['Control ID']) { [string]$item.'Control ID' } elseif ($item.PSObject.Properties['Control']) { [string]$item.Control } else { "$($scCount + 1)" }
        $reqRaw = if ($item.PSObject.Properties['Requirement']) { [string]$item.Requirement } else { "SCuBA Control $ctrl" }
        $reqClean = ($reqRaw -replace "<div class=['""]policy-indicators['""]>[\s\S]*$", '') -replace '<[^>]+>', ' '
        $req  = ([System.Net.WebUtility]::HtmlDecode($reqClean) -replace '\s+', ' ').Trim()
        $res  = if ($item.PSObject.Properties['Result']) { [string]$item.Result } else { '' }
        $crit = if ($item.PSObject.Properties['Criticality']) { [string]$item.Criticality } else { 'Should' }
        $detRaw = if ($item.PSObject.Properties['Details']) { [string]$item.Details } else { '' }
        $det  = ([System.Net.WebUtility]::HtmlDecode(($detRaw -replace '<[^>]+>', ' ')) -replace '\s+', ' ').Trim()
        if (-not $req) { continue }
        $scCount++
        $mappedStatus = switch -Regex ($res) {
            '^(Pass|Met)$'     { 'Passed' }
            '^(Fail|Not Met)$' { 'Failed' }
            default            { 'Investigate' }
        }
        $fullScubaId = if ($ctrl -like 'SCUBA-*') { $ctrl } else { "SCUBA-$ctrl" }
        $catInv = ([string]$cat).ToLowerInvariant()
        $scubaCost = if ($fullScubaId -match '^SCUBA-MS\.(AAD|DEFENDER)\.' -or $catInv -match 'aad|securitysuite|defender') {
            if ($req -match 'Conditional Access|phishing-resistant|MFA|PIM|Privileged|DLP|Safe Links|Safe Attachments') { 'Medium' } else { 'Low' }
        } else {
            'Low'
        }
        # Exact CISA ScubaGear v2.0.0 SecuritySuite controls. These labels
        # describe the Microsoft implementation, not tenant entitlements.
        # https://github.com/cisagov/ScubaGear/blob/v2.0.0/PowerShell/ScubaGear/baselines/securitysuite.md
        # https://learn.microsoft.com/en-us/defender-office-365/anti-malware-policies-configure
        # https://learn.microsoft.com/en-us/purview/dlp-microsoft-teams#dlp-licensing-for-microsoft-teams
        # https://learn.microsoft.com/en-us/office365/servicedescriptions/microsoft-365-service-descriptions/microsoft-365-tenantlevel-services-licensing-guidance/microsoft-purview-service-description#microsoft-purview-data-loss-prevention-endpoint-data-loss-prevention-dlp
        # https://learn.microsoft.com/en-us/office365/servicedescriptions/office-365-advanced-threat-protection-service-description#feature-availability
        $scubaLic = switch -Regex ($fullScubaId) {
            '^SCUBA-MS\.SECURITYSUITE\.1\.1v1$' { 'Exchange Online Protection (common attachments filter)'; break }
            '^SCUBA-MS\.SECURITYSUITE\.3\.2v1$' { 'Microsoft 365 E5 or qualifying Purview licensing (Teams message DLP and Endpoint DLP)'; break }
            '^SCUBA-MS\.SECURITYSUITE\.7\.1v1$' { 'Defender for Office 365 Plan 1 (Microsoft Safe Links implementation)'; break }
            '^SCUBA-MS\.AAD\.(2\.|7\.)'    { 'Entra ID P2'; break }
            '^SCUBA-MS\.AAD\.(1\.|3\.)'    { 'Entra ID P1'; break }
            '^SCUBA-MS\.AAD\.'             { 'Entra ID Free'; break }
            '^SCUBA-MS\.DEFENDER\.'        { 'Defender for Office 365 Plan 1 / Purview'; break }
            '^SCUBA-MS\.EXO\.'             { 'Exchange Online (M365)'; break }
            '^SCUBA-MS\.SHAREPOINT\.'      { 'SharePoint Online (M365)'; break }
            '^SCUBA-MS\.TEAMS\.'           { 'Microsoft Teams (M365)'; break }
            '^SCUBA-MS\.POWERPLATFORM\.'   { 'Power Platform (M365)'; break }
            '^SCUBA-MS\.POWERBI\.'         { 'Power BI / Microsoft Fabric'; break }
            default                        { 'Unverified' }
        }
        $out.Add([PSCustomObject]@{
            TestId                 = $fullScubaId
            TestTitle              = $req
            TestStatus             = $mappedStatus
            TestRisk               = if ($crit -match 'Shall') { 'High' } else { 'Medium' }
            TestPillar             = 'CISA SCuBA'
            TestSource             = 'CISA SCuBA'
            TestCategory           = $cat
            TestSfiPillar          = 'CISA SCuBA'
            TestImplementationCost = $scubaCost
            TestMinimumLicense     = $scubaLic
            SkippedReason          = ''
            TestResult             = $det
            TestImpact             = if ($crit -match 'Shall') { 'High' } else { 'Medium' }
            TestDescription        = $req
        })
    }
    return @($out.ToArray())
}
