BeforeAll {
    Import-Module (Join-Path (Split-Path $PSScriptRoot -Parent) 'TenantBrief.psd1') -Force
}
Describe 'Evidence-preserving control correlation' {
    It 'preserves same-source disagreement and picks evidence independent of input order' {
        InModuleScope TenantBrief {
            $pass = [pscustomobject]@{ TestId = 'MT.1052'; TestSource = 'Maester'; TestStatus = 'Passed'; TestResult = 'pass evidence'; TestDescription = 'pass description'; TestRisk = 'High' }
            $fail = [pscustomobject]@{ TestId = 'MT.1052'; TestSource = 'Maester'; TestStatus = 'Failed'; TestResult = 'failure evidence'; TestDescription = 'failure description'; TestRisk = 'High' }
            $skip = [pscustomobject]@{ TestId = '21808'; TestSource = 'ZeroTrust'; TestStatus = 'Skipped'; TestResult = 'skip evidence'; TestRisk = 'Critical' }
            $r = New-TenantBriefCorrelatedTests -Tests @($pass,$fail,$skip)
            $r2 = New-TenantBriefCorrelatedTests -Tests @($skip,$fail,$pass)
            $r.StatusConflict | Should -BeTrue
            $r.TestResult | Should -Be 'failure evidence'
            $r.TestDescription | Should -Be 'failure description'
            $r.TestRisk | Should -Be 'High'
            $r.SourceObservations.Count | Should -Be 3
            ($r.SourceObservations.Result -join ';') | Should -Be 'failure evidence;pass evidence;skip evidence'
            ($r | ConvertTo-Json -Depth 8 -Compress) | Should -Be ($r2 | ConvertTo-Json -Depth 8 -Compress)
            $s = New-TenantBriefCorrelatedTests -Tests @($pass,$skip)
            $s.TestStatus | Should -Be 'Passed'
            $s.StatusConflict | Should -BeFalse
        }
    }
    It 'keeps narrower checks and different scopes separate without losing the related family' {
        InModuleScope TenantBrief {
            $rows = @(
                [pscustomobject]@{ TestId = '21816'; TestSource = 'ZeroTrust'; TestStatus = 'Failed' }
                [pscustomobject]@{ TestId = 'SCUBA-MS.AAD.7.5v1'; TestSource = 'CISA SCuBA'; TestStatus = 'Passed' }
                [pscustomobject]@{ TestId = 'SCUBA-MS.AAD.7.4v1'; TestSource = 'CISA SCuBA'; TestStatus = 'Passed' }
            )
            $r = @(New-TenantBriefCorrelatedTests -Tests $rows)
            $r.Count | Should -Be 3
            ($r.ControlFamilyId | Sort-Object -Unique) | Should -Be 'TB-ID-PRIVILEGED-PIM'
            $scopeA = [pscustomobject]@{ TestId = '21808'; TestSource = 'ZeroTrust'; TestStatus = 'Passed'; AssessmentScope = 'policy A' }
            $scopeB = [pscustomobject]@{ TestId = 'SCUBA-MS.AAD.3.9v1'; TestSource = 'CISA SCuBA'; TestStatus = 'Failed'; AssessmentScope = 'policy B' }
            @(New-TenantBriefCorrelatedTests -Tests @($scopeA,$scopeB)).Count | Should -Be 2
        }
    }
    It 'never fabricates a known ORCA control ID from its input position' {
        $file = Join-Path $TestDrive 'orca.json'
        @{ Results = @(1..105 | ForEach-Object { @{ Name = "Missing ID $_"; Result = 1 } }) } |
            ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $file
        InModuleScope TenantBrief -Parameters @{ File = $file } {
            param($File)
            $rows = @(Import-TenantBriefOrcaResults -Path $File)
            $rows[104].TestId | Should -Be 'ORCA-UNKNOWN-105'
            @(New-TenantBriefCorrelatedTests -Tests $rows | Where-Object CanonicalId).Count | Should -Be 0
        }
    }
}
