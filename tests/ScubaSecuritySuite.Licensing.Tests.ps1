BeforeAll {
    Import-Module (Join-Path (Split-Path $PSScriptRoot -Parent) 'TenantBrief.psd1') -Force
}

Describe 'CISA ScubaGear SecuritySuite licensing' {
    It 'keeps attachment filtering, DLP, URL protection, and unknown controls distinct' {
        # ScubaGear v2.0.0 SecuritySuite baseline; entitlements describe Microsoft implementations.
        $rows = @(
            @{ 'Control ID' = 'MS.SECURITYSUITE.1.1v1'; Requirement = 'Block click-to-run attachments.'; Result = 'Fail'; Criticality = 'Shall' }
            @{ 'Control ID' = 'MS.SECURITYSUITE.3.2v1'; Requirement = 'DLP for Exchange, OneDrive, SharePoint, Teams chat and devices.'; Result = 'Pass'; Criticality = 'Should' }
            @{ 'Control ID' = 'MS.SECURITYSUITE.7.1v1'; Requirement = 'Compare URLs in email, Teams and Office with a block-list.'; Result = 'Fail'; Criticality = 'Should' }
            @{ 'Control ID' = 'MS.SECURITYSUITE.3.2v2'; Requirement = 'Synthetic future DLP control.'; Result = 'Pass'; Criticality = 'Should' }
        )
        $file = Join-Path $TestDrive 'scuba-securitysuite.json'
        @{ Results = @{ SECURITYSUITE = @(@{ Controls = $rows }) } } |
            ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $file -Encoding UTF8
        $items = InModuleScope TenantBrief -Parameters @{ Fixture = $file } {
            param($Fixture)
            @(Import-TenantBriefScubaResults -Path $Fixture)
        }
        $items.Count | Should -Be 4
        $byId = @{}
        foreach ($item in $items) { $byId[$item.TestId] = $item }
        $byId['SCUBA-MS.SECURITYSUITE.1.1v1'].TestMinimumLicense | Should -Match 'common attachments filter'
        $byId['SCUBA-MS.SECURITYSUITE.1.1v1'].TestTitle | Should -Not -Match 'Safe Links'
        $byId['SCUBA-MS.SECURITYSUITE.3.2v1'].TestMinimumLicense | Should -Match 'Teams message DLP and Endpoint DLP'
        $byId['SCUBA-MS.SECURITYSUITE.3.2v1'].TestMinimumLicense | Should -Not -Match '\bE3\b'
        $byId['SCUBA-MS.SECURITYSUITE.3.2v1'].TestStatus | Should -Be 'Passed'
        $byId['SCUBA-MS.SECURITYSUITE.7.1v1'].TestMinimumLicense | Should -Match 'Defender for Office 365 Plan 1'
        $byId['SCUBA-MS.SECURITYSUITE.3.2v2'].TestMinimumLicense | Should -Be 'Unverified'
    }
}
