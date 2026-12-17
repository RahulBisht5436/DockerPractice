# Week 08 Concepts - CI/CD and Capstone

## 1. The plain-English version

Think of a pipeline as the goods-inwards desk at a warehouse.

- **Lint** is checking the paperwork is filled in correctly. Cheap, instant, and it tells you
  nothing about what is in the box.
- **Test** is opening the box and plugging the thing in. It is the only gate that finds out what
  the product actually does.
- **Scan** is checking the parts list against this morning's recall notices. The list does not
  change; the notices do, so the same box can pass today and fail next month.
- **Push** is putting it on the shelf. Once it is on the shelf, somebody will take it.
- **A digest** is the serial number stamped into the metal. **A tag** is the sticker on the front,
  and anyone with a label printer can move a sticker.
- **An attestation** is the factory's own record of what went into it, attached to the box.
- **A signature** is a tamper-evident seal over the serial number. It does not say the product is
  good - only that the thing you are holding is the thing that was sealed.
- **A rollback** is sending the new model back and putting the old one out again. That works right
  up until the new model changed the shelving.

```mermaid
graph LR
    C["commit"] --> L["lint<br/>hadolint"]
    L --> B["build<br/>buildx + cache"]
    B --> T["test<br/>against the built image"]
    T --> S["scan<br/>trivy, HIGH+CRITICAL"]
    S -->|"main or tag only"| P["push<br/>+ SBOM + provenance"]
    P --> SG["sign<br/>cosign"]
    SG --> V["verify<br/>exit 0 or stop"]
    V --> D["deploy by digest"]
    D -.->|"rollback = previous digest"| D
    S -->|"pull request"| X["report, do not push"]
```

Two ideas run through the whole week. **A gate you have never seen fail is not a gate**, and
**a tag is a label while a digest is an identity**. Almost every result this week is one of those
two, measured.

## 2. What a pipeline is actually for

Not "automation". A shell script is automation. A pipeline exists to make a specific claim about a
specific artifact, in a way that someone who was not there can check later:

> This image was built from that commit, it passed these checks, and nothing has changed since.

Everything in a pipeline is in service of one of the three clauses. The build establishes the
first, the gates the second, the digest and the signature the third. A step that serves none of
them is a step you can delete.

This framing also tells you what a pipeline is *not* for. It is not a place to run things that are
easier to run locally; a gate you cannot reproduce on your laptop in seconds is a gate nobody will
debug. Every gate in this week's exercises is a command you can run, break, and run again before
your coffee is cold, and the GitHub Actions workflow is a thin wrapper over exactly those commands.

## 3. The four gates, and what each one alone cannot see

| Gate | Reads | Catches | Blind to |
| --- | --- | --- | --- |
| Lint | the Dockerfile, as text | style, unpinned bases, shell-form `CMD` | anything not in the file; absences; secrets |
| Test | the running container | behaviour, identity, what is in the image | anything you did not assert |
| Scan | the built image or its SBOM | known CVEs in identified packages | anything no package manager installed |
| Push | the registry | nothing - it is the consequence, not a check | - |

The exercises measure this instead of asserting it. hadolint found nine problems in a deliberately
terrible 23-line Dockerfile and **missed the three worst ones**: no `USER`, a registry token in
`ENV`, and `COPY . .`. Each has a reason worth knowing:

- **DL3002 is "last `USER` should not be root"**, and it matches an explicit `USER root`. A file
  with no `USER` at all does not match. Lint rules match text, and the absence of a line is
  textually unremarkable.
- **hadolint has no secret detection.** `ENV NPM_TOKEN=…` is a perfectly formed instruction. Secrets
  need a different tool class entirely.
- **`COPY . .` is correct in a well-configured context and disastrous in a careless one**, and the
  difference lives in `.dockerignore`, which the linter never reads.

Hence four gates rather than one good one. The missing `USER` is caught by the test gate; the token
by a secret scanner; the context by the image scan.

### Thresholds, or how a gate dies

A gate that fails on everything gets `|| true` appended within a month, and then it is worse than
no gate because the dashboard is green. Configure severity instead:

```yaml
# .hadolint.yaml
failure-threshold: warning   # info-level findings appear and do not fail the build
override:
  error:
    - DL3006   # untagged base image
    - DL3007   # :latest
    - DL3002   # last USER should not be root
```

Two separate dials. `override:` says "in this repository, an unpinned base is not a style
preference". `failure-threshold:` says where the build breaks. Keeping informational findings
visible but non-fatal is what makes a lint gate survivable.

## 4. Testing the image, not the source

The gate that earns its place is the one that runs the built artifact. Five of the smoke test's
nine checks are ordinary HTTP assertions. The other four are the reason it exists:

```bash
check "the API does not run as root"    yes
check "no package manager in the image" yes
check "PID 1 is node, not a shell"      node
```

None of those can be asserted against a source tree. There is no file whose contents are "the
process will run as uid 1000" - that is the product of `USER`, any `user:` in Compose, and the
entrypoint. The only way to know is to run it and ask.

Reverting `USER node` makes exactly one check go red, and **every functional check stays green**.
That is the general shape: hardening is about what a process *cannot* do, so a hardening regression
is invisible to functional tests by definition. If the smoke test does not assert identity
explicitly, that image ships.

Two implementation details that cost real time to discover:

- **`/proc/1/comm` returns `MainThread` for Node**, because V8 renames the main thread. An assertion
  against it would pass for a shell-wrapped entrypoint too, i.e. always. Read `/proc/1/cmdline`.
- **Put the test database on a `tmpfs`.** A smoke test that passes only on the second run, because
  of rows left behind by the first, is a test of your filesystem.

### Proving a gate works

```
8 passed, 1 failed     exit 1
```

Make each gate fail on purpose, once, and record the output. This is not ceremony. In the capstone,
**three of eight rubric checks were wrong on the first attempt** - and the thing that exposed the
worst of them was not reading the code, it was noticing that the failure message was identical with
and without the fault. A check whose output does not change when the world changes is not a check.

## 5. The build cache on a machine that is empty every time

A CI runner starts with no images and no build cache, every time. That single fact invalidates most
intuitions about Docker build speed, which are formed on a laptop where everything is warm.

```mermaid
graph TB
    subgraph runner["a CI runner, every run"]
        E["empty image store<br/>empty build cache"]
    end
    subgraph reg["registry"]
        BC[("…/jobs:buildcache")]
        BASE[("node:24-alpine")]
    end
    E -->|"--cache-from: fetch + unpack"| BC
    E -->|"FROM: always pulled, never cached by --cache-from"| BASE
```

Measured on this project, median of three runs:

| | Median |
| --- | --- |
| Cold, nothing cached | 18.4 s |
| Warm, registry cache | 7.3 s |
| Warm, nothing pruned (a laptop) | 3.1 s |

Two conclusions. The cache is worth 2.5x - real, and worth configuring. And **a registry cache is
2.4x slower than a local one**, because "cached" here means fetched over the network and unpacked,
not already present. CI cannot match a laptop, structurally, and it is useful to be able to say so.

The floor under a warm build is the base image. `--cache-from` stores the results of *your* build
steps; pulling `node:24-alpine` is not one of your steps, it is an input, so it happens on every
cold runner no matter what you configure.

### Layer ordering, as a number

| Change | Median | Steps re-run |
| --- | --- | --- |
| Nothing | 7.3 s | - |
| `src/api.js` | 9.8 s | the final `COPY src` |
| `package.json` | 12.5 s | `COPY package.json`, `npm ci`, and both runtime copies |

That 2.7-second gap is `npm ci` running again, and it is the entire argument for copying the
lockfile and installing *before* copying the source. Reverse those two and every commit lands in
the 12.5-second column.

There is a subtlety in that run worth keeping. After the `package.json` edit, `npm ci` re-ran and
`COPY --from=deps /app/node_modules` stayed **CACHED**. A `COPY --from` is keyed on the content it
copies, not on whether its producing step ran - the edit did not change the dependency graph, so
`node_modules` came out byte-identical. A harmless metadata bump therefore does not force the world
to re-download your dependencies.

## 6. Cache backends, and the cost of writing one

```bash
--cache-from type=registry,ref=…/jobs:buildcache
--cache-to   type=registry,ref=…/jobs:buildcache,mode=max
```

| Backend | Use when |
| --- | --- |
| `type=registry` | Anywhere. Works across CI providers, inspectable, needs a registry |
| `type=gha` | GitHub Actions only; ~10 GB per repository with its own eviction |
| `type=local` | A self-hosted runner with persistent disk |
| `type=inline` | Trivial setups; rides inside the image, `mode=min` only |

**`mode=max` is not a free upgrade.** Measured here: 1.2 s slower to export, 1.2 s slower warm,
three extra blobs, and **exactly the same eight cached steps**. `mode=min` exports the final
image's layers; `mode=max` also exports intermediate stage layers. In this Dockerfile the only
thing the `deps` stage produces is `node_modules`, which is copied into the runtime stage and is
therefore already in the `min` cache. `mode=max` pays off when a stage does expensive work whose
output does *not* reach the final image - a compile stage whose object files are discarded, a test
stage, a toolchain download that yields one small file.

And the cost side: **`--cache-to` adds about 1.0 s, or 13%, to every build**, including every pull
request build on a branch that gets squashed and deleted. Against savings of 5.9 to 11.1 s here, it
is clearly worth it. The arithmetic is the point, not the verdict:

> The cache is worth it when (hit rate x saving) exceeds the export cost on every build.

Cases where it comes out the other way: a single-stage Dockerfile that `COPY . .` before installing
(nothing is reusable, so you pay the export and save nothing - fix the Dockerfile, not the cache);
a heavily branched repository where consecutive runs rarely share a lockfile; a twenty-minute job
where eleven seconds is noise.

## 7. Tags, digests, and which digest you mean

A **tag** is a mutable pointer in a registry. A **digest** is the SHA-256 of a manifest - a content
address. Moving a tag is a registry write anyone with push access can make; changing what a digest
names is not possible.

The subtlety people meet in practice is that an image has **more than one digest**. Push the same
build three times:

| | index digest | image manifest | attestation |
| --- | --- | --- | --- |
| first push | `0616b57f…` | `12e5613f…` | `ec52e399…` |
| rebuilt, no change | **different** | **same** | **different** |
| rebuilt after a source edit | different | **different** | different |

The *image manifest* digest is reproducible: identical source, identical digest. The *index* digest
is not, because the index points at both the image and the provenance attestation, and provenance
records build metadata - including when the build happened. An index containing a timestamp cannot
be identical across builds that happened at different times.

This matters: "did the rebuild change anything?", answered by comparing index digests, is always
*yes*, and a release process that treats that as a content change re-deploys on every CI run.
Compare image manifest digests for that question. Deploy by either - both are immutable - but know
which one you are reading.

## 8. Attestations: SBOM and provenance

Asking for attestations changes the *shape* of what gets pushed:

```
:plain   application/vnd.oci.image.manifest.v1+json   one manifest, no index
:1.0.0   application/vnd.oci.image.index.v1+json      linux/amd64 + unknown/unknown
```

A bare image manifest has nowhere for an attestation to live. With `--sbom=true
--provenance=mode=max`, BuildKit wraps the image in an OCI image index and adds a second manifest
beside it, with platform `unknown/unknown` and the annotation
`vnd.docker.reference.type: attestation-manifest`. The odd platform is the compatibility trick: a
client walking the index for a platform match skips it, so attestations travel through registries
and older tooling without breaking anything - and `docker pull` never mentions them.

**Attestations need a `docker-container` builder.** The default `docker` driver silently produces
nothing:

```bash
docker buildx create --name ci --driver docker-container
```

### Why provenance beats the SBOM for base image CVEs

```
pkg:docker/node@24-alpine  deb5d667793531951900180…
```

Week 07 measured the hole this fills: **Node.js is in no SBOM of a `node:` image.** Official `node`
images unpack a release tarball into `/usr/local` rather than installing through `apk`, so no
package database knows the runtime is there and no analyser lists it. The component with the
longest CVE history in the image is the one the inventory omits.

`buildDefinition.resolvedDependencies` records every external input pinned by digest. It does not
say "Node 24.9.0 is installed"; it says "built from `node:24-alpine` at `deb5d667…`", which answers
the same question and is recorded by the builder rather than inferred afterwards. It also survives
the Dockerfile being edited and the tag being re-pointed.

## 9. Signing, and what a signature is attached to

cosign signs a **digest**. Give it a tag and it resolves the tag first; "signing a tag" is not a
thing that can happen. The signature is pushed as a separate artifact named by convention - take
the digest, replace `:` with `-`, append `.sig`:

```
tags before:  1.0.0
tags after:   1.0.0
              sha256-8e7247ff….sig
```

The image is untouched and its digest unchanged, which it has to be, or signing would invalidate
itself. That naming convention is the whole mechanism, and it explains the next section entirely.

### Keyless

With a key pair you store a private key, which is the thing that eventually leaks. Keyless signing
replaces it: cosign generates an ephemeral key in memory, exchanges the CI provider's OIDC token
with Fulcio for a ~10-minute certificate binding that key to the workflow identity, signs, uploads
the signature and certificate, and throws the key away. Rekor, a public append-only log, records
the signature, the certificate and the artifact digest with a countersigned timestamp - which is
what proves the signature was made while the certificate was valid.

Rekor does **not** record image contents, only digests. But a public entry still publishes that
`repo:myorg/myrepo:ref:refs/heads/main` signed something at a particular time, so the existence of
a private repository and its release cadence become public. `--tlog-upload=false` avoids that and
costs you the timestamp proof; a private Rekor is the real answer.

In GitHub Actions this needs `id-token: write`, which lets any step in the job mint an OIDC token
identifying the repository - the same credential a cloud provider will trade for real access. Grant
it on the job that signs, not on the workflow, if you can split them.

## 10. Verification, and the failure that does not say what you expect

An attacker rebuilt the image with a setuid-root shell and pushed it to the same tag:

```
by tag              exit 10  no signatures found
by original digest  exit 0   signature valid
```

**Read that first line carefully: "no signatures found", not "signature invalid".** No cryptography
was broken. The tag resolves to a new digest, so cosign looks for `sha256-<new>.sig`, and nothing
is there. Verification fails by *absence*.

So a gate written as "cosign must not report an invalid signature" looks for a message that never
appears in a real attack. The only safe formulation is: **cosign must exit 0.** Anything else - 10,
1, a timeout - is a failure. Note too that exit 10 is distinct from exit 1 on purpose, so you can
tell "unsigned" from "could not reach the registry"; treating them alike is how a verification step
passes during an outage.

Verification by tag asks *does whatever this tag currently points at have a valid signature?* It is
a time-of-check question with a gap before the pull, in which the tag can move. Verification by
digest asks *do these exact bytes have a valid signature?*, and there is no gap.

> Resolve the tag to a digest once, verify that digest, deploy that digest.

Finally: **a valid signature says nothing about whether the image is good.** It is an attestation
of origin. A workflow that builds a vulnerable image signs it just as happily, and
`--certificate-identity-regexp '.*'` accepts a signature from any workflow on earth, including one
in the attacker's own repository. Both the identity pattern and the issuer must be pinned.

## 11. Deploying by digest

```yaml
services:
  api:
    image: ${APP_IMAGE:?deploy by digest, not by tag}
```

No `build:`, no tag in the file. The deployment interface is one string: a release is a change to
it, a rollback is setting it back, and both are reviewable in a diff.

The experiment that makes this concrete: re-point the `1.0.0` tag at a different image, then run
`docker compose up -d` on two deployments that changed nothing.

```
deployed …/jobs:1.0.0          -> GET / says hello from 1.1.0
deployed …/jobs@sha256:83b7…   -> GET / says hello
```

It is not mainly about attackers. It is about being able to answer "what is running?" with
something other than a guess. Tags stay useful for humans deciding *what* to deploy; the digest is
what gets deployed, and the pipeline's job is to resolve one to the other, once, and write it down.

Check it two ways: `docker compose config` shows the file after interpolation, before anything runs;
`docker inspect --format '{{.Image}}'` shows what is running, after.

## 12. Rollback, and the half of it that does not roll back

Measured, under load, on a stack with no traffic and the image already local:

```
rollback exit: 0, took 10.5 s
494 served, 5 failed
```

Ten seconds and about 1% of requests. Most of those ten seconds are not downtime - the migration
job re-runs and health checks are waited on while the old container still serves - but the swap
itself drops requests, and **no Compose setting closes that gap**. With one container and no load
balancer there is no second place to send a request. Zero-downtime deployment is a property of
having two of something, not of the deploy command.

Now the part that matters. Deploy 1.1.0 with a migration that renames a column, then roll back:

```
GET /health   200
GET /ready    200
GET /         200
GET /jobs     500      code 42703: column "text" does not exist
```

The rollback reported success. `--wait` waited for health and got it. The home page is correct.
And the application cannot read or write a single job.

Every signal stayed green for a reason worth generalising. `/health` is liveness - it touches
nothing. `/ready` checks that Postgres is reachable, and the database is perfectly healthy; it is
the *schema* that is wrong, and a connectivity probe has no opinion about schemas. So the container
is healthy by every definition the orchestrator has, forever. No restart fixes it, no probe catches
it. **The first signal is a user, or an error-rate alert.**

Root cause in one sentence: *the rollback restored the application image but not the database, so
the old code queried a column the new migration had renamed.*

### The rule

> A migration must be compatible with the version before it and the version after it.

A rename satisfies neither, so it is not a migration you can deploy - it is two deployments with a
wait in between. Expand/contract:

```mermaid
graph LR
    A["1. expand<br/>add body"] --> B["2. dual-write<br/>+ backfill"]
    B --> C["3. switch reads<br/>to body"]
    C --> D["4. contract<br/>drop text, later"]
    A -.->|"rollback safe"| A
    B -.->|"rollback safe"| B
    C -.->|"rollback safe"| C
    D -.->|"rollback boundary"| D
```

Four deployments to rename one column, and that is the honest price. Three corollaries:

- **Migrations are forward-only.** A down-migration is a destructive script run by a stressed
  person during an incident. Expand/contract means you never need one.
- **The rollback boundary is real.** After the contract step, the old version is not deployable
  whatever the registry says, and somebody has to know that.
- **Schema and code are two releases.** Welding them together - `migrate` as a `depends_on` of the
  API - is convenient and is exactly what makes a rollback incomplete.

## 13. A rubric you can run

The capstone grades the stack on eight rows, one per week, and the binding constraint is that
**every row is checkable by a command**. A row that cannot be checked automatically is written too
vaguely to be a requirement.

Three rules for writing the checker:

**Read the running system, never the source.** A check that greps the YAML it is supposed to be
verifying will pass a stack whose configuration failed to apply. Inspect containers and images.

**Break every row.** In the capstone, three of eight checks were wrong on the first attempt, all
failing closed. Failing closed is the safe direction; the danger is the natural response, which is
to loosen a check until it goes green. Two of those three would have gone green under a loosening
that destroyed their value. Two concrete traps found this way:

- `docker compose port db 5432` prints `:0` for a service with no mapping, so `[ -z "$(…)" ]` is
  true whether or not a port is published. Read `.HostConfig.PortBindings`; `{}` is unambiguous.
- `grep '^FROM .*@sha256:'` calls a digest-pinned Dockerfile unpinned when it pins via
  `ARG NODE_IMAGE=` and writes `FROM ${NODE_IMAGE}`.

**A skipped row is a failed row.** If the checker has a fast mode, make it report the skipped rows
as failures, or someone will enable it in CI to speed the job up.

## 14. What a checker cannot check

The list is part of the deliverable, because the script's value depends on nobody believing it
covers more than it does.

- **Vulnerabilities over time.** The scan gate runs at build time. An image clean when built is not
  clean six weeks later; the database moves and the image does not. Re-scan deployed digests on a
  schedule.
- **Who signed it.** Verifying against a key file next to the script proves someone with that key
  signed it. Keyless with a pinned identity and issuer is what makes it a statement about
  provenance.
- **The host.** `userns-remap`, other containers mounting the Docker socket, who can run `docker`.
  A hardened stack on a soft host is a hardened stack an attacker walks around.
- **A real restore.** Producing a `pg_dump` is not a backup test. Restoring into a fresh volume and
  reading the data back is.
- **Behaviour under stress.** Restart back-off, OOM at the limit, throttling, the drain on SIGTERM.
  These need load, so they belong in a soak test, not a deploy gate.
- **TLS, and where the secret came from.** Delivery as a file is checkable; provenance, access and
  rotation of that file are outside the stack.

## 15. What to carry out of this course

Eight weeks reduce to a short list.

1. **Measure before you claim.** `--ignore-unfixed` changed nothing here. `mode=max` cached nothing
   extra. The 48 MB image had more findings than the 64 MB one. Every one of those is a widely
   repeated belief that one command disproves on your own project.
2. **A control you do not re-check is a control you used to have.** Hardening decays during
   incidents, in commits that were urgent at the time.
3. **Identity beats labels.** Digests over tags, UIDs over names, exec-form over shell-form - the
   same instinct each time: prefer the unambiguous form of a reference.
4. **Know what each tool cannot see.** The linter cannot see absences, the SBOM cannot see Node,
   the config scanner cannot read Compose, the health check cannot see your schema. Tools are
   trustworthy exactly to the edge of their input.
5. **Make the failure case the thing you test.** A gate, a rollback, a backup and a rubric are all
   untested until you have seen each one fail on purpose.
