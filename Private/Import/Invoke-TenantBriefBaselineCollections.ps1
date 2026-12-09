function Invoke-TenantBriefScubaSubprocess {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$WinPowerShellPath,

        [Parameter(Mandatory = $true)]
        [string[]]$ProductNames,

        [Parameter(Mandatory = $true)]
        [string]$OpaPath,

        [Parameter(Mandatory = $true)]
        [string]$OutPath,

        [Parameter(Mandatory = $false)]
        [string[]]$ExtraModulePaths = @()
    )

    $esc = { param([string]$s) $s -replace "'", "''" }
    $prodLiteral = (@($ProductNames | ForEach-Object { "'" + (& $esc $_) + "'" }) -join ', ')
    $pathItems = @($ExtraModulePaths | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | Select-Object -Unique)
    $pathLiteral = (@($pathItems | ForEach-Object { "'" + (& $esc $_) + "'" }) -join ', ')
    $opaLiteral = & $esc $OpaPath
    $outLiteral = & $esc $OutPath

    $runnerPath = Join-Path ([System.IO.Path]::GetTempPath()) ("tb-scuba-winps51-" + [guid]::NewGuid().ToString('N').Substring(0, 8) + '.ps1')
    $logPath = Join-Path $OutPath 'scuba-subprocess.log'
    $runnerScript = @"
`$ErrorActionPreference = 'Continue'
[System.Threading.Thread]::CurrentThread.CurrentCulture = [System.Globalization.CultureInfo]::InvariantCulture
`$extraPaths = @($pathLiteral) | Where-Object { `$_ -and (Test-Path -LiteralPath `$_) }
`$cleanPs51 = @(`$env:PSModulePath -split ';' | Where-Object { `$_ -and `$_ -notmatch '(?i)\\PowerShell\\7(\\|`$)' })
`$env:PSModulePath = ((@(`$extraPaths) + `$cleanPs51) | Select-Object -Unique) -join ';'
Import-Module ScubaGear -Force -ErrorAction Stop
Invoke-SCuBA -ProductNames @($prodLiteral) -LogIn:`$true -DisconnectOnExit:`$false -OPAPath '$opaLiteral' -OutPath '$outLiteral' -Quiet
"@

    try {
        Set-Content -LiteralPath $runnerPath -Value $runnerScript -Encoding UTF8
        & $WinPowerShellPath -NoProfile -ExecutionPolicy Bypass -File $runnerPath *>&1 | Out-File -LiteralPath $logPath -Encoding UTF8
        return [int]$LASTEXITCODE
    } finally {
        Remove-Item -LiteralPath $runnerPath -Force -ErrorAction SilentlyContinue
    }
}

function Invoke-TenantBriefBaselineCollections {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$OutputPath,

        [Parameter(Mandatory = $false)]
        [string]$Account,

        [Parameter(Mandatory = $true)]
        [scriptblock]$Log,

        [Parameter(Mandatory = $true)]
        [hashtable]$State,

        [Parameter(Mandatory = $false)]
        [AllowEmptyCollection()]
        [System.Collections.Generic.List[object]]$Diagnostics,

        [Parameter(Mandatory = $false)]
        [object]$Manifest,

        [Parameter(Mandatory = $false)]
        [string]$ManifestPath,

        [Parameter(Mandatory = $false)]
        [switch]$SkipMaester,

        [Parameter(Mandatory = $false)]
        [switch]$RunLiveOrca,

        [Parameter(Mandatory = $false)]
        [string[]]$ScubaProducts = @('aad', 'securitysuite', 'exo', 'powerplatform', 'sharepoint', 'teams', 'powerbi'),

        [Parameter(Mandatory = $false)]
        [switch]$AutoFixDependencies,

        [Parameter(Mandatory = $false)]
        [switch]$ScubaInteractiveLogin,

        [Parameter(Mandatory = $false)]
        [PSCustomObject]$AppAuth = $null
    )

    $markStage = {
        param([int]$StageNumber, [string]$StageName, [string]$StageStatus, [string]$StageMessage)
        if (-not $Manifest -or -not $ManifestPath) { return }
        Set-TenantBriefStage -Manifest $Manifest -Stage $StageNumber -Name $StageName -Status $StageStatus -Message $StageMessage
        Save-TenantBriefRunManifest -Manifest $Manifest -Path $ManifestPath -Diagnostics $Diagnostics
    }
    $note = {
        param([int]$StageNumber, [string]$Component, [string]$Note)
        if ($null -eq $Diagnostics) { return }
        Add-TenantBriefDiagnostic -Diagnostics $Diagnostics -Stage $StageNumber -Component $Component -Message $Note
    }

    $collected = @()
    $scubaOk = $false
    $orcaOk = $false
    $orcaSkipped = $false
    & $markStage 2 'CISA ScubaGear' 'started' ''

    if (-not (Get-Module -ListAvailable -Name 'ScubaGear')) {
        if ($AutoFixDependencies) {
            & $Log "[Stage 2/5] ScubaGear not found — installing from PSGallery..."
            try { Install-Module -Name ScubaGear -Repository PSGallery -Scope CurrentUser -Force -AllowClobber -ErrorAction Stop } catch {
                & $note 2 'ScubaGear' "Module install failed: $($_.Exception.Message)"
            }
        } else {
            & $Log "[Stage 2/5] ScubaGear not installed (skipped). Run: Install-Module ScubaGear -Scope CurrentUser (or pass -AutoFixDependencies)."
            & $note 2 'ScubaGear' 'Module not installed. Run: Install-Module ScubaGear -Scope CurrentUser (or pass -AutoFixDependencies).'
        }
    }
    if (Get-Module -ListAvailable -Name 'ScubaGear') {
        $scubaOut = Join-Path $OutputPath 'raw-scuba'
        if (-not (Test-Path $scubaOut)) { New-Item -ItemType Directory -Path $scubaOut -Force | Out-Null }
        try {
            if (-not (Get-Module -ListAvailable -Name 'powershell-yaml')) {
                if ($AutoFixDependencies) {
                    Install-Module -Name 'powershell-yaml' -Repository PSGallery -Scope CurrentUser -Force -ErrorAction SilentlyContinue
                } else {
                    & $note 2 'ScubaGear' 'Optional dependency powershell-yaml missing. Run: Install-Module powershell-yaml -Scope CurrentUser.'
                }
            }
            $scubaMod = Get-Module -ListAvailable -Name 'ScubaGear' | Select-Object -First 1
            $winPsCmd = if ($ScubaInteractiveLogin) { Get-Command -Name 'powershell.exe' -ErrorAction SilentlyContinue | Select-Object -First 1 } else { $null }
            $hasRealModuleBase = ($null -ne $scubaMod -and $scubaMod.PSObject.Properties['ModuleBase'] -and -not [string]::IsNullOrWhiteSpace([string]$scubaMod.ModuleBase))
            $useWinPsSubprocess = ([bool]$ScubaInteractiveLogin -and $null -ne $winPsCmd -and $hasRealModuleBase)

            $opaDir = Join-Path $env:USERPROFILE '.scubagear\Tools'
            $opaExePath = Join-Path $opaDir 'opa_windows_amd64.exe'
            if (-not $useWinPsSubprocess) {
                Set-StrictMode -Off
                try {
                    Import-Module ScubaGear -ErrorAction Stop -WarningAction SilentlyContinue 6>$null 3>$null 2>$null | Out-Null
                } finally {
                    Set-StrictMode -Version Latest
                }
            }
            if (-not (Test-Path $opaExePath)) {
                if ($AutoFixDependencies) {
                    if ($useWinPsSubprocess) {
                        Set-StrictMode -Off
                        try { Import-Module ScubaGear -ErrorAction Stop -WarningAction SilentlyContinue 6>$null 3>$null 2>$null | Out-Null } finally { Set-StrictMode -Version Latest }
                    }
                    & $Log "[Stage 2/5] Installing OPA executable for ScubaGear..."
                    Install-OPAforSCuBA | Out-Null
                } else {
                    throw "OPA executable missing at '$opaExePath'. Run: Install-OPAforSCuBA (or pass -AutoFixDependencies)."
                }
            }
            $requestedScuba = @($ScubaProducts | ForEach-Object { ([string]$_).Trim().ToLowerInvariant() } | Where-Object { $_ } | Select-Object -Unique)
            if ($requestedScuba.Count -eq 0) { $requestedScuba = @('aad', 'securitysuite', 'exo', 'powerplatform', 'sharepoint', 'teams', 'powerbi') }

            $scubaItems = @()
            $hasAppAuth = ($null -ne $AppAuth -and $AppAuth.PSObject.Properties['AppId'] -and -not [string]::IsNullOrWhiteSpace([string]$AppAuth.AppId) -and $AppAuth.PSObject.Properties['CertificateThumbprint'] -and -not [string]::IsNullOrWhiteSpace([string]$AppAuth.CertificateThumbprint) -and $AppAuth.PSObject.Properties['Organization'] -and -not [string]::IsNullOrWhiteSpace([string]$AppAuth.Organization))

            if ($hasAppAuth) {
                & $Log "[Stage 2/5] Running CISA ScubaGear in Zero-Popup App-Only mode (InvariantCulture): $($requestedScuba -join ', ')..."
                $prevCulture = [System.Threading.Thread]::CurrentThread.CurrentCulture
                try {
                    [System.Threading.Thread]::CurrentThread.CurrentCulture = [System.Globalization.CultureInfo]::InvariantCulture
                    $null = Invoke-SCuBA -ProductNames $requestedScuba -LogIn:$true -AppID ([string]$AppAuth.AppId) -CertificateThumbprint ([string]$AppAuth.CertificateThumbprint) -Organization ([string]$AppAuth.Organization) -DisconnectOnExit:$false -OPAPath $opaDir -OutPath $scubaOut -Quiet 6>$null 3>$null
                } finally {
                    [System.Threading.Thread]::CurrentThread.CurrentCulture = $prevCulture
                }
                $scubaItems = @(Import-TenantBriefScubaResults -Path $scubaOut)
            } else {
                $mainSessionProds = @($requestedScuba | Where-Object { $_ -eq 'aad' })
                $remainingProds   = @($requestedScuba | Where-Object { $_ -ne 'aad' })

                # Empirically verified on ScubaGear 2.0.0: 'aad' succeeds in main session with -LogIn:$false (0 extra prompts).
                # Run 'aad' in main session first under InvariantCulture; isolate only remaining non-AAD products in PS 5.1 subprocess.
                $aadDoneInMain = $false
                if ($mainSessionProds.Count -gt 0 -and (Get-Command Invoke-SCuBA -ErrorAction SilentlyContinue)) {
                    $scubaMainOut = Join-Path $scubaOut 'main-aad'
                    New-Item -ItemType Directory -Path $scubaMainOut -Force | Out-Null
                    & $Log "[Stage 2/5] Running CISA ScubaGear in main session (InvariantCulture): $($mainSessionProds -join ', ') — LogIn=False (0 extra prompts)..."
                    $prevCulture = [System.Threading.Thread]::CurrentThread.CurrentCulture
                    try {
                        [System.Threading.Thread]::CurrentThread.CurrentCulture = [System.Globalization.CultureInfo]::InvariantCulture
                        $null = Invoke-SCuBA -ProductNames $mainSessionProds -LogIn:$false -DisconnectOnExit:$false -OPAPath $opaDir -OutPath $scubaMainOut -Quiet 6>$null 3>$null
                    } catch {
                        Write-Verbose ("Main-session ScubaGear aad attempt failed: " + $_.Exception.Message)
                    } finally {
                        [System.Threading.Thread]::CurrentThread.CurrentCulture = $prevCulture
                    }
                    $mainItems = @(Import-TenantBriefScubaResults -Path $scubaMainOut)
                    if ($mainItems.Count -gt 0) {
                        $scubaItems += $mainItems
                        $aadDoneInMain = $true
                    }
                }

                $subTargetProds = if ($aadDoneInMain) { $remainingProds } else { $requestedScuba }

                if ($useWinPsSubprocess -and $subTargetProds.Count -gt 0) {
                    $scubaSubOut = Join-Path $scubaOut 'sub-interactive'
                    New-Item -ItemType Directory -Path $scubaSubOut -Force | Out-Null
                    & $Log "[Stage 2/5] Running remaining CISA ScubaGear products in isolated Windows PowerShell 5.1 (InvariantCulture) ($($subTargetProds -join ', ') — LogIn=True)..."
                    $extraModPaths = [System.Collections.Generic.List[string]]::new()
                    $modParent = Split-Path -Path ([string]$scubaMod.ModuleBase) -Parent
                    if ($modParent) {
                        $modGrandParent = Split-Path -Path $modParent -Parent
                        if ($modGrandParent) { $extraModPaths.Add($modGrandParent) }
                        $extraModPaths.Add($modParent)
                    }
                    $scubaExit = Invoke-TenantBriefScubaSubprocess -WinPowerShellPath $winPsCmd.Source -ProductNames $subTargetProds -OpaPath $opaDir -OutPath $scubaSubOut -ExtraModulePaths $extraModPaths.ToArray()
                    if ($null -ne $scubaExit -and $scubaExit -ne 0 -and $null -ne $Diagnostics) {
                        Add-TenantBriefDiagnostic -Diagnostics $Diagnostics -Stage 2 -Component 'ScubaGear' -Message "ScubaGear Windows PowerShell 5.1 subprocess exited with code $scubaExit." -Severity 'Warning' -Remedy 'Check raw-scuba\sub-interactive\DebugLogs\ScubaGear-DebugLog-ErrorReport.md for authentication or provider details.'
                    }
                    $subItems = @(Import-TenantBriefScubaResults -Path $scubaSubOut)
                    if ($subItems.Count -gt 0) {
                        $scubaItems += $subItems
                    }
                } elseif (-not $useWinPsSubprocess -and $subTargetProds.Count -gt 0 -and ($ScubaInteractiveLogin -or -not $aadDoneInMain)) {
                    & $Log "[Stage 2/5] Running CISA ScubaGear checks ($($subTargetProds -join ', ') — LogIn=$([bool]$ScubaInteractiveLogin))..."
                    $prevCulture = [System.Threading.Thread]::CurrentThread.CurrentCulture
                    try {
                        [System.Threading.Thread]::CurrentThread.CurrentCulture = [System.Globalization.CultureInfo]::InvariantCulture
                        $null = Invoke-SCuBA -ProductNames $subTargetProds -LogIn:([bool]$ScubaInteractiveLogin) -DisconnectOnExit:$false -OPAPath $opaDir -OutPath $scubaOut -Quiet 6>$null 3>$null
                    } finally {
                        [System.Threading.Thread]::CurrentThread.CurrentCulture = $prevCulture
                    }
                    $extraItems = @(Import-TenantBriefScubaResults -Path $scubaOut)
                    if ($extraItems.Count -gt 0) {
                        $scubaItems += $extraItems
                    }
                }
            }
            $executedScuba = @($scubaItems | ForEach-Object { ([string]$_.TestCategory).Trim().ToLowerInvariant() } | Where-Object { $_ } | Select-Object -Unique)
            $skippedScuba = @($requestedScuba | Where-Object { $executedScuba -notcontains $_ })
            if ($Manifest) {
                $scubaSummaryObj = [PSCustomObject]@{
                    Requested = @($requestedScuba)
                    Executed  = @($executedScuba)
                    Skipped   = @($skippedScuba)
                }
                $Manifest | Add-Member -NotePropertyName 'ScubaProducts' -NotePropertyValue $scubaSummaryObj -Force
            }
            if ($skippedScuba.Count -gt 0 -and $null -ne $Diagnostics) {
                $skipListStr = $skippedScuba -join ', '
                $msgScuba = "ScubaGear partial coverage ($($executedScuba.Count)/$($requestedScuba.Count) products executed). Skipped: $skipListStr."
                $remScuba = "ScubaGear 2.0 requires its own authentication context for non-AAD providers. Re-run with -ScubaInteractiveLogin for interactive full 7-product coverage, or run Invoke-SCuBA directly with -AppID, -CertificateThumbprint, and -Organization for non-interactive coverage."
                Add-TenantBriefDiagnostic -Diagnostics $Diagnostics -Stage 2 -Component 'ScubaGear' -Message $msgScuba -Severity 'Warning' -Remedy $remScuba
            }
            if ($scubaItems.Count -gt 0) {
                $collected += $scubaItems
                & $Log "[Stage 2/5] ScubaGear completed: $($scubaItems.Count) controls merged ($($executedScuba.Count)/$($requestedScuba.Count) products)."
                $scubaOk = $true
            } else {
                "ScubaGear finished without ScubaResults.json / *Report.json output." | Set-Content -Path (Join-Path $scubaOut 'scuba-error.txt') -Encoding UTF8
                & $Log "[Stage 2/5] ScubaGear finished with no JSON output (check raw-scuba\DebugLogs)."
                & $note 2 'ScubaGear' 'Finished without ScubaResults.json / *Report.json output.'
            }
        } catch {
            $errMsg = $_.Exception.Message
            $errMsg | Set-Content -Path (Join-Path $scubaOut 'scuba-error.txt') -Encoding UTF8
            & $Log "[Stage 2/5] ScubaGear skipped: $errMsg"
            & $note 2 'ScubaGear' "Skipped: $errMsg"
        }
    }

    if ($scubaOk) {
        & $markStage 2 'CISA ScubaGear' 'completed' 'ScubaGear controls merged.'
    } else {
        & $markStage 2 'CISA ScubaGear' 'failed' 'ScubaGear produced no controls; the report continues without the SCuBA baseline.'
    }

    $State.Stage = 3
    & $markStage 3 'Microsoft ORCA & Maester' 'started' ''
    if (-not $RunLiveOrca) {
        $orcaSkipped = $true
        & $Log "[Stage 3/5] Live ORCA not requested. Use -InputOrcaJsonPath to import evidence without running ORCA."
    }
    if ($RunLiveOrca -and -not (Get-Module -ListAvailable -Name 'ORCA')) {
        if ($AutoFixDependencies) {
            & $Log "[Stage 3/5] ORCA not found — installing from PSGallery..."
            try { Install-Module -Name ORCA -Repository PSGallery -Scope CurrentUser -Force -AllowClobber -ErrorAction Stop } catch {
                & $note 3 'ORCA' "Module install failed: $($_.Exception.Message)"
            }
        } else {
            & $Log "[Stage 3/5] ORCA not installed (skipped). Run: Install-Module ORCA -Scope CurrentUser (or pass -AutoFixDependencies)."
            & $note 3 'ORCA' 'Module not installed. Run: Install-Module ORCA -Scope CurrentUser (or pass -AutoFixDependencies).'
        }
    }
    if ($RunLiveOrca -and (Get-Module -ListAvailable -Name 'ORCA')) {
        $orcaOut = Join-Path $OutputPath 'raw-orca'
        if (-not (Test-Path $orcaOut)) { New-Item -ItemType Directory -Path $orcaOut -Force | Out-Null }
        try {
            Get-Module tmpEXO_* -ErrorAction SilentlyContinue | Import-Module -Global -DisableNameChecking -WarningAction SilentlyContinue -ErrorAction SilentlyContinue | Out-Null
            $exoDoms = @()
            if (Get-Command Get-AcceptedDomain -ErrorAction SilentlyContinue) {
                try { $exoDoms = @(Get-AcceptedDomain -ErrorAction Stop) } catch { $exoDoms = @() }
            }
            if ($exoDoms.Count -eq 0 -and (Get-Command Connect-ExchangeOnline -ErrorAction SilentlyContinue)) {
                & $Log "[Stage 3/5] Refreshing Exchange Online session for ORCA..."
                try {
                    $exoUpn = $Account
                    if ($exoUpn) {
                        $null = Connect-ExchangeOnline -UserPrincipalName $exoUpn -ShowBanner:$false -ErrorAction Stop
                    } else {
                        $null = Connect-ExchangeOnline -ShowBanner:$false -ErrorAction Stop
                    }
                    Get-Module tmpEXO_* -ErrorAction SilentlyContinue | Import-Module -Global -DisableNameChecking -WarningAction SilentlyContinue -ErrorAction SilentlyContinue | Out-Null
                    $exoDoms = @(Get-AcceptedDomain -ErrorAction SilentlyContinue)
                } catch {}
            }

            if ($exoDoms.Count -eq 0) {
                "Exchange Online session unavailable or Get-AcceptedDomain returned 0 domains." | Set-Content -Path (Join-Path $orcaOut 'orca-error.txt') -Encoding UTF8
                & $Log "[Stage 3/5] ORCA skipped: Exchange Online session not connected or returned no domains."
                & $note 3 'ORCA' 'Skipped: Exchange Online session not connected or Get-AcceptedDomain returned 0 domains.'
                $orcaSkipped = $true
            } else {
                & $Log "[Stage 3/5] Running live Microsoft ORCA checks (upstream usage statistics are enabled)..."
                Import-Module ORCA -Global -DisableNameChecking -WarningAction SilentlyContinue -ErrorAction Stop 6>$null 3>$null | Out-Null
                $null = Invoke-ORCA -Connect:$false -SCC:$false -PerformVersionCheck:$false -InstallModules:$false -ShowSurvey:$false -Output @('JSON') -OutputOptions @{ JSON = @{ OutputDirectory = $orcaOut } } 6>$null 3>$null
                $orcaItems = @(Import-TenantBriefOrcaResults -Path $orcaOut)
                if ($orcaItems.Count -gt 0) {
                    $collected += $orcaItems
                    & $Log "[Stage 3/5] ORCA completed: $($orcaItems.Count) controls merged."
                    $orcaOk = $true
                } else {
                    "ORCA finished without emitting JSON into '$orcaOut'." | Set-Content -Path (Join-Path $orcaOut 'orca-error.txt') -Encoding UTF8
                    & $Log "[Stage 3/5] ORCA finished without JSON output."
                    & $note 3 'ORCA' 'Finished without JSON output.'
                }
            }
        } catch {
            $errMsg = $_.Exception.Message
            $errMsg | Set-Content -Path (Join-Path $orcaOut 'orca-error.txt') -Encoding UTF8
            & $Log "[Stage 3/5] ORCA skipped: $errMsg"
            & $note 3 'ORCA' "Skipped: $errMsg"
        }
    }

    $maesterOk = $false
    $maesterCount = 0
    if (-not $SkipMaester -and (Get-Module -ListAvailable -Name 'Maester')) {
        $maesterOut = Join-Path $OutputPath 'raw-maester'
        if (-not (Test-Path $maesterOut)) { New-Item -ItemType Directory -Path $maesterOut -Force | Out-Null }
        $maesterJsonPath = Join-Path $maesterOut 'MaesterResults.json'
        try {
            Set-StrictMode -Off
            try {
                Import-Module Maester -Global -DisableNameChecking -WarningAction SilentlyContinue -ErrorAction Stop 6>$null 3>$null 2>$null | Out-Null
                $maesterMod = Get-Module -Name 'Maester' | Select-Object -First 1
                $maesterTestsPath = if ($maesterMod) { Join-Path $maesterMod.ModuleBase 'maester-tests' } else { $null }
                $maesterHasLegacyTests = [bool]($maesterTestsPath -and (Test-Path -LiteralPath $maesterTestsPath))
                $maesterHasNativeCatalog = [bool]($maesterMod -and (
                    (Test-Path -LiteralPath (Join-Path $maesterMod.ModuleBase 'Maester.TestCatalog.json')) -or
                    ($maesterMod.Version -ge [version]'3.0.0')
                ))
                if ($maesterHasLegacyTests -or $maesterHasNativeCatalog) {
                    $mtMode = if ($maesterHasNativeCatalog -and -not $maesterHasLegacyTests) { 'native 3.x engine' } else { 'legacy 2.x tests' }
                    & $Log "[Stage 3b/5] Running Maester checks (EIDSCA, CIS, Maester & XSPM — $mtMode, reusing active Graph session)..."
                    $mtParams = @{
                        ExcludeTag       = @('ORCA', 'CISA', 'AD', 'LongRunning', 'Preview')
                        SkipGraphConnect = $true
                        NonInteractive   = $true
                        NoLogo           = $true
                        DisableTelemetry = $true
                        SkipVersionCheck = $true
                        Verbosity        = 'None'
                        OutputJsonFile   = $maesterJsonPath
                        PassThru         = $true
                    }
                    if ($maesterHasLegacyTests) {
                        $mtParams['Path'] = $maesterTestsPath
                    }
                    $mtRes = Invoke-Maester @mtParams 6>$null 3>$null 2>$null
                    $mtItems = @(Import-TenantBriefMaesterResults -MaesterResult $mtRes -JsonPath $maesterJsonPath)
                    if ($mtItems.Count -gt 0) {
                        $collected += $mtItems
                        $maesterCount = $mtItems.Count
                        $maesterOk = $true
                        & $Log "[Stage 3b/5] Maester completed: $maesterCount controls merged."
                    }
                }
            } finally {
                Set-StrictMode -Version Latest
            }
        } catch {
            $errMsg = $_.Exception.Message
            $errMsg | Set-Content -Path (Join-Path $maesterOut 'maester-error.txt') -Encoding UTF8
            & $Log "[Stage 3b/5] Maester skipped: $errMsg"
            & $note 3 'Maester' "Skipped: $errMsg"
        }
    }

    if ($orcaOk -and $maesterOk) {
        & $markStage 3 'Microsoft ORCA & Maester' 'completed' "ORCA & Maester ($maesterCount) controls merged."
    } elseif ($orcaOk) {
        & $markStage 3 'Microsoft ORCA & Maester' 'completed' 'ORCA controls merged.'
    } elseif ($maesterOk) {
        & $markStage 3 'Microsoft ORCA & Maester' 'completed' "Maester ($maesterCount) controls merged; ORCA skipped or unavailable."
    } elseif ($orcaSkipped) {
        & $markStage 3 'Microsoft ORCA & Maester' 'skipped' 'Exchange Online session unavailable; ORCA & Maester were not completed.'
    } else {
        & $markStage 3 'Microsoft ORCA & Maester' 'failed' 'ORCA/Maester produced no controls; the report continues without Defender for Office 365 & Maester checks.'
    }

    return $collected
}
