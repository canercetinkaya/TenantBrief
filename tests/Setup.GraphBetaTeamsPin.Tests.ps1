Describe 'Microsoft.Graph.Beta.Teams version pinning' {
    BeforeAll {
        $script:resolvePath = Join-Path $PSScriptRoot '..\Private\Import\Resolve-TenantBriefGraphModule.ps1'
        $script:installPath = Join-Path $PSScriptRoot '..\Public\Install-TenantBriefPrerequisites.ps1'
        $script:resolveText = Get-Content -LiteralPath $script:resolvePath -Raw
        $script:installText = Get-Content -LiteralPath $script:installPath -Raw
    }

    It 'parses both modified scripts with zero syntax errors' {
        foreach ($p in @($script:resolvePath, $script:installPath)) {
            $tokens = $null
            $errors = $null
            $null = [System.Management.Automation.Language.Parser]::ParseFile($p, [ref]$tokens, [ref]$errors)
            $errors.Count | Should -Be 0
        }
    }

    It 'reads Microsoft.Graph.Beta.Teams RequiredVersion from ZeroTrustAssessment manifest' {
        $script:resolveText | Should -Match "Microsoft\.Graph\.Beta\.Teams"
        $script:resolveText | Should -Match "RequiredGraphBetaTeamsVersion"
    }

    It 'pins Microsoft.Graph.Beta.Teams in Install-TenantBriefPrerequisites instead of pulling unpinned latest' {
        $script:installText | Should -Match "RequiredGraphBetaTeamsVersion"
        $script:installText | Should -Match 'Name\s*=\s*''Microsoft\.Graph\.Beta\.Teams'';\s*Min\s*=\s*'''';\s*Req\s*=\s*\$graphBetaTeamsPin'
    }
}
