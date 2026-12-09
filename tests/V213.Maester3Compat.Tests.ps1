BeforeAll {
    $script:RepoRoot = Split-Path -Path $PSScriptRoot -Parent
    Import-Module (Join-Path $script:RepoRoot 'TenantBrief.psd1') -Force
}

Describe 'Maester 3.0 Native Engine Compatibility' {
    It 'parses Maester 3.0 native JSON results including ReasonDetail and ReasonCode fallbacks' {
        $mockResult = [PSCustomObject]@{
            Tests = @(
                [PSCustomObject]@{
                    Id           = 'MT.1009'
                    Title        = 'Block legacy authentication'
                    Name         = 'MT.1009: Block legacy authentication'
                    Result       = 'Failed'
                    Block        = 'Conditional Access'
                    Severity     = 'High'
                    HelpUrl      = 'https://maester.dev/docs/tests/MT.1009'
                    Format       = 'Native'
                    Suite        = 'maester'
                    Product      = 'entra'
                    ResultDetail = [PSCustomObject]@{
                        TestDescription = 'Legacy auth should be blocked.'
                        TestResult      = 'Found 1 legacy policy missing.'
                    }
                },
                [PSCustomObject]@{
                    Id           = 'EIDSCA.AF01'
                    Title        = 'Authentication flows policy'
                    Name         = 'EIDSCA.AF01: Authentication flows policy'
                    Result       = 'Skipped'
                    Block        = 'EIDSCA'
                    Severity     = 'Medium'
                    Format       = 'Native'
                    ReasonCode   = 'MissingGraphPermission'
                    ReasonDetail = 'Missing permission scope Policy.Read.All'
                    ResultDetail = [PSCustomObject]@{
                        TestDescription = 'EIDSCA check.'
                    }
                },
                [PSCustomObject]@{
                    Id           = 'CIS.M365.5.1.1.1'
                    Title        = 'Security defaults or CA'
                    Result       = 'Skipped'
                    Block        = 'CIS'
                    Severity     = 'High'
                    Format       = 'Native'
                    ReasonCode   = 'NotLicensedEntraIDP2'
                    ResultDetail = [PSCustomObject]@{}
                }
            )
        }

        $items = InModuleScope TenantBrief -Parameters @{ MockResult = $mockResult } {
            param($MockResult)
            @(Import-TenantBriefMaesterResults -MaesterResult $MockResult)
        }

        $items.Count | Should -Be 3
        ($items | Where-Object { $_.TestId -eq 'MT.1009' }).TestStatus | Should -Be 'Failed'
        ($items | Where-Object { $_.TestId -eq 'MT.1009' }).TestMinimumLicense | Should -Not -BeNullOrEmpty
        ($items | Where-Object { $_.TestId -eq 'EIDSCA.AF01' }).SkippedReason | Should -Be 'Missing permission scope Policy.Read.All'
        ($items | Where-Object { $_.TestId -eq 'EIDSCA.AF01' }).TestMinimumLicense | Should -Not -BeNullOrEmpty
        ($items | Where-Object { $_.TestId -eq 'CIS.M365.5.1.1.1' }).SkippedReason | Should -Be 'NotLicensedEntraIDP2'
        ($items | Where-Object { $_.TestId -eq 'CIS.M365.5.1.1.1' }).TestMinimumLicense | Should -Not -BeNullOrEmpty
    }

    It 'populates ImplementationCost and MinimumLicense for ScubaGear and ORCA controls (Q06/Q07)' {
        $tmpDir = Join-Path ([System.IO.Path]::GetTempPath()) ("tb-q67-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
        New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null
        try {
            $scubaJson = Join-Path $tmpDir 'ScubaResults.json'
            @{
                Results = @{
                    AAD = @(
                        @{
                            GroupName = 'Legacy Auth'
                            Controls  = @(
                                @{ 'Control ID' = 'MS.AAD.1.1v1'; Requirement = 'Block legacy authentication via Conditional Access'; Result = 'Fail'; Criticality = 'Shall'; Details = 'Not blocked' }
                            )
                        }
                    )
                    EXO = @(
                        @{
                            GroupName = 'SPF'
                            Controls  = @(
                                @{ 'Control ID' = 'MS.EXO.2.1v1'; Requirement = 'SPF records shall be published'; Result = 'Pass'; Criticality = 'Shall'; Details = 'Valid' }
                            )
                        }
                    )
                }
            } | ConvertTo-Json -Depth 6 | Set-Content -Path $scubaJson -Encoding UTF8

            $orcaJson = Join-Path $tmpDir 'ORCA-Report.json'
            @{
                Results = @(
                    @{ Control = 'ORCA-108'; Name = 'Safe Links policy enabled'; Area = 'Safe Links'; Result = '0'; ChiValue = '20'; FailRecommendation = 'Enable Safe Links' }
                )
            } | ConvertTo-Json -Depth 4 | Set-Content -Path $orcaJson -Encoding UTF8

            $scItems = InModuleScope TenantBrief -Parameters @{ P = $scubaJson } { param($P) @(Import-TenantBriefScubaResults -Path $P) }
            $orItems = InModuleScope TenantBrief -Parameters @{ P = $orcaJson } { param($P) @(Import-TenantBriefOrcaResults -Path $P) }

            $scItems.Count | Should -Be 2
            ($scItems | Where-Object { $_.TestId -eq 'SCUBA-MS.AAD.1.1v1' }).TestImplementationCost | Should -Be 'Medium'
            ($scItems | Where-Object { $_.TestId -eq 'SCUBA-MS.AAD.1.1v1' }).TestMinimumLicense | Should -Be 'Entra ID P1'
            ($scItems | Where-Object { $_.TestId -eq 'SCUBA-MS.EXO.2.1v1' }).TestImplementationCost | Should -Be 'Low'
            ($scItems | Where-Object { $_.TestId -eq 'SCUBA-MS.EXO.2.1v1' }).TestMinimumLicense | Should -Be 'Exchange Online (M365)'

            $orItems.Count | Should -Be 1
            $orItems[0].TestImplementationCost | Should -Be 'Medium'
            $orItems[0].TestMinimumLicense | Should -Be 'Defender for Office 365 Plan 1'
        } finally {
            Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'supports Maester 3.0 native engine without requiring a maester-tests folder in baseline collector' {
        $collectorPath = Join-Path $script:RepoRoot 'Private/Import/Invoke-TenantBriefBaselineCollections.ps1'
        $raw = Get-Content -LiteralPath $collectorPath -Raw -Encoding UTF8

        $raw | Should -Match 'Maester\.TestCatalog\.json'
        $raw | Should -Match 'Invoke-Maester @mtParams'
        $raw | Should -Match 'if \(\$maesterHasLegacyTests\)'
    }

    It 'verifies upstream-versions.json pins Maester 3.0.0 and upstream check script reads control-crosswalk ids' {
        $uv = Get-Content -LiteralPath (Join-Path $script:RepoRoot 'data/upstream-versions.json') -Raw -Encoding UTF8 | ConvertFrom-Json
        $maesterEntry = $uv.tools | Where-Object { $_.name -eq 'Maester' } | Select-Object -First 1
        $maesterEntry.pinnedVersion | Should -Be '3.0.0'

        $checkRaw = Get-Content -LiteralPath (Join-Path $script:RepoRoot 'tools/Invoke-TenantBriefUpstreamCheck.ps1') -Raw -Encoding UTF8
        $checkRaw | Should -Match 'Maester\.TestCatalog\.json'
        $checkRaw | Should -Not -Match '\$ctrl\.mappings'
    }

    It 'ensures setup.ps1 has no UTF-8 BOM so irm | iex parses with zero errors' {
        $setupPath = Join-Path $script:RepoRoot 'setup.ps1'
        $bytes = [System.IO.File]::ReadAllBytes($setupPath)
        ($bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) | Should -BeFalse

        $raw = [System.IO.File]::ReadAllText($setupPath, [System.Text.UTF8Encoding]::new($false))
        $errs = $null
        $null = [System.Management.Automation.Language.Parser]::ParseInput($raw, [ref]$null, [ref]$errs)
        $errs.Count | Should -Be 0
    }

    It 'uses verified control-level remediation playbooks for canonical and control IDs in TR and EN' {
        $pbPath = Join-Path $script:RepoRoot 'data/remediation-playbooks.json'
        Test-Path -LiteralPath $pbPath | Should -BeTrue
        $pb = Get-Content -LiteralPath $pbPath -Raw -Encoding UTF8 | ConvertFrom-Json
        $pb.playbooks.'TB-ID-LEGACY-AUTH'.tr | Should -Match 'learn\.microsoft\.com'

        $mockTest = [PSCustomObject]@{
            TestId                 = '21796'
            CanonicalId            = 'TB-ID-LEGACY-AUTH'
            TestTitle              = 'Block legacy authentication'
            TestStatus             = 'Failed'
            TestRisk               = 'High'
            TestPillar             = 'Identity'
            TestSource             = 'ZeroTrust'
            TestCategory           = 'Conditional Access'
            TestSfiPillar          = 'Protect identities and secrets'
            TestImplementationCost = 'Low'
            TestMinimumLicense     = 'P1'
            TestImpact             = 'Low'
            TestDescription        = 'Legacy auth check'
            TestResult             = 'Failed'
        }
        $trFinding = InModuleScope TenantBrief -Parameters @{ T = $mockTest } {
            param($T)
            @(New-TenantBriefFindings -Tests @($T) -PillarMap @{} -Language 'tr') | Select-Object -First 1
        }
        $trFinding.RemediationTr | Should -Match 'entra\.microsoft\.com'
        $trFinding.RemediationTr | Should -Match 'https://learn\.microsoft\.com/'
    }
}
