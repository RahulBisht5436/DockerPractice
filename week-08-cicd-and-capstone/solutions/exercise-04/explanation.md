# Exercise 4 - Explanation

## The full run

```
== A. release 1.0.0 and deploy it by digest ==
  1.0.0 digest: sha256:83b7448d85219867d44402449e53b97a3d7a1568233be08a7fed98eecf540ec1
  deploy exit:  0
  GET /:        {"message":"jobs api v1","greeting":"hello","servedBy":"2560f32a495d"}
  job 1:      {"id":"1","text":"release one","status":"done","result":{"upper":"RELEASE ONE","words":2},
  what Compose resolved to:
        image: 127.0.0.1:5000/jobs@sha256:83b7448d85219867d44402449e53b97a3d7a1568233be08a7fed98eecf540ec1

== B. release 1.1.0 and deploy it ==
  1.1.0 digest: sha256:3d70630a4011abfcc8ac47602c168b5628ee7726cf929f36c6b566f29577ba4b
  different from 1.0.0: yes
  deploy exit:  0
  GET /:        {"message":"jobs api v1","greeting":"hello from 1.1.0","servedBy":"57ed3fb950c8"
  the column after 1.1.0's migration:
    id, body, status, result, processed_by, created_at, updated_at
  job 1 still readable: {"id":"1","text":"release one","status":"done","result":{"upper":"RELE

== C. roll back to 1.0.0, under load ==
  rollback exit: 0, took 10.5 s
  requests during the window: 494 served, 5 failed
  GET /:         {"message":"jobs api v1","greeting":"hello","servedBy":"bd1303af7486"}
  running image is 1.0.0: yes

== D. what the rollback did not roll back ==
  columns in the jobs table now:
    id, body, status, result, processed_by, created_at, updated_at
  the old code against the new schema:
    GET /health                  200
    GET /ready                   200
    GET /                        200
    GET /jobs                    500
    POST /jobs                   500
  what the API logged:
    {"level":50,"service":"api","code":"42703","err":"column \"text\" does not exist","path":"/jobs","msg":"request failed"}
    {"level":50,"service":"api","code":"42703","err":"column \"text\" of relation \"jobs\" does not exist","path":"/jobs","msg":"request failed"}

== E. a tag is not a release ==
  the 1.0.0 tag was re-pointed at the 1.1.0 image
    tag 1.0.0 now resolves to: sha256:3d70630a4011abfcc8ac47602c168b5628ee7726cf929f36c6b566f29577ba4b
    the 1.0.0 digest is still: sha256:83b7448d85219867d44402449e53b97a3d7a1568233be08a7fed98eecf540ec1
    deployed 127.0.0.1:5000/jobs:1.0.0   -> GET / says hello from 1.1.0
    deployed 127.0.0.1:5000/jobs@sha256:83b7448d…  -> GET / says hello
```

Docker Engine 29.1.3, Compose v5.0.2, local `registry:3`, Postgres 18-alpine. Run on 2026-12-17.

Both versions are built from copies of the application in a scratch directory, never from the
working tree - a release experiment that edits the repository in place is one interrupted run away
from leaving a checkout in a state nobody can explain.

## The deployment is one line of state

```
image: 127.0.0.1:5000/jobs@sha256:83b7448d85219867d44402449e53b97a3d7a1568233be08a7fed98eecf540ec1
```

`compose.deploy.yaml` has no `build:` and no tag. It takes `${APP_IMAGE:?}`, and that is the entire
deployment interface: a release is a change to one string, a rollback is setting that string back,
and both are reviewable in a diff. Everything else in this exercise follows from that shape.

`docker compose config` is the honest way to check what will run, because it shows the file after
interpolation. `docker inspect --format '{{.Image}}'` on the running container is the check after
the fact. Use both - the first catches a deploy about to go wrong, the second catches one that
already did.

A side effect worth knowing: because every service in the file interpolates `${APP_IMAGE:?}`,
even `docker compose logs` refuses to run without it set. Interpolation happens before Compose
looks at the subcommand.

## Part C - what a rollback costs

```
rollback exit: 0, took 10.5 s
494 served, 5 failed
```

**A rollback is not instant and it is not free.** 10.5 seconds and about 1% of requests, on a stack
with no traffic, running on one machine, with the image already in the local store. Nothing in that
measurement includes pulling 60 MB on a cold host, which a real rollback usually does.

Most of those 10.5 seconds are not downtime. `up -d --wait` re-runs the migration job and waits for
health checks, and the old container keeps serving while that happens; the failures are
concentrated in the gap where the old container is stopped and the new one has not yet accepted a
connection. Five failures at roughly eight requests a second puts that gap well under a second.

The gap exists because there is one container and no load balancer in front of it. `docker compose
up -d` on a changed image stops the old container and starts a new one, and no amount of
configuration makes that overlap. Zero-downtime deployment is a property of having two places to
send a request, not of the deploy command - which is worth being clear about before someone spends
a week trying to make Compose do it.

Measuring this at all is the point. "Rollback is quick" is the universal belief about the one
operation nobody rehearses. Ten seconds and 1% is a fine number; it is also a number you can only
defend if you have taken it.

## Part D - the diagnosis

This is the result the exercise exists for.

```
GET /health   200
GET /ready    200
GET /         200
GET /jobs     500
POST /jobs    500
```

The rollback reported success. Compose exited 0. `--wait` waited for the health checks and got
them. The home page is correct and shows 1.0.0's greeting, so even a human spot-check passes.
**And the application cannot read or write a single job.**

```
code: 42703   column "text" does not exist
```

### Root cause, in one sentence

The rollback restored the application image but not the database, so 1.0.0's code was issuing
`SELECT id, text, … FROM jobs` against a table where 1.1.0's migration had already renamed `text`
to `body`.

### Why every health signal stayed green

Worth walking through, because this is the general failure, not a quirk of this app:

- `/health` is a liveness check. It answers "is the process up", touches nothing, returns 200.
- `/ready` checks that Postgres and Redis are reachable - a connection and a trivial query. The
  database is perfectly healthy. It is the *schema* that is wrong, and a connectivity probe has no
  opinion about schemas.
- `/` returns static configuration.

So the container is healthy by every definition the orchestrator has, and will stay healthy
forever. There is no restart that fixes this, no probe that catches it, and nothing in the deploy
output that hints at it. **The first signal is a user, or an error-rate alert.** If your only
rollback verification is "the deploy command exited 0 and the health check is green", this failure
mode is invisible to you by construction.

One honest caveat on the demonstration: the `greeting` change is cosmetic, so `/` kept working. In
a real rollback where the old version also had a stale schema expectation on its home page, you
would not even get that.

### The rule it implies

**A migration must be compatible with the version before it and the version after it.** A rename
satisfies neither: new code cannot read the old schema and old code cannot read the new one, so
there is no moment at which both versions work. A rename is not a migration you can deploy; it is
two deployments with a wait in between.

The expand/contract sequence, which is what the rule looks like in practice:

1. **Expand.** Add `body`. Do not touch `text`. Deploy - old code is unaffected.
2. **Write both.** New code writes `body` and `text`; backfill `body` from `text`. Deploy. Rolling
   back here is safe, because `text` is still correct.
3. **Switch reads.** New code reads `body`. Deploy. Rolling back is still safe.
4. **Contract.** Drop `text`, in a later release, once you have accepted that you can no longer roll
   back past step 3.

Four deployments to rename one column, and that is the honest price. The corollaries matter as much
as the rule:

- **Migrations are forward-only.** A down-migration run during an incident is a destructive
  operation executed by a stressed person under time pressure. Expand/contract means you never need
  one.
- **The rollback boundary is a real thing.** After step 4, 1.0.0 is not a deployable version any
  more, whatever the registry says. If your runbook says "roll back to the last known good
  release", someone has to know where that boundary is.
- **Deploying the schema and deploying the code are two releases.** Here they are welded together -
  `migrate` runs as a `depends_on` of the API - which is convenient and is exactly what made the
  rollback incomplete. Convenience that couples an irreversible step to a reversible one is how
  this failure gets built.

## Part E - a tag is not a release

Same deploy file, same command, two references:

```
tag 1.0.0 now resolves to: sha256:3d70630a…   (the 1.1.0 image)
the 1.0.0 digest is still: sha256:83b7448d…

deployed …/jobs:1.0.0      -> GET / says hello from 1.1.0
deployed …/jobs@sha256:83b7448d…  -> GET / says hello
```

Nothing changed in any file. A deployment pinned to the tag `1.0.0` ran different code after
someone re-pointed the tag, and `docker compose up -d` reported success doing it.

A tag is a mutable pointer with no access control worth the name beyond push permission on the
repository. "Version 1.0.0" is a label someone can move - by mistake, by a pipeline misconfigured to
re-tag on every build, or deliberately. Exercise 3 showed the security version of this: the
re-pointed tag was carrying a setuid-root shell, and `cosign verify` by tag could not tell.

The digest-pinned deployment is immune, because `sha256:83b7448d…` names those exact bytes. That is
the same property, used for the same reason, in a non-adversarial setting: **it is not mainly about
attackers. It is about being able to answer "what is running?" with something other than a guess.**

Tags remain useful for humans deciding *what* to deploy. The digest is what gets deployed. The
pipeline's job is to resolve one to the other, once, and write it down.

## Common mistakes

| Mistake | Symptom | Fix |
| --- | --- | --- |
| Deploying by tag | `up -d` runs different code with no file change | Resolve to a digest in the pipeline; deploy the digest |
| Treating a tag as immutable | "We definitely shipped 1.0.0" | Only a digest is immutable; record it at release time |
| Assuming a rollback is instant | 10.5 s and 1% errors with no traffic, more on a cold host | Measure it under load before you need it |
| Expecting zero downtime from Compose | Requests fail during every recreate | One container, no load balancer, no overlap; that needs a second replica |
| Believing a rollback restores the database | Code at 1.0.0, schema at 1.1.0, 42703 | Image and schema are separate; plan migrations for both directions |
| Renaming a column in a migration | No version of the code works against both schemas | Expand/contract: add, dual-write, backfill, switch reads, drop later |
| Relying on a down-migration | A destructive script run during an incident | Forward-only migrations; make every step backward-compatible |
| Trusting health checks to catch a schema break | `/health`, `/ready`, `/` all 200; `/jobs` 500 | Liveness and connectivity probes cannot see schema mismatches |
| Verifying a rollback by the deploy's exit code | Exit 0 on a deployment that cannot serve a request | Exercise the real data path afterwards |
| Coupling the migration job to the app deployment | An irreversible step rides along with a reversible one | Separate releases, so each can be reasoned about alone |
