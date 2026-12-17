# Vulnerability triage - week06-node:before@sha256:be28dd52702829efc62cace5cfec115da756b81aaa8e012c9b6edc3eb446c3e9

- **Scanned on**: 2026-12-17, with Trivy 0.77.0 (database downloaded the same day)
- **Scope**: CRITICAL and HIGH findings, 64 of them
- **SBOM**: `sbom/week07-jobs.cdx.json` is the SBOM for the *hardened* image; this note covers
  Week 06's unhardened build, which is the one with findings to triage.

This is the image Week 06 started from: a single-stage build on `node:22-alpine` that ships the npm
CLI into the runtime layer. It was chosen for this exercise because it has the most findings of the
four images scanned, and because its findings split cleanly into two groups with two different
answers.

## Summary

| Decision | Findings |
| --- | --- |
| Fix now | 64 |
| Accept, with reason and expiry | 0 |
| Not reachable - suppressed until the fix ships | 5 entries (4 applied, 1 deliberately expired) |

Nothing here is a permanent accept. Both groups have a real fix that is cheap, so suppressing them
forever would be choosing paperwork over a one-line change. The five suppressions exist to keep the
pipeline readable *while* the rebuild is scheduled, and they expire on 2027-03-31.

## Findings

Rolled up per package rather than per CVE. Every CVE in npm's bundled `tar` has the same location,
the same reachability answer and the same fix, so twenty-two rows saying the same thing would hide
the decision rather than document it. The per-CVE detail is in the scan output; the decision is
per-package.

### Group 1 - Alpine OS packages (27 findings, 1 unique CRITICAL)

| Package | Installed | Fixed in | Where | Reachable? | Decision | Reason |
| --- | --- | --- | --- | --- | --- | --- |
| libcrypto3 | 3.3.3-r0 | 3.3.7-r2 | OS (apk) | Yes | Fix | Node links OpenSSL for every TLS connection the app makes, including the ones to Postgres and Redis. CVE-2026-31789 is CRITICAL. |
| libssl3 | 3.3.3-r0 | 3.3.7-r2 | OS (apk) | Yes | Fix | Same library, same reachability. |
| musl | 1.2.5-r9 | 1.2.5-r12 | OS (apk) | Yes | Fix | The libc every process in the image is linked against. |
| musl-utils | 1.2.5-r9 | 1.2.5-r12 | OS (apk) | Yes | Fix | Ships with musl; same upgrade. |
| zlib | 1.3.1-r2 | 1.3.2-r1 | OS (apk) | Yes | Fix | Node's `zlib` module and HTTP content-encoding both reach it. |
| busybox | 1.37.0-r12 | 1.37.0-r15 | OS (apk) | No | Fix | Nothing shells out at runtime, but it upgrades with the base image for free. |
| busybox-binsh | 1.37.0-r12 | 1.37.0-r15 | OS (apk) | No | Fix | As above. |
| ssl_client | 1.37.0-r12 | 1.37.0-r15 | OS (apk) | No | Fix | As above. |

**The fix**: rebuild on the current `node:24-alpine` digest. The evidence that this works is in the
same scan run: `week06-node:alpine` is the same application on
`node:24-alpine@sha256:c20202e3...`, and it reports **zero** OS findings. All 27 disappear from one
line of the Dockerfile. These packages are not vulnerable because of anything this project wrote;
they are vulnerable because `node:20.18-alpine` stopped getting rebuilt.

**Owner**: whoever owns the Dockerfile. **Review by**: the next scheduled base-image bump.

### Group 2 - npm's own bundled dependencies (37 findings, 1 unique CRITICAL)

Every one of these lives under `usr/local/lib/node_modules/npm/node_modules/`. They are npm's
dependencies, not the application's - they arrive because the base image ships the npm CLI and this
Dockerfile never removes it.

| Package | Installed | Fixed in | Where | Reachable? | Decision | Reason |
| --- | --- | --- | --- | --- | --- | --- |
| tar | 6.2.1 | 8.0.2 | npm CLI | No | Fix | npm uses it to extract package tarballs. The runtime container installs nothing, so no archive is ever extracted. Includes CVE-2026-59873, CRITICAL. |
| cross-spawn | 7.0.3 | 7.1.1 | npm CLI | No | Fix | npm uses it to run lifecycle scripts. The entrypoint is `node src/server.js`; nothing spawns. Includes CVE-2026-137199, CRITICAL. |
| brace-expansion | 2.0.1 | 2.1.6 | npm CLI | No | Fix | Glob pattern expansion inside npm's file matching. |
| minimatch | 9.0.5 | 9.0.7 | npm CLI | No | Fix | Same code path as brace-expansion. |
| glob | 10.4.2 | 10.5.0 | npm CLI | No | Fix | Same code path. |
| ip-address | 9.0.5 | 10.3.1 | npm CLI | No | Fix | Used by npm's proxy handling. No registry traffic at runtime. |
| pacote | 18.0.6 | 21.5.1 | npm CLI | No | Fix | npm's package fetcher. |
| sigstore | 2.3.1 | 4.1.1 | npm CLI | No | Fix | npm's provenance verification. |

**The fix**: delete npm from the runtime stage. Note that a multi-stage build is *not* enough on its
own - `week06-node:alpine` is multi-stage and still carries npm, because the `node:*-alpine` base
image installs it. Its 22 HIGH findings are all in npm's bundled `tar`, and upgrading npm does not
help either: it ships npm 11.21.3, which bundles `tar 7.5.22`, which has those 22 advisories.
`week07-jobs:1.0` adds one line to the runtime stage and reports nothing:

```dockerfile
RUN rm -rf /usr/local/lib/node_modules /usr/local/bin/npm /usr/local/bin/npx \
           /usr/local/bin/corepack /usr/local/bin/yarn /usr/local/bin/yarnpkg /opt/yarn-*
```

Note that "not reachable" is doing less work here than it looks. The vulnerable code is genuinely
unreachable *today*, under the current entrypoint, with a read-only root filesystem. It becomes
reachable the moment somebody adds a `postinstall` step, debugs with `docker exec ... npm ls`, or
drops the `read_only` flag. Unreachable-by-configuration is a weaker guarantee than not-present.

**Owner**: whoever owns the Dockerfile. **Review by**: 2027-03-31, the expiry on the ignore entries.

## Ignore file

`.trivyignore.yaml` carries five entries, each scoped with `paths` to the exact package that was
triaged so a suppression for npm's `tar` cannot silence an application copy of `tar` added later.

Four of them apply, and the scan drops from `CRITICAL=4 HIGH=60` to `CRITICAL=2 HIGH=58`. The fifth,
`CVE-2026-9496`, carries `expired_at: 2026-06-30` and is still reported - which is the entire point
of the field. A suppression that outlives the reasoning behind it is worse than no suppression,
because it is invisible.

The gate still exits 1 with the ignore file in place, and that is the correct outcome. Twenty-seven
OS findings remain, they are all genuinely reachable, and no amount of YAML changes that. The change
that turns the gate green is a current base image: the same scan against `week07-jobs:1.0`, with no
ignore file at all, exits 0.
