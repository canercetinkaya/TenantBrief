Describe 'setup.ps1 PowerShell 7 MSIX & MSI Detection' {
    BeforeAll {
        $script:setupPath = Join-Path $PSScriptRoot '..\setup.ps1'
        $script:setupText = Get-Content -LiteralPath $script:setupPath -Raw
    }

    It 'parses cleanly with zero syntax errors' {
        $tokens = $null
        $errors = $null
        $null = [System.Management.Automation.Language.Parser]::ParseFile($script:setupPath, [ref]$tokens, [ref]$errors)
        $errors.Count | Should -Be 0
    }

    It 'detects MSIX WindowsApps alias and AppxPackage install path in addition to Program Files MSI' {
        $script:setupText | Should -Match 'Microsoft\\WindowsApps\\pwsh\.exe'
        $script:setupText | Should -Match 'Get-AppxPackage'
        $script:setupText | Should -Match 'PowerShell\\7\\pwsh\.exe'
    }

    It 'refreshes PATH from Machine and User environment variables before resolving pwsh' {
        $script:setupText | Should -Match "GetEnvironmentVariable\('Path',\s*'Machine'\)"
        $script:setupText | Should -Match "GetEnvironmentVariable\('Path',\s*'User'\)"
    }
}
