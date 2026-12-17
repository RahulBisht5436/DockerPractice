# Week 08 Resources - CI/CD and Capstone

## Videos

Supply-chain tooling moves faster than anything else in this course. Where a talk is more than a
year old, take the *model* from it and check every flag against the current documentation - cosign
in particular has changed its defaults more than once.

### 1. Docker Build Cache in CI - Docker / BuildKit maintainers
- **Find it**: https://www.youtube.com/results?search_query=buildkit+cache+github+actions+cache-from+cache-to
- **Level**: Intermediate
- **Why**: Watch before exercise 2. The backends (`registry`, `gha`, `local`, `inline`) and the
  `mode=min` / `mode=max` distinction are much easier to hold onto after seeing someone configure
  them once.
- **One thing to carry with you**: every demo you will find shows the cache helping. Exercise 2
  measures the case where `mode=max` helps by exactly nothing.

### 2. Sigstore and keyless signing - Sigstore maintainers
- **Find it**: https://www.youtube.com/results?search_query=sigstore+cosign+keyless+signing+fulcio+rekor
- **Level**: Intermediate
- **Why**: Fulcio, Rekor and the ephemeral-key exchange are hard to follow from prose and obvious
  from one diagram with someone talking over it. Watch before exercise 3, part D.

### 3. SLSA and build provenance - OpenSSF
- **Find it**: https://www.youtube.com/results?search_query=SLSA+provenance+supply+chain+levels
- **Level**: Intermediate
- **Why**: Explains what claim a provenance attestation makes and, more usefully, which claims it
  does not. The SLSA levels are a good antidote to "we signed it, so we are secure".

### 4. Database migrations and zero-downtime deploys
- **Find it**: https://www.youtube.com/results?search_query=expand+contract+database+migration+zero+downtime
- **Level**: Intermediate
- **Why**: Exercise 4 breaks a rollback with a column rename. The expand/contract pattern is the
  fix, and it is worth seeing someone walk through the four deployments.

Search links rather than video IDs, deliberately: a dead link is worse than a search that finds the
current version of the talk.

## Official documentation (read these properly)

| Topic | Link |
| --- | --- |
| GitHub Actions workflow syntax | https://docs.github.com/actions/reference/workflow-syntax-for-github-actions |
| `permissions:` and the default `GITHUB_TOKEN` scopes | https://docs.github.com/actions/security-for-github-actions/security-guides/automatic-token-authentication |
| OIDC hardening in Actions (what `id-token: write` grants) | https://docs.github.com/actions/deployment/security-hardening-your-deployments/about-security-hardening-with-openid-connect |
| `docker/build-push-action` | https://github.com/docker/build-push-action |
| `docker/metadata-action` (tag derivation) | https://github.com/docker/metadata-action |
| BuildKit cache backends | https://docs.docker.com/build/cache/backends/ |
| BuildKit attestations (SBOM and provenance) | https://docs.docker.com/build/metadata/attestations/ |
| SLSA provenance definitions as BuildKit emits them | https://github.com/moby/buildkit/blob/master/docs/attestations/slsa-definitions.md |
| cosign | https://docs.sigstore.dev/cosign/signing/overview/ |
| Keyless signing and certificate identities | https://docs.sigstore.dev/cosign/signing/overview/#keyless-signing |
| Trivy CI integration and exit codes | https://trivy.dev/latest/docs/configuration/reporting/ |
| hadolint rules | https://github.com/hadolint/hadolint#rules |
| GHCR (GitHub Container Registry) | https://docs.github.com/packages/working-with-a-github-packages-registry/working-with-the-container-registry |
| `registry:3` (the local registry) | https://distribution.github.io/distribution/ |

## Specifications worth knowing exist

You will not read these end to end. Knowing which one answers a question saves an afternoon.

| Spec | Answers |
| --- | --- |
| [OCI Image Specification](https://github.com/opencontainers/image-spec) | What a manifest, an index and a digest actually are - including why the attestation manifest has platform `unknown/unknown` |
| [OCI Distribution Specification](https://github.com/opencontainers/distribution-spec) | What a registry must implement; the `/v2/<name>/manifests/<ref>` API this week reads directly |
| [SLSA](https://slsa.dev/) | The levels, and what each one requires of a build system |
| [in-toto attestation framework](https://github.com/in-toto/attestation) | The envelope format every attestation in this week is wrapped in |
| [SPDX](https://spdx.dev/) and [CycloneDX](https://cyclonedx.org/) | The two SBOM formats. BuildKit emits SPDX; Trivy emitted CycloneDX in Week 07. A pipeline consuming SBOMs must handle both |
| [Rekor](https://docs.sigstore.dev/logging/overview/) | What goes into the transparency log, and what is therefore public |

## Tools used this week

| Tool | Version here | Notes |
| --- | --- | --- |
| hadolint | v2.14.0 | Run as `hadolint/hadolint:v2.14.0-alpine`; reads `/.hadolint.yaml` |
| Trivy | 0.77.0 | Scans a `docker save` tarball, so it needs no Docker socket |
| cosign | v2.6.1 | `gcr.io/projectsigstore/cosign`; the container runs as uid 65532 |
| buildx | v0.30.1 | `docker-container` driver required for attestations |
| registry | `registry:3` | Plain HTTP on `127.0.0.1:5000`; insecure-by-default to the Docker CLI |

## Things worth reading rather than watching

- **"Reproducible Builds"** (https://reproducible-builds.org/) - the broader discipline behind this
  week's result that an image manifest digest is reproducible while the index digest is not.
- **The `docker/metadata-action` README** - specifically the tag-derivation table. Most hand-written
  tagging logic in CI is a worse version of what that action already does.
- **Postgres `ALTER TABLE` documentation** on which operations take which locks - the other half of
  why expand/contract exists, and the reason an "instant" migration can take a production database
  down for minutes.

## Where this course goes next

This is the last week, so the honest list of what it deliberately did not cover:

| Topic | Why it was left out | Where to go |
| --- | --- | --- |
| Kubernetes | A different course. Everything here transfers - images, digests, signatures, probes, limits - but the orchestration model does not | The Kubernetes docs' "Concepts" section, read after this course rather than before |
| Multi-arch builds in anger | Week 06 covered the mechanics; CI emulation cost is the real topic | `docker/setup-qemu-action`, and native arm64 runners |
| Admission control | Verifying signatures at deploy time, not just in CI | Sigstore policy-controller, Kyverno |
| Rootless and userns-remap in production | Week 07 covered what they change; running them is an operations project | The Docker rootless documentation |
| Secret management systems | Week 07 delivered a secret as a file; where the file comes from is the next question | Vault, cloud KMS, SOPS |
| Observability beyond `docker stats` | Metrics, traces and log aggregation are a course of their own | OpenTelemetry, Prometheus |
