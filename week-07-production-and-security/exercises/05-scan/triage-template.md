# Vulnerability triage - IMAGE:TAG@sha256:...

- **Scanned on**: YYYY-MM-DD, with Trivy VERSION (database updated YYYY-MM-DD)
- **Scope**: CRITICAL and HIGH findings
- **SBOM**: `sbom/IMAGE.cdx.json` (CycloneDX), N components

## Summary

| Decision | Count |
| --- | --- |
| Fix now | |
| Accept, with reason and expiry | |
| Not reachable | |

## Findings

One row per finding. "Where" is the package path inside the image; "reachable" means the running
application can execute the vulnerable code. Every row needs a decision and a reason a reviewer could
check.

| ID | Package and version | Fixed in | Where (path) | Reachable? | Decision | Reason | Owner | Review by |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| CVE-... | | | | | Fix / Accept / Not reachable | | | |

## Ignore file

Accepted and not-reachable findings go into `.trivyignore.yaml` with the same reason and an
`expired_at` date, so that each one comes back for review instead of being suppressed forever.
