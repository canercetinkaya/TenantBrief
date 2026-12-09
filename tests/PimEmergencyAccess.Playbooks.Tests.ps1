BeforeAll {
    Import-Module (Join-Path (Split-Path $PSScriptRoot -Parent) 'TenantBrief.psd1') -Force
}

Describe 'PIM remediation and emergency access' {
    It 'renders action-specific guardrails without overriding assessor status' {
        $scubaId = 'SCUBA-MS.AAD.7.5v1'
        $matching = @(
            @{ Id = $scubaId; Status = 'Failed'; Title = 'Synthetic everyday admin provisioned outside PAM' }
            @{ Id = $scubaId; Status = 'Passed'; Title = 'Synthetic everyday admin with a PAM-managed eligible grant' }
            @{ Id = $scubaId; Status = 'Passed'; Title = 'Synthetic emergency admin with a PAM-managed permanent-active grant' }
            @{ Id = '21815'; Status = 'Investigate'; Title = 'Synthetic standing assignments' }
            @{ Id = '21816'; Status = 'Failed'; Title = 'Synthetic direct assignment' }
            @{ Id = '21835'; Status = 'Failed'; Title = 'Synthetic emergency access inventory' }
        )
        $tests = @($matching | ForEach-Object {
            [PSCustomObject]@{ TestId = $_.Id; TestStatus = $_.Status; TestTitle = $_.Title; TestPillar = 'Identity'; TestRisk = 'High' }
        })
        foreach ($lang in 'en', 'tr') {
            $result = @(InModuleScope TenantBrief -Parameters @{ T = $tests; L = $lang } {
                param($T,$L)
                New-TenantBriefFindings -Tests $T -Language $L
            })
            ($result.Status -join ',') | Should -Be 'Failed,Passed,Passed,Investigate,Failed,Failed'
            $result[1].Remediation | Should -BeNullOrEmpty
            $result[2].Remediation | Should -BeNullOrEmpty
            foreach ($index in 0,3,4,5) {
                $result[$index].Remediation | Should -Match 'permanent active'
                $result[$index].Remediation | Should -Match 'security-emergency-access'
            }
            foreach ($index in 0,3,4) {
                $result[$index].RequiredRole | Should -Be 'Privileged Role Administrator'
                $result[$index].Remediation | Should -Match 'Privileged Role Administrator'
            }
            if ($lang -eq 'en') {
                $result[0].Remediation | Should -Match 'assignment origin'
                $result[3].Remediation | Should -Match 'at least two'
            } else {
                $result[0].Remediation | Should -Match 'atamanın nasıl yapıldığını'
                $result[3].Remediation | Should -Match 'en az iki'
            }
            $result[0].Remediation | Should -Match 'msaad75v1'
            $result[0].Remediation | Should -Not -Match 'convert all|tüm.*Eligible yapın'
        }
    }
}
