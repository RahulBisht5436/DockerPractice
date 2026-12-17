# Week 08 Interview Questions - CI/CD and Capstone

---

## Level 1 - Junior and mid-level

### Q1. What is the difference between a tag and a digest?

**Short answer**: A tag is a mutable pointer - anybody with push access can move it. A digest is the
SHA-256 of the manifest, so it names specific bytes and cannot be re-pointed.

**Deeper explanation**: `app:1.0.0` is a label on a shelf; `app@sha256:83b7…` is a serial number
stamped into the metal. Measured in exercise 4: re-point the `1.0.0` tag at a different image, run
`docker compose up -d` with no change to any file, and a tag-based deployment silently runs the new
image while a digest-based one does not.

**Follow-ups**: "So are tags useless?" (No - they are how humans decide *what* to deploy. The
pipeline resolves a tag to a digest once, and the digest is what actually gets deployed.)

---

### Q2. Why should a pull request build, test and scan an image but never push it?

**Short answer**: Pushing from a pull request means anyone who can open one can put a layer into
your registry, which something downstream might pull.

**Deeper explanation**: The artifact a PR produces is the *verdict*, not the image. On `main` the
same workflow runs with the push enabled and the thing pushed has a reviewed commit behind it. This
is also why pushes should be gated on branch, not on whether the build succeeded.

**Follow-ups**: "How do you test the image then?" (Build with `load: true`, run the tests against
the loaded image, and push only afterwards. That ordering matters on `main` too: push-then-test
leaves an untested image pullable for the length of the test run.)

---

### Q3. What does a Dockerfile linter catch, and what does it miss?

**Short answer**: It checks Dockerfile style - unpinned bases, `:latest`, shell-form `CMD`,
unpinned package installs. It does not check identity, secrets, or what ends up in the image.

**Deeper explanation**: Measured in exercise 1 on a deliberately bad file: nine findings, and
**none** of them were the three worst problems. No `USER` was missed because DL3002 matches an
explicit `USER root` and the absence of a line is textually unremarkable. `ENV NPM_TOKEN=…` was
missed because hadolint has no secret detection. `COPY . .` was missed because whether it is
dangerous depends on `.dockerignore`, which the linter never reads.

**Follow-ups**: "So why have it?" (It is the cheapest gate and it catches a real class of problem
instantly. The lesson is that four narrow gates beat one gate you over-trust.)

---

### Q4. Why does a smoke test run against the built image rather than the source tree?

**Short answer**: Because the properties that matter most - which user the process runs as, what is
in the image, what PID 1 is - do not exist in the source.

**Deeper explanation**: There is no file whose contents are "this will run as uid 1000"; that is
the product of `USER`, any `user:` in Compose and the entrypoint. In exercise 1, removing
`USER node` made one check fail and left **every functional check green**. Hardening is about what
a process cannot do, so a hardening regression is invisible to feature tests by definition.

**Follow-ups**: "How do you check PID 1?" (`/proc/1/cmdline`. Not `/proc/1/comm`, which returns
`MainThread` for Node because V8 renames the main thread - an assertion against it would pass for a
shell-wrapped entrypoint too.)

---

### Q5. What does `cosign sign` add to a registry?

**Short answer**: A separate small artifact, pushed under a tag derived from the digest:
`sha256-<digest>.sig`. The image itself is not modified.

**Deeper explanation**: It cannot be modified - signing an image that changed its own digest would
invalidate the signature immediately. That naming convention is the whole lookup mechanism: a
verifier resolves the reference to a digest and then looks for a signature at the matching address.

**Follow-ups**: "What happens to the signature if someone re-pushes to the tag?" (Nothing - it is
still there under the old digest. The *tag* now resolves elsewhere, so a tag-based verification
looks at a different address and finds nothing.)

---

### Q6. Why does a CI build take longer than the same build on your laptop?

**Short answer**: The runner starts empty every time. There is no image store and no build cache,
so even a well-configured cache means fetching layers over the network rather than reading them
from disk.

**Deeper explanation**: Measured: 18.4 s cold, 7.3 s with a registry cache, 3.1 s on a laptop with
nothing pruned. The registry cache is 2.4x slower than a local one, and that gap is structural. It
is worth being able to say so when someone asks why CI is not as fast as their machine.

**Follow-ups**: "What part can the cache never help with?" (The base image pull. `FROM` is an input
to your build, not one of your build steps, so `--cache-from` does not cover it.)

---

## Level 2 - Senior

### Q7. How would you decide whether a registry build cache is worth configuring?

**Short answer**: Measure the saving, measure the export cost, and estimate the hit rate. It is
worth it when hit rate x saving exceeds the export cost paid on every build.

**Deeper explanation**: Each term is measurable in under ten minutes. Here: saving 11.1 s with no
source change, 8.6 s after a source change, 5.9 s after a lockfile change; cost 1.0 s per build,
about 13%. Clearly worth it. It comes out the other way when a badly ordered Dockerfile
(`COPY . .` before installing) makes nothing reusable, when consecutive CI runs are on unrelated
branches with different lockfiles, or when the build is eleven seconds of a twenty-minute job.

**Follow-ups**: "Should you use `mode=max`?" (Measure it. Here it cached the same eight steps, was
1.2 s slower and 1.5 MB larger - a pure loss, because the only thing the build stage produces is
copied into the final image and is therefore already in the `min` cache. `mode=max` pays off when a
stage does expensive work whose output is discarded.)

---

### Q8. Why does the digest change when you rebuild an unchanged commit?

**Short answer**: The *index* digest changes; the *image manifest* digest does not. The index points
at the provenance attestation as well as the image, and provenance records build metadata including
the time.

**Deeper explanation**: Measured in exercise 1 across three pushes. Identical source produced a
byte-identical image manifest `12e5613f…` twice, and two different index digests. The practical
consequence: a release process that detects content changes by comparing index digests re-deploys
on every CI run, forever.

**Follow-ups**: "Which should you deploy by?" (Either - both are immutable and both defeat a
re-pointed tag. Just know which one your tooling is printing when you compare two of them.)

---

### Q9. Provenance or an SBOM - which answers "are we exposed to the new Node CVE?"

**Short answer**: Provenance. The SBOM of a `node:` image does not contain Node.js.

**Deeper explanation**: Trivy and Syft both find packages by asking package managers what they
installed. Official `node` images unpack a release tarball into `/usr/local` instead of installing
through `apk`, so no package database knows the runtime is there and no analyser lists it - the
component with the longest CVE history in the image is the one the inventory omits.
`--provenance=mode=max` records `pkg:docker/node@24-alpine` with its digest under
`buildDefinition.resolvedDependencies`, which answers the question directly and was written by the
builder rather than inferred afterwards.

**Follow-ups**: "So are SBOMs worthless?" (No. Week 07 measured identical scan results from an SBOM
134 times smaller than the image, which is what makes "which of our 300 releases shipped this
package?" a one-minute loop instead of a day. The caveat is that every blind spot in the generator
is frozen into the artifact permanently.)

---

### Q10. Walk through exactly how verification fails against a tampered image.

**Short answer**: It reports **"no signatures found"**, exit 10 - not "signature invalid". Nothing
cryptographic is broken.

**Deeper explanation**: cosign resolves the tag to a digest and looks for `sha256-<digest>.sig`.
After the attacker pushes to the same tag, the tag resolves to a new digest, so cosign looks at a
different address and finds nothing. Verification fails by absence. Verifying by the original
digest still exits 0, and that digest still serves the original image.

**Follow-ups**: "How does that change how you write the gate?" (A gate phrased as "must not report
an invalid signature" is looking for a message that never appears in a real attack. The only safe
formulation is that cosign must exit 0. Note also that exit 10 is deliberately distinct from exit 1,
so you can tell "unsigned" from "could not reach the registry" - treating them alike means your
verification step passes during an outage.)

---

### Q11. What does a keyless signature prove, and what does it not?

**Short answer**: That a particular workflow in a particular repository signed that digest at a
particular time. Nothing about whether the image is any good.

**Deeper explanation**: `cosign verify --certificate-identity-regexp … --certificate-oidc-issuer …`
checks that the signature is valid for the digest, the certificate chains to Fulcio, its SAN
matches the pattern, the issuer is the one named, and a Rekor entry places the signature inside the
certificate's ten-minute validity window. It does not assert that the source commit was reviewed,
that the workflow file itself was not tampered with, or that the image is free of vulnerabilities.

**Follow-ups**: "What is the most common way to get this wrong?"
(`--certificate-identity-regexp '.*'`, which accepts a signature from any GitHub workflow on earth,
including one in the attacker's own repository. The issuer flag alone is close to meaningless.)

---

### Q12. Justify a `permissions:` block in a GitHub Actions workflow.

**Short answer**: `contents: read` for checkout, `packages: write` to push to GHCR, `id-token:
write` for keyless signing - and nothing else.

**Deeper explanation**: At workflow level, `permissions:` **replaces** the repository default rather
than adding to it, which is the behaviour you want. `id-token: write` deserves the most care: it
lets any step in the job mint an OIDC token identifying the repository, and that is the credential
a cloud provider will trade for real access. Grant it on the signing job alone if the jobs can be
split.

**Follow-ups**: "What else belongs at workflow level?" (`concurrency` with
`cancel-in-progress: true`, so a push does not race its own predecessor into the registry.)

---

### Q13. Your rollback succeeded and the service is broken. What happened?

**Short answer**: The rollback restored the image but not the database. The old code is querying a
schema the new version's migration already changed.

**Deeper explanation**: Measured in exercise 4. After rolling back, `/health`, `/ready` and `/` all
returned 200 while `/jobs` returned 500 with Postgres error `42703, column "text" does not exist`.
Liveness touches nothing; readiness checks that the database is *reachable*, and it is perfectly
healthy - it is the schema that is wrong, and a connectivity probe has no opinion about schemas. So
the container is healthy by every definition the orchestrator has, forever, and the first signal is
a user or an error-rate alert.

**Follow-ups**: "What is the rule?" (A migration must be compatible with the version before it and
the version after it. A rename satisfies neither, so it is not one deployment - it is four:
add the column, dual-write and backfill, switch reads, and drop the old column in a later release,
accepting that this creates a rollback boundary.)

---

### Q14. How long does a rollback take, and how many requests does it drop?

**Short answer**: On this stack, 10.5 seconds and about 1% of requests - and if you cannot quote a
number for your own stack, you have not tested the operation you rely on most.

**Deeper explanation**: Most of those ten seconds are not downtime; the migration job re-runs and
health checks are waited on while the old container still serves. The dropped requests are in the
container swap, which with one container and no load balancer cannot be made to overlap. That is
worth saying plainly before someone spends a week trying to make Compose do zero-downtime
deployment: zero downtime is a property of having two places to send a request.

**Follow-ups**: "What would make the real number worse?" (A cold host that has to pull the image, a
slower migration, a longer `start_period`, and real traffic.)

---

## Level 3 - Staff and architect

### Q15. Design a pipeline for a team of thirty across twelve services. What is shared and what is not?

**Short answer**: Share the gates as versioned reusable workflows; let each service own its
Dockerfile, its thresholds and its deploy. Never share the exception list.

**Deeper explanation**: The gates - lint, build, test, scan, push, sign - are identical work and
belong in one place, called with inputs. What must stay local: the `.hadolint.yaml` severity
overrides (a service with no base image control needs different rules), the scan threshold, and
above all `.trivyignore.yaml`. A shared ignore file is a global mute button that one team presses
and eleven inherit, and the reasoning behind a suppression is service-specific by nature.

Three things to decide deliberately:

- **Cache backend per service, not globally.** The measurement differs; a service whose build is
  already short pays the export cost for nothing.
- **A shared base image, rebuilt on a schedule.** Week 07 measured a base bump removing 42 of 64
  findings. Twelve teams each tracking `node:*-alpine` independently is twelve chances to forget.
- **One release format.** All twelve deploy by digest, recorded in one place. The moment one
  service deploys by tag, "what is running in production?" needs twelve different answers.

**Follow-ups**: "Where does this go wrong first?" (The reusable workflow accumulates `if:` branches
until nobody can predict what it does for their service. Version it and let services pin, rather
than making it configurable enough for everyone.)

---

### Q16. How do you keep deployed images from rotting after they pass the scan gate?

**Short answer**: Scan deployed digests on a schedule, not just at build time. The image does not
change; the vulnerability database does.

**Deeper explanation**: A build-time gate answers "was this clean when we built it?" An image clean
six weeks ago may be the single most exposed thing you run today, and nothing in the pipeline will
ever mention it again. You need an inventory of deployed digests, a nightly scan of that inventory,
and a rebuild path that does not require a code change. Week 07's result makes the case: bumping
the base image removed 42 of 64 findings, with no application change at all - nobody wrote
vulnerable code, the image simply stopped being rebuilt.

**Follow-ups**: "Scan the images or the SBOMs?" (SBOMs, for the sweep - 134 times smaller, same
counts, and they still work for images deleted from the registry. Then scan the image for anything
the SBOM cannot see, which per Q9 includes the language runtime.)

---

### Q17. A vendor says their image is signed and SLSA Level 3. What have you actually been told?

**Short answer**: That a build system they control produced it and said so. Nothing about the code
in it, the review process behind it, or its vulnerabilities.

**Deeper explanation**: Signing is an attestation of origin. SLSA levels describe the *build
system's* properties - isolation, non-falsifiable provenance - not the artifact's quality. A
compromised dependency, an unreviewed commit, or a vulnerable base image produce a perfectly valid
Level 3 signed artifact. The questions that extract real information are: what identity signs it,
and can I pin that identity? Is provenance `mode=max`, so I can see the base image digest? What is
your rebuild cadence when a base image CVE lands? What is in your ignore file and who reviews it?

**Follow-ups**: "What do you do with the answers?" (Pin the identity in your own verification, and
re-scan their digests yourself on a schedule. Verification you run is worth more than a claim they
make.)

---

### Q18. Write a rubric for "production ready" that someone else could check without you.

**Short answer**: Every row is checkable by a command against the running system. If a row cannot
be checked automatically, it is written too vaguely to be a requirement.

**Deeper explanation**: The capstone's eight rows are one per week, and the discipline is in the
checker rather than the list. Three rules learned by getting it wrong:

1. **Read the running system, never the source.** A check that greps the YAML it is verifying will
   pass a stack whose configuration failed to apply.
2. **Break every row.** Three of eight checks were wrong on the first attempt, all failing closed.
   The natural response to a red row on a stack you believe is correct is to loosen the check until
   it goes green, and two of those three would have gone green under a loosening that destroyed
   their value. The tell on the worst one was that the failure message was identical with and
   without the fault.
3. **A skipped row is a failed row.** Give the fast mode a non-zero exit, or someone will enable it
   in CI.

**Follow-ups**: "Give an example of a check that looks right and is not."
(`[ -z "$(docker compose port db 5432)" ]`. It prints `:0` when there is no mapping, so the test is
true for every service, published or not. Read `.HostConfig.PortBindings` instead; `{}` is
unambiguous.)

---

### Q19. What would you deliberately not do, and how do you defend that in a review?

**Short answer**: Name the thing, name what it would cost, name what you are accepting instead, and
write it down next to the code.

**Deeper explanation**: Four from this capstone, each with its number:

- **No zero-downtime deployment.** Measured: 10.5 s rollback, ~1% of requests. Closing that needs a
  second replica and a draining proxy. Accepted: a stated error budget on deploys.
- **No multi-arch build.** One amd64 host; emulated arm64 adds minutes per CI run for a platform
  nobody runs.
- **`apk` not removed from the image.** Removing npm was worth 22 HIGH findings; removing `apk` is
  worth none, costs debuggability, and does not close the hole people imagine - a read-only rootfs
  already makes `apk add` fail, and an attacker who can execute code can fetch a binary without a
  package manager.
- **No keyless signing locally.** It needs a CI OIDC token. This is the genuinely weak link and it
  is written down as one rather than glossed.

**Follow-ups**: "What makes this different from just not doing the work?" (A decision has a
measurement, an accepted consequence and a place where it is recorded. The capstone's checker
reports `note: apk is still present` in the *passing* line, so the gap is visible to anyone reading
the output rather than buried in a document.)

---

### Q20. One lesson from eight weeks that changes how you work. What is it?

**Short answer**: Measure before you claim. Most container folklore is an empirical statement, and
almost none of it has been checked on the project repeating it.

**Deeper explanation**: Things this course measured and found false or misleading on this codebase:
`--ignore-unfixed` would cut the noise (it changed nothing - no finding was unfixable); smaller
images are safer (the 48 MB image had 64 findings, the 64 MB one had none); a multi-stage build
removes the package manager (it does not - the base image installs npm); `mode=max` is the better
cache setting (same hits, slower, larger); a rollback is instant (10.5 s and 1% errors); a green
health check means the service works (it returned 200 throughout a completely broken rollback).

Each of those took one command and under ten minutes.

**Follow-ups**: "What is the second lesson?" (A control nobody re-checks is a control you used to
have. Hardening decays during incidents, in commits that were urgent at the time, which is why the
capstone's deliverable is a script and not a document.)
