# Exercise 1 - Explanation

## The full run

```
== A. the lint gate ==
  Dockerfile.messy:
    -:7 DL3007 error: Using latest is prone to errors if the image will ever update. Pin the version explicitly to a release tag
    -:9 DL3009 info: Delete the apt lists (/var/lib/apt/lists) after installing something
    -:10 DL3059 warning: Multiple consecutive `RUN` instructions. Consider consolidation.
    -:10 DL3008 warning: Pin versions in apt get install. Instead of `apt-get install <package>` use `apt-get install <package>=<version>`
    -:10 DL3015 info: Avoid additional packages by specifying `--no-install-recommends`
    -:11 DL3008 warning: Pin versions in apt get install. Instead of `apt-get install <package>` use `apt-get install <package>=<version>`
    -:11 DL3015 info: Avoid additional packages by specifying `--no-install-recommends`
    -:11 DL3059 warning: Multiple consecutive `RUN` instructions. Consider consolidation.
    -:23 DL3025 warning: Use arguments JSON notation for CMD and ENTRYPOINT arguments
    exit code: 1
  what the configuration changed (same file, no --config):
    -:7 DL3007 warning: Using latest is prone to errors if the image will ever update. Pin the version explicitly to a release tag
  the real Dockerfile (week07-jobs):
    exit code: 0
  what is in the file, against what the linter said about it:
    problem                                        in file    findings
    no USER instruction, so the image runs as root 0 USER lines 0
    a registry token baked into ENV                1 line     0
    COPY . . with no .dockerignore in the context  present    0

== B. the test gate ==
  against the real image:
    == smoke test: week08-jobs:ci ==
      ok    GET /health                                    200
      ok    GET /ready                                     200
      ok    GET /ready says postgres is ok                 ok
      ok    GET /ready says redis is ok                    ok
      ok    POST /jobs returns an id                       yes
      ok    the worker processed the job                   done
      ok    the API does not run as root                   yes
      ok    no package manager in the image                yes
      ok    PID 1 is node, not a shell                     node
      ---
      9 passed, 0 failed
    exit code: 0, took 41 s
  against an image with USER node reverted:
      FAIL  the API does not run as root                   expected yes, got no
      8 passed, 1 failed
    exit code: 1

== C. the scan gate ==
  week08-jobs:ci           (no flags)     none                     exit 0
  week08-jobs:ci           --ignore-unfixed none                     exit 0
  week06-node:before       (no flags)     CRITICAL=4 HIGH=60       exit 1
  week06-node:before       --ignore-unfixed CRITICAL=4 HIGH=60       exit 1

== D. the push gate ==
  pushed as sha-59098ce
    index:                 sha256:0616b57fdc681edfc3752b0755ea806f66aa409af1c7ab723d8be78f347e2170
    image manifest:        sha256:12e5613fed7be85026cc9dcd9328c55fe55553a24875f0627542e40b204fae97
    attestation manifest:  sha256:ec52e39978256324cf48192b2d2193604dd9cb51dabc38a08f0e8b11775a7cc7
  rebuilt with no source change (compared with the first push)
    index:                 sha256:0ca496135b3c03f0fad1bf8c6a400a8db5d391174d066ccf74b52e897586ce83   DIFFERENT
    image manifest:        sha256:12e5613fed7be85026cc9dcd9328c55fe55553a24875f0627542e40b204fae97
    attestation manifest:  sha256:5a037de803b97b5b125f0db795791d0e9225ebc1395e1c0712c66d1f8dc606ad   DIFFERENT
  rebuilt after changing src/message.js
    index:                 sha256:0ba288b028603ed0d1df642a9f678fa0addc7a242919be0e1e0b03c1da5f5bde   DIFFERENT
    image manifest:        sha256:812c73871345b24fa5f2aee4b3bf438df1900c9c31e5daad7ba1bb7f1b206665   DIFFERENT
    attestation manifest:  sha256:e041a6d4b25bec769ff0b5c0988a0af1f82ae8153e856764f74d8941e8ea7311   DIFFERENT
  what the registry holds:
    {"name":"jobs","tags":["rebuild-changed","rebuild-unchanged","sha-59098ce"]}
```

hadolint v2.14.0, Trivy 0.77.0, Docker Engine 29.1.3, buildx v0.30.1. Run on 2026-12-17.

## Part A - the lint gate, and the three things it did not say

Nine findings on a 23-line file, exit 1. The gate works. Now read the second half of the output,
which is the part worth the exercise:

| Problem in `Dockerfile.messy` | Present | hadolint findings |
| --- | --- | --- |
| No `USER` instruction, so the container runs as root | 0 `USER` lines | **0** |
| A registry token baked into `ENV` | 1 line | **0** |
| `COPY . .` pulling the whole context into the image | 1 line | **0** |

The three worst things in that file are the three hadolint did not mention. It reported `apt-get`
version pinning twice and consecutive `RUN` instructions twice.

**Why no finding for the missing `USER`?** DL3002 is "last `USER` should not be root", and it fires
on an explicit `USER root`. A file with no `USER` at all does not match the rule, even though the
outcome is identical. This is worth internalising as a general shape: lint rules match *text*, and
the absence of a line is textually unremarkable. I raised DL3002 to an error in `.hadolint.yaml`
and it changed nothing here, which is exactly how I found this out.

**Why no finding for the token?** hadolint has no secret detection. `ENV NPM_TOKEN=npm_pretend…`
is a syntactically perfect instruction. Secrets in a build need a different tool entirely - gitleaks
or `trivy fs --scanners secret` on the repository, plus `trivy image --scanners secret` on the
result, because a token can enter the image from a file as easily as from an `ENV` line.

**Why no finding for `COPY . .`?** There is no rule for it, and there could not be a good one: the
instruction is correct in a well-configured context and disastrous in a careless one, and the
difference lives in `.dockerignore`, a file hadolint never reads. Worth noting the honest result
here - the application context *does* have a `.dockerignore`, so in this specific run `COPY . .`
is not actually copying `node_modules`. The point stands anyway, because nothing in the pipeline
verified that; it is true by luck of the repository layout.

So: **a Dockerfile linter checks Dockerfile style.** Not identity, not secrets, not what ends up in
the image. It is the cheapest gate in the pipeline and the one with the narrowest remit, and a
pipeline that stops at lint has checked almost nothing. Every one of those three gaps is caught
downstream here - the missing `USER` by the smoke test in part B, the token by a secret scanner,
the context by the image scan - which is the argument for having four gates rather than one good one.

### The configuration is read, and it matters

Same file, no `--config`:

```
-:7 DL3007 warning: Using latest is prone to errors
```

With the config, that same finding is an **error**. `.hadolint.yaml` lists DL3007 under
`override.error`, and `failure-threshold: warning` decides the exit code. Two separate dials:

- `override:` moves a rule's severity. Use it to say "in this repository, an unpinned base image is
  not a style preference."
- `failure-threshold:` sets where the build breaks. At `warning`, info-level findings (DL3009,
  DL3015) appear in the output and do not fail the gate.

Keeping informational findings visible but non-fatal is the setting that makes a lint gate
survivable. A gate that fails on everything gets `|| true` appended to it within a month, and then
it is worse than no gate, because the dashboard says it is green.

The real `Dockerfile` exits 0 under the same configuration. The gate distinguishes the two files,
which is the only thing that makes the green meaningful.

## Part B - the test gate, and why it runs against the image

Nine checks, 41 seconds including starting Postgres and Redis. Five are ordinary HTTP assertions.
The last three are the reason this gate exists:

```
ok    the API does not run as root                   yes
ok    no package manager in the image                yes
ok    PID 1 is node, not a shell                     node
```

None of those can be asserted against the source tree. There is no file in the repository whose
contents are "the process will run as uid 1000" - that is the product of the Dockerfile's `USER`,
any `user:` in Compose, and the entrypoint. The only way to know is to run the thing and ask it.

Reverting `USER node` proves the gate is live: one check goes red, eight stay green, exit 1.

```
FAIL  the API does not run as root                   expected yes, got no
8 passed, 1 failed
```

Note what did *not* fail. The application works perfectly as root - health, readiness, job
submission, the worker, all green. **A hardening regression is invisible to functional tests by
definition**, because hardening is about what the process cannot do, not what it does. If the smoke
test did not assert identity explicitly, that image ships.

Two details in `smoke-test.sh` that took a round of debugging:

```bash
check "PID 1 is node, not a shell" node \
  "$(compose exec -T api sh -c 'tr "\0" "\n" < /proc/1/cmdline | head -1 | xargs basename')"
```

The obvious implementation reads `/proc/1/comm`, which returns **`MainThread`** for a Node process -
V8 renames the main thread, and an assertion against `comm` would pass for a shell-wrapped
entrypoint too, i.e. it would pass always. `/proc/1/cmdline` is the real answer.

The stack also runs Postgres on a `tmpfs`, so every invocation starts with an empty database. A
smoke test that passes only on the second run because of leftover rows is a test of your filesystem.

## Part C - the scan gate

```
week08-jobs:ci      none                  exit 0
week06-node:before  CRITICAL=4 HIGH=60    exit 1
```

Both images, with and without `--ignore-unfixed`, give the same numbers. Week 07 exercise 5 measured
the same thing on a wider set: **not one of these 64 findings is unfixable.** The standard argument
for `--ignore-unfixed` - "most findings have no patch, so the gate is noise" - is a claim about your
images that you can check in one command, and on this application it is false.

So, should the gate use it? Against: it hides real exposure, and the counts above show there is
nothing to hide here. For: an unfixable finding is unactionable, and a gate that cannot be made green
by any action teaches people to bypass gates.

**Decide it by base image.** On a current, digest-pinned base - which is what the push gate should
be enforcing anyway - the unfixable set is small and the flag changes nothing, so run without it and
keep the whole picture. Reach for `--ignore-unfixed` only on an image you cannot rebase yet, and
pair it with a dated note saying when that stops being true. Set as a permanent default it quietly
converts "we have no vulnerabilities" into "we have no vulnerabilities anyone has fixed yet."

The gate runs with `--exit-code 1 --severity HIGH,CRITICAL` against a `docker save` tarball, so it
needs no access to the Docker socket - which matters in CI, where handing the scanner a socket hands
it root on the runner.

## Part D - what a digest actually identifies

The most useful result of the whole exercise:

| | index digest | image manifest | attestation |
| --- | --- | --- | --- |
| first push | `0616b57f…` | `12e5613f…` | `ec52e399…` |
| rebuilt, no source change | **different** | **same** | **different** |
| rebuilt after editing `src/message.js` | different | **different** | different |

Three pushes, and the thing people call "the digest" moved every time - including when nothing
changed. The *image manifest* digest is reproducible: identical source produced byte-identical
`12e5613f…`, then changed to `812c7387…` when one source file changed. That is the content address
behaving as advertised.

The index digest did not, because the index points at both the image and the **provenance
attestation**, and provenance records build metadata - timestamps and the builder's own identity -
which is different on every run by design. An index that contains a record of when the build
happened cannot be identical across builds that happened at different times.

This matters in practice. "Did the rebuild change anything?" answered by comparing index digests is
always *yes*, and a release process that treats that as a content change will re-deploy on every
CI run. Compare image manifest digests for that question. Deploy by whichever digest your tooling
resolves - exercise 3 and 4 show both are immutable references and both defeat a re-pointed tag -
but know which one you are reading.

### Why a pull request must not push

The registry listing is the argument:

```
{"name":"jobs","tags":["rebuild-changed","rebuild-unchanged","sha-59098ce"]}
```

Three tags from three builds of code that was never reviewed. Pushing from a pull request means any
contributor who can open a PR can put a layer into the registry that something downstream might pull.
A PR build should do everything except the push: build, test, scan, report. The artifact is the
*verdict*, not the image. On `main` the same workflow runs with the push step enabled, and the thing
that gets pushed has a reviewed commit behind it.

## Part E - the workflow, and its permissions block

[`build-test-scan-push.yml`](build-test-scan-push.yml) runs the same four gates. Three things in it
are deliberate.

**`permissions:` is declared at the workflow level**, which replaces the repository default wholesale
rather than adding to it:

```yaml
permissions:
  contents: read        # checkout
  packages: write       # push to ghcr.io
  id-token: write       # the OIDC token cosign keyless signing exchanges for a certificate
```

Every line has a step that needs it, and nothing else is granted. `id-token: write` is the one to be
careful with: it lets any step in the job mint an OIDC token identifying the repository, which is the
credential a cloud provider will trade for real access. It belongs on the job that signs, not on the
workflow, if you can split them.

**Tags come from `docker/metadata-action`**, derived from the ref and the SHA, not typed. A tag
someone writes by hand is a tag someone can write wrongly.

**The image is built once with `load: true`, tested, and only then pushed.** The alternative - push,
then test what you pushed - means the registry contains an untested image for the duration, and
something will pull it at exactly the wrong moment.

The workflow lives in `solutions/exercise-01/`, not `.github/workflows/`, so it does not run on this
repository.

## Common mistakes

| Mistake | Symptom | Fix |
| --- | --- | --- |
| Treating a Dockerfile linter as a security gate | Green lint on a file with a token in `ENV` and no `USER` | It checks style; add a secret scanner and an image test |
| Expecting DL3002 to catch a missing `USER` | Rule enabled, raised to error, still 0 findings | DL3002 matches an explicit `USER root`; absence is not a match |
| Failing the build on every hadolint finding | `|| true` appended to the step within a month | `failure-threshold: warning`, with `override.error` for the rules you mean |
| Asserting PID 1 with `/proc/1/comm` | Check passes for a shell-wrapped entrypoint too | Node renames its main thread to `MainThread`; read `/proc/1/cmdline` |
| Relying on functional tests to catch hardening regressions | Image runs fine as root, all feature tests green | Assert identity, package managers and PID 1 explicitly |
| A smoke test against a persistent database | Passes on the second run, fails on a clean machine | Put the test database on a `tmpfs` |
| `--ignore-unfixed` as a permanent default | "No vulnerabilities" that means "none anyone has fixed" | Measure it; here it changed nothing, so run without it |
| Comparing index digests to detect a content change | Every rebuild looks changed, re-deploys forever | Provenance embeds build time; compare image manifest digests |
| Pushing images from pull request builds | Unreviewed tags in the registry | Build, test and scan on PRs; push only on `main` and tags |
| Pushing before testing | An untested image is pullable for the length of the test | `load: true`, test, then push |
