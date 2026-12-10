# TenantBrief: how to read a finding

**Synthetic example · No tenant sign-in or installation required.** The example below is illustrative, not a generated assessment or proof that a customer control passed or failed.

## One finding, source evidence kept separate

**Illustrative finding:** Privileged role protection coverage needs review.

| Source | Illustrative result | Evidence retained |
| --- | --- | --- |
| Assessment A | Failed | An in-scope administrative assignment lacks the expected protection. |
| Assessment B | Passed | Its equivalent check reports protection in the same declared scope. |

The source disagreement stays visible for reviewers. TenantBrief groups controls only when their intent and scope are equivalent. A related check about **how access was provisioned** belongs beside the finding, not inside its verdict. Report consumers can trace results back to the individual source observations in HTML, JSON, and CSV.

Do not convert the example into a blanket remediation. In particular, evaluate emergency-access accounts separately from routine privileged access.

[Project README](../README.en.md) · [GitHub Releases](https://github.com/canercetinkaya/TenantBrief/releases)
