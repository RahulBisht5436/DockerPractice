# Capstone - Explanation

## The full run

```
== A. release: build with attestations, push, sign, verify ==
  build exit: 0
  digest:     sha256:0aaa61c45517a112c39ba37151760b4f0e8a6720c0d49ab6b4a99f21589271ff
  attestation manifest present: yes
  key pair:   cosign.key cosign.pub
  sign exit:  0
  verify exit: 0

== B. deploy the verified digest ==
  up -d --wait exit: 0, cold start 15.2 s
  GET /: {"message":"jobs api v1","greeting":"hello","servedBy":"f4c8e4aa05e6"}

== C. verify all eight rows ==
  row 1  week 01  ok    6 containers, 2 volumes, 2 networks, all labelled
  row 2  week 02  ok    exec-form CMD, no credentials in history, .dockerignore covers node_modules/.git/secrets
  row 4  week 04  ok    back is internal, db and redis unpublished, proxy on 127.0.0.1:18910 only
  row 5  week 05  ok    migrate exited 0 before api started; api, db and redis healthy
  row 6  week 06  ok    2 stages, digest-pinned base, no npm/npx/yarn, 60.9 MB; note: apk is still present
  row 7  week 07  ok    6 services: non-root, read-only, no caps, no-new-privileges, mem+PID limits,
                        rotated logs, API healthcheck, password from a file
  row 8  week 08  ok    deployed by digest, attestations present, signature verifies
  row 3  week 03  ok    job 1 survived down/up; pg_dump wrote 2551 bytes containing it

  8 / 8 rows pass
  verify.sh exit: 0

== D. break one row at a time and confirm the checker goes red ==
  row 7 broken: read_only: false on the api
    row 7  week 07  FAIL  api ReadonlyRootfs=false;
    row 3  week 03  FAIL  skipped (SKIP_RESTART=1) - a skipped row is not a passing row
  row 4 broken: the database publishes a port
    row 4  week 04  FAIL  db publishes {"5432/tcp":[{"HostIp":"127.0.0.1","HostPort":"15432"}]};
    row 3  week 03  FAIL  skipped (SKIP_RESTART=1) - a skipped row is not a passing row
  row 8 broken: deployed by tag instead of digest
    row 8  week 08  FAIL  the resolved image is not a digest;
    row 3  week 03  FAIL  skipped (SKIP_RESTART=1) - a skipped row is not a passing row
  nothing broken, for comparison
    row 3  week 03  FAIL  skipped (SKIP_RESTART=1) - a skipped row is not a passing row

== E. a measurement to put in the write-up ==
  image size:        60.9 MB
  services:          6
  published ports:   127.0.0.1:18910
  total memory cap:  1056 MB
```

Docker Engine 29.1.3, Compose v5.0.2, buildx v0.30.1, cosign v2.6.1, 12 CPUs, 15.5 GiB.
Run on 2026-12-17.

## The shape of the thing

`compose.prod.yaml` is **one file**, not Week 07's base plus four overrides. That is a deliberate
reversal. Overrides are the right tool while you are learning what a control does - you can add
one, measure, remove it, measure again - and the wrong tool for the artifact you deploy, because
what actually runs then exists only as the output of a five-file merge that nobody reads. In
production, `docker compose config` should be a formality, not the only way to find out what you
shipped.

Two things from Week 07's base file are gone rather than overridden:

- **`build:`.** A deployment builds nothing. The image is named by digest and must already exist.
- **`PGPASSWORD` in the environment.** Week 07 exercise 4 could only neutralise it with
  `!reset null` per service, because the base file's `${PGPASSWORD:?}` made the variable mandatory
  for the project to load at all. Here the coupling is deleted. That is the cleanup exercise 4's
  notes deferred to this week, and it is the general pattern: an override that works around the
  base file is a note saying the base file is wrong.

The release path is a gate, not a report:

```bash
cosign verify --key … "$IMAGE" || { echo "refusing to deploy"; exit 1; }
```

Verification that prints a warning and carries on is decoration. The script exits before
`compose up` ever runs.

## The hardest part was the checker, not the stack

The stack was eight weeks of accumulated decisions written out once. `verify.sh` was the work, and
the first version of it **got three of eight rows wrong** - rows 2, 4 and 6 all failed against a
stack that was in fact correct.

Row 4 is the instructive one:

```bash
[ -z "$(compose port db 5432)" ] || bad+="db publishes a port; "
```

Obvious, readable, and wrong. `docker compose port` prints `:0` for a service with no mapping
rather than printing nothing, so the test was true for every service, published or not. It reported
a correctly isolated database as exposed - and it would have reported an exposed one identically.
**The check had no connection to the thing it claimed to check**, in either direction.

What exposed it was not reading the code. It was part D: breaking row 4 for real and noticing that
the failure message was *character-for-character the same* as the message on the healthy stack. A
check whose output does not change when the world changes is not a check.

The fix reads the binding from the container, where `{}` is unambiguous:

```bash
bindings() { insp "$(cid "$1")" '{{json .HostConfig.PortBindings}}'; }
[ "$(bindings db)" = '{}' ] || bad+="db publishes $(bindings db); "
```

Row 6 failed for two separate reasons, both worth recording. `grep '^FROM .*@sha256:'` called a
digest-pinned Dockerfile unpinned, because this one pins the base in `ARG NODE_IMAGE=` and writes
`FROM ${NODE_IMAGE}` - so the checker now expands ARG defaults before judging. And the image really
does still contain `apk`; see below.

Three wrong checks out of eight, all failing closed. Failing closed is the safe direction, but the
danger is what you do next: the natural response to a red row on a stack you believe is correct is
to loosen the check until it goes green, and two of these three would have gone green under a
loosening that destroyed their value. Break-testing is what tells you which kind of wrong you have.

That is why `verify.sh` reports a **skipped row as a failure**:

```
row 3  week 03  FAIL  skipped (SKIP_RESTART=1) - a skipped row is not a passing row
```

`SKIP_RESTART=1` exists because row 3 cycles the whole stack and makes iteration slow. It would be
very easy to have it print `skipped` in grey and keep the exit code at 0, and then for someone to
set it in CI to make the job faster. A row that was not checked is not a row that passed.

## What I chose not to do

**No zero-downtime deployment.** Exercise 4 measured a rollback at 10.5 seconds with about 1% of
requests failing. That gap is the container swap, and no Compose setting closes it: with one
container and no load balancer there is no second place to send a request. Making this stack
zero-downtime means two API replicas and a proxy that drains connections - real work, for a stack
whose deploy window is under a second. The honest position is a stated error budget, not a setting
nobody can name.

**No multi-arch build.** One amd64 host. An emulated arm64 build adds minutes to every CI run for a
platform nobody deploys to.

**No keyless signing.** It needs an OIDC token only a real CI provider issues, so the capstone uses
a key pair with `--tlog-upload=false`. This is the weakest link in row 8 and I would not ship it:
a local key pair proves "someone with this key signed this", where keyless plus
`--certificate-identity-regexp` proves "this workflow, in this repository, signed this". The
reasoning is written up in exercise 3 part D.

**`apk` is still in the image**, and `verify.sh` says so in the passing line rather than quietly
narrowing the check:

```
row 6  ok  2 stages, digest-pinned base, no npm/npx/yarn, 60.9 MB; note: apk is still present
```

Removing npm was worth 22 HIGH findings (Week 07 exercise 5, measured). Removing `apk` removes no
findings - Alpine's package manager is not what the scanner is complaining about - and costs the
ability to debug a running container. It also does not close the hole people think it does: a
read-only root filesystem already makes `apk add` fail, and an attacker who can execute code can
download a binary without a package manager. So it stays, and the line says so. **A rubric that
reports a narrower check than the one its wording implies is the failure mode this whole document
is about.**

**No down-migrations.** Exercise 4's result makes the case: forward-only migrations with
expand/contract, and an accepted rollback boundary, rather than a destructive script run by a
stressed person during an incident.

## A measurement

| | |
| --- | --- |
| Image | **60.9 MB**, 2 stages, digest-pinned base, no npm |
| Cold start to all-healthy | **15.2 s** for 6 services, one command |
| Published ports | **1**, on `127.0.0.1:18910` |
| Total memory cap | **1056 MB** across 6 services |
| Rubric | **8 / 8** |

The one to argue about is the last row of the table above it. 1056 MB of limits for a stack that
measured about 150 MB in use is roughly 7x headroom, and that is not sloppiness: 512 MB of it is
Postgres, sized from its configuration rather than its observed usage, because `shared_buffers`
plus `work_mem` per sort per connection can grow far past idle and an OOM kill of one backend
makes Postgres reset every connection. Limits exist to contain a runaway, not to pack a host.

## What `verify.sh` does not check

This list matters as much as the eight rows, because the script's value depends on nobody believing
it covers more than it does.

- **Vulnerabilities.** The scan gate runs in CI, against the image at build time. An image that was
  clean when built is not clean six weeks later - the database moves, the image does not. Catch it
  with a scheduled scan of deployed digests, not a build-time gate.
- **Who signed it.** Row 8 checks that the signature verifies against a public key sitting next to
  the script. It does not check that the key belongs to anyone in particular. Keyless signing plus a
  pinned identity and issuer is what turns that into a statement about provenance.
- **The host.** Nothing here checks for `userns-remap`, for other containers mounting the Docker
  socket, for an exposed Docker API, or for who can run `docker`. Week 07 established that socket
  access is root-equivalent; a hardened stack on a soft host is a hardened stack an attacker walks
  around.
- **A real restore.** Row 3 dumps the database and greps the dump for the job. It does not restore
  into a fresh volume and read the job back out, which is the only version of a backup test worth
  anything. Catch it with a scheduled restore drill into a throwaway stack.
- **Behaviour under stress.** Restart back-off, OOM behaviour at the limit, throttling under CPU
  pressure, the drain on SIGTERM - all measured in Week 07, none re-checked here. These need load,
  so they belong in a soak test, not a deploy gate.
- **TLS.** Everything here is plain HTTP on the loopback interface and a plain-HTTP local registry.
  A real deployment terminates TLS at the proxy and talks to a registry over HTTPS, and both are
  things a checker should assert.
- **Secret handling beyond delivery.** The password arrives as a file and is not in the environment
  or in `compose config`, which is what row 7 checks. Where that file comes from, who can read it,
  and when it was last rotated are outside the stack entirely.

## Common mistakes

| Mistake | Symptom | Fix |
| --- | --- | --- |
| Deploying a merge of five override files | What runs exists only as `compose config` output | One readable file for production; overrides are for learning and experiments |
| Working around the base file with `!reset` forever | Per-service `!reset null` in every override | An override that fights the base file means the base file is wrong |
| Treating verification as a report | A warning in the log, the deploy proceeds | Exit non-zero before `up`; it is a gate or it is decoration |
| Trusting a checker that has never gone red | `ok` on rows that test nothing | Break each row and confirm it fails with a *different* message |
| Loosening a check until the row goes green | A green rubric that asserts nothing | Three of these eight were wrong; find out which kind of wrong first |
| Counting a skipped row as a pass | A fast CI job that checks seven things | `SKIP_RESTART=1` reports FAIL on purpose |
| Reading YAML in the checker | Passes a stack whose config failed to apply | Inspect the running container and the built image, never the source |
| `docker compose port` to prove a service is unpublished | Prints `:0`, so the test is always true | Read `.HostConfig.PortBindings`; `{}` is unambiguous |
| Grepping `^FROM .*@sha256:` for a pinned base | A pinned Dockerfile reported as unpinned | Expand `ARG` defaults first |
| Claiming "no package manager" when `apk` is present | A rubric line that is narrower than its wording | Say what is actually there; report it in the passing line |
| Sizing limits from observed usage alone | Postgres OOM-killed, every connection reset | Size databases from configuration; limits contain runaways, they do not pack hosts |
| Believing a build-time scan keeps an image clean | A clean image with a six-week-old database | Re-scan deployed digests on a schedule |
| A backup test that only produces a dump | A `pg_dump` nobody has ever restored | Restore into a fresh volume and read the data back |
