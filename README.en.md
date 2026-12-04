<div align="center">

# TenantBrief

**Strictly read-only, zero-telemetry Microsoft 365 & Azure CISO security posture and license ROI assessment (`EN / TR`)**

[![CI](https://github.com/canercetinkaya/TenantBrief/actions/workflows/ci.yml/badge.svg)](https://github.com/canercetinkaya/TenantBrief/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/canercetinkaya/TenantBrief?color=0ea5e9)](https://github.com/canercetinkaya/TenantBrief/releases)
[![License: MIT](https://img.shields.io/badge/License-MIT-22c55e.svg)](LICENSE)
[![PowerShell](https://img.shields.io/badge/PowerShell-7.0%2B-38bdf8.svg)](https://learn.microsoft.com/powershell/)
[![Pester](https://img.shields.io/badge/Pester-136%2F136%20PASS-16a34a.svg)](tests/)

*Unifies `Microsoft ZeroTrustAssessment`, `CISA ScubaGear 2.0`, `Microsoft ORCA`, `Maester` (`EIDSCA` / `CIS M365 v7.0.0` / `XSPM`), and optional `EntraFalcon` exports in a single local run across **6 security pillars**, **verified benchmark scores** (no synthetic framework averages), **32-SKU R1–R7 license waste visibility**, and **Microsoft 365 Copilot readiness** — without modifying a single tenant setting.*

<br/>

[![TenantBrief — 20-Second HD Walkthrough (Click to Watch in Browser)](assets/tenantbrief-demo-poster.jpg)](https://canercetinkaya.com/en/blog/tenantbrief-m365-lisans-roi-uyumluluk-analizi/#demo-video)

[🇹🇷 Türkçe README](README.md) · [🌐 English Architecture Essay](https://canercetinkaya.com/en/blog/tenantbrief-m365-lisans-roi-uyumluluk-analizi/) · [📖 Türkçe Mimari İnceleme](https://canercetinkaya.com/tr/blog/tenantbrief-m365-lisans-roi-uyumluluk-analizi/) · [📊 Live Demo (EN)](demo/TenantBriefReport-EN.html) · [📄 CISO Executive PDF (EN)](demo/TenantBrief-ExecutiveSummary-EN.html)

</div>

---

## Why TenantBrief?

| Enterprise Bottleneck | TenantBrief Approach |
| :--- | :--- |
| **Fragmented scanner tabs & duplicate triage** | Consolidates findings into **6 core security pillars** (`Identity`, `Devices`, `Network`, `Data`, `AI`, `SecOps`) with a **42-control crosswalk** preserving source provenance badges. |
| **Misleading synthetic compliance percentages** | Excludes invented framework averages; scores only the benchmarks actually executed (`ZeroTrustAssessment`, `CIS M365 v7.0.0`, `CISA SCuBA`, `ORCA`, `EIDSCA`, `XSPM`, `EntraFalcon`) before deduplication. |
| **Idle M365 E3/E5 & Copilot license waste** | Evaluates live `/subscribedSkus` and `/users` data across **32 SKUs** for **R1–R7 waste categories**, 10 overlap rules, and **L1–L4 Copilot readiness** (list-price baseline; reconcile with EA/CSP rates). |
| **Repeated login prompt fatigue** | Supports zero-prompt certificate app authentication (`Initialize-TenantBriefApp` + `Connect-TenantBrief -UseAppAuth`) or interactive `-Profile Quick` (0–3 prompts) with zero tenant app registration. |
| **Production safety & zero external telemetry** | **100% read-only**, zero external cloud/AI uploads, strict offline CSP (`default-src 'none'`), HTML-escaped JSON, light/dark report theme, and `-Anonymize` masking. |

---

## Quick Start

### 0. One-Command Zero-Friction Setup (No `git` or `PowerShell 7` Pre-Install Required)

On a fresh Windows 10/11 machine (from default Windows PowerShell 5.1 or PowerShell 7), run one command — you can inspect [`setup.ps1`](setup.ps1) before running:

```powershell
irm https://raw.githubusercontent.com/canercetinkaya/TenantBrief/master/setup.ps1 | iex
```

This single command automatically:
1. Installs **PowerShell 7 (`pwsh`)** via `winget` if missing,
2. Downloads and installs `TenantBrief` directly into `Documents\PowerShell\Modules\TenantBrief` **without requiring `git`** (so all cmdlets work from any directory),
3. Launches a clean isolated PowerShell 7 session to run `Install-TenantBriefPrerequisites -CleanGraphConflicts` — updating `ZeroTrustAssessment (v3.1+)`, aligning the pinned `Microsoft.Graph.Authentication` version, and installing `ExchangeOnlineManagement`, `ScubaGear + OPA`, `ORCA`, and `Maester`.

> **Note (`Microsoft.Graph.Authentication` assembly collision):** If an older `ZeroTrustAssessment` (`2.1.x`) or multiple `Microsoft.Graph.Authentication` versions were previously installed on your machine, open a **fresh PowerShell 7 window** after setup. Starting with `v2.1.2`, `Initialize-TenantBriefApp` and `Connect-TenantBrief -UseAppAuth` pre-import the exact pinned Graph version first, and Stage 1 automatically self-heals in an isolated `pwsh` subprocess if an AppDomain conflict is already present.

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
