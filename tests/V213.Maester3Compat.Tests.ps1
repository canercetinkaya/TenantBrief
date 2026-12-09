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
        ($items | Where-Object { $_.TestId -eq 'EIDSCA.AF01' }).SkippedReason | Should -Be 'Missing permission scope Policy.Read.All'
        ($items | Where-Object { $_.TestId -eq 'CIS.M365.5.1.1.1' }).SkippedReason | Should -Be 'NotLicensedEntraIDP2'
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
}
