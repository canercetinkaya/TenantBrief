<div align="center">

# TenantBrief

**Strictly read-only, zero-telemetry Microsoft 365 & Azure CISO security posture and license ROI assessment (`EN / TR`)**

[![CI](https://github.com/canercetinkaya/TenantBrief/actions/workflows/ci.yml/badge.svg)](https://github.com/canercetinkaya/TenantBrief/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/canercetinkaya/TenantBrief?color=0ea5e9)](https://github.com/canercetinkaya/TenantBrief/releases)
[![License: MIT](https://img.shields.io/badge/License-MIT-22c55e.svg)](LICENSE)
[![PowerShell](https://img.shields.io/badge/PowerShell-7.0%2B-38bdf8.svg)](https://learn.microsoft.com/powershell/)

*Unifies `Microsoft ZeroTrustAssessment`, `CISA ScubaGear 2.0`, `Microsoft ORCA`, `Maester` (`EIDSCA` / `CIS M365 v7.0.0` / `XSPM`), and optional `EntraFalcon` exports in a single local run across **6 security pillars**, **verified benchmark scores** (no synthetic framework averages), **32-SKU R1–R7 license waste visibility**, and **Microsoft 365 Copilot readiness** — without modifying a single tenant setting.*


**[Read a synthetic source-evidence example](demo/source-evidence-example.md)** · No tenant sign-in or installation. The older HTML files below illustrate the 2.1.1 layout; they are not a 2.1.3 run. Open the GitHub file view and choose **Download raw file** to view an HTML file locally. The one-command bootstrap below follows the moving `master` branch; use the tagged release archive when a fixed source snapshot is required.
<br/>

[![TenantBrief — 20-Second HD Walkthrough (Click to Watch in Browser)](assets/tenantbrief-demo-poster.jpg)](https://canercetinkaya.com/en/blog/tenantbrief-m365-lisans-roi-uyumluluk-analizi/#demo-video)

[🇹🇷 Türkçe README](README.md) · [🌐 English Architecture Essay](https://canercetinkaya.com/en/blog/tenantbrief-m365-lisans-roi-uyumluluk-analizi/) · [📖 Türkçe Mimari İnceleme](https://canercetinkaya.com/tr/blog/tenantbrief-m365-lisans-roi-uyumluluk-analizi/) · [📊 Sample HTML file (EN, 2.1.1)](demo/TenantBriefReport-EN.html) · [📄 Executive summary HTML file (EN, 2.1.1)](demo/TenantBrief-ExecutiveSummary-EN.html)

</div>

---

## Why TenantBrief?

| Enterprise Bottleneck | TenantBrief Approach |
| :--- | :--- |
| **Fragmented scanner tabs & duplicate triage** | Consolidates findings into **6 core security pillars** (`Identity`, `Devices`, `Network`, `Data`, `AI`, `SecOps`) with a crosswalk that merges equivalent checks, keeps related checks separate, and retains each source’s evidence and status. |
| **Misleading synthetic compliance percentages** | Excludes invented framework averages; scores only the benchmarks actually executed (`ZeroTrustAssessment`, `CIS M365 v7.0.0`, `CISA SCuBA`, `ORCA`, `EIDSCA`, `XSPM`, `EntraFalcon`) before deduplication. |
| **Idle M365 E3/E5 & Copilot license waste** | Evaluates live `/subscribedSkus` and `/users` data across **32 SKUs** for **R1–R7 waste categories**, 10 overlap rules, and **L1–L4 Copilot readiness** (list-price baseline; reconcile with EA/CSP rates). |
| **Repeated login prompt fatigue** | Supports zero-prompt certificate app authentication (`Initialize-TenantBriefApp` + `Connect-TenantBrief -UseAppAuth`) or interactive `-Profile Quick` (0–3 prompts) with zero tenant app registration. |
| **Production safety & zero external telemetry** | The assessment does not change tenant settings. Reports are generated locally. Azure Translator is off unless explicitly enabled with `-TranslatorKey`. Import ORCA JSON with `-InputOrcaJsonPath`; live ORCA and its upstream usage statistics require explicit `-RunLiveOrca`. See [SECURITY.md](SECURITY.md). |

---

## Quick Start

### 0. One-Command Setup and Optional Assessment (No `git` or `PowerShell 7` Required)

On Windows 10/11 (Windows PowerShell 5.1 or PowerShell 7), run this command to install TenantBrief and optionally start a read-only tenant assessment — you can inspect [`setup.ps1`](setup.ps1) before running:

```powershell
irm https://raw.githubusercontent.com/canercetinkaya/TenantBrief/master/setup.ps1 | iex
```

This command installs TenantBrief; starting an assessment is optional. Press Enter to finish setup only. Setup does not delete the old Documents/OneDrive copy or existing Graph module versions. The replacement is staged and checked before the previous local copy is moved to a retained backup.
1. Installs **PowerShell 7 (`pwsh`)** via `winget` if missing (automatically detects both classic MSI and MSIX/`WindowsApps` installs),
2. Installs/updates `TenantBrief` directly into `%LOCALAPPDATA%\TenantBrief\Modules\TenantBrief` **without requiring `git`**,
3. Runs an isolated PowerShell 7 session to install/align all prerequisites (`ZeroTrustAssessment`, pinned `Microsoft.Graph.Authentication` + `Microsoft.Graph.Beta.Teams`, `ExchangeOnlineManagement`, `ScubaGear + OPA`, `ORCA`, `Maester`, `Teams`, `SPO`) and verifies each step,
4. If you opt in, connects to the displayed tenant with a saved App Auth profile, or asks for the exact tenant and confirmation before interactive sign-in. Setup never creates an Entra app; run `Initialize-TenantBriefApp` separately only if you need it,
5. Runs a **Full Assessment** (`Invoke-TenantBriefAssessment -Framework All`) and generates the HTML/JSON reports.

> **If an earlier setup left conflicting Graph module versions (`v2.42.0` vs `v2.40.0`):**
> Open a **new PowerShell 7 (`pwsh`)** window and run:
> ```powershell
> Import-Module TenantBrief -Force
> Install-TenantBriefPrerequisites -CleanGraphConflicts
> Connect-TenantBrief -Tenant '<tenant>.onmicrosoft.com'
> Invoke-TenantBriefAssessment -OutputPath "$HOME\TenantBriefReport" -Language en -Framework All
> ```

> Install only without running an assessment: `.\setup.ps1 -InstallOnly` · Run an assessment against an explicit tenant: `.\setup.ps1 -RunAssessment -Tenant contoso.onmicrosoft.com -Language en` (sign-in may still be required)

### 1. Interactive Quick Run (Zero Tenant App Registration)

```powershell
# Read-only prerequisite & auth plan check
Test-TenantBriefPrerequisites
Test-TenantBriefPrerequisites -AuthPlan

# Connect strictly read-only and generate offline EN executive report
Connect-TenantBrief
Invoke-TenantBriefAssessment -OutputPath "$HOME\TenantBriefReport" -Language en -Framework All
```

### 2. Zero-Prompt Unattended App-Only Mode (X.509 Certificate)

```powershell
Import-Module .\TenantBrief.psd1 -Force
Initialize-TenantBriefApp
Connect-TenantBrief -UseAppAuth
Invoke-TenantBriefAssessment -OutputPath "$HOME\TenantBriefReport" -Language en -Framework All

# Full clean rollback whenever needed
Initialize-TenantBriefApp -Remove
```

See [docs/unattended-auth.md](docs/unattended-auth.md) for the exact least-privilege read-only permission matrix, and [NOTICE.md](NOTICE.md) for upstream open-source attributions.

---

## Further Reading

- [TenantBrief: Unifying Microsoft 365 Security Posture and License Waste on One Decision Surface (EN)](https://canercetinkaya.com/en/blog/tenantbrief-m365-lisans-roi-uyumluluk-analizi/)
- [TenantBrief: Microsoft 365 Güvenlik Duruşunu ve Lisans İsrafını Tek Karar Yüzeyinde Buluşturmak (TR)](https://canercetinkaya.com/tr/blog/tenantbrief-m365-lisans-roi-uyumluluk-analizi/)
- [More Enterprise M365, Entra ID, Purview & Defender XDR Guides](https://canercetinkaya.com/en/blog/)
