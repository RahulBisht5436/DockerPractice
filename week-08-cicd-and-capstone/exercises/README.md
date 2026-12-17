# Week 08 Exercises

Four exercises and the capstone. Exercise 2 is the **measurement** exercise and exercise 4 the
**diagnosis** exercise; exercises 1 and 3 are proved with gates that must fail. As always the written
record is the deliverable, not just a pipeline that goes green.

## Starter material

- [pipeline/](pipeline/) - the pieces a pipeline is built from:
  - `smoke-test.sh` - the test gate. Starts the stack with a candidate image and asserts nine
    things about it over HTTP and inside the container. Read it before exercise 1.
  - `compose.test.yaml` - the disposable stack it runs. Takes its image from `$TEST_IMAGE`.
  - `.hadolint.yaml` - the lint configuration, with three rules raised to errors and a note on why.
- [01-pipeline/Dockerfile.messy](01-pipeline/Dockerfile.messy) - the same application written badly,
  for proving the lint gate works.
- [04-release/](04-release/) - `compose.deploy.yaml`, a stack with no `build:` and no tag, which
  takes `APP_IMAGE` as a digest.
- [capstone/rubric.md](capstone/rubric.md) - eight rows, one per week, each checkable by a command.

**The application is Week 07's.** Nothing is copied: the build context throughout is
`../../week-07-production-and-security/exercises/app`, and the hardened stack you deploy in the
capstone is Week 07's stack with its four override files. If you have not done Week 07, do exercise 1
of it at least - the capstone is mostly a check that those controls are still on.

## Conventions for this week

**A local registry, not GitHub.** Everything in these exercises runs against `registry:3` on
`127.0.0.1:5000`. That is not a compromise for teaching: a pipeline you can only test by pushing to
`main` and waiting four minutes is a pipeline you will not understand. Every gate here is a command
you can run, break, and run again in seconds. Exercise 1 ends by writing the GitHub Actions workflow
that wraps those same commands.

```bash
docker run -d --name w8-registry -p 127.0.0.1:5000:5000 registry:3
```

**Nothing in this folder runs in CI.** The workflow you write goes in `solutions/exercise-01/`, not
`.github/workflows/`, so it does not fire on this teaching repository. Copy it into a real project to
use it.

**Attestations need a container builder.** The default `docker` driver cannot write them:

```bash
docker buildx create --name w8builder --driver docker-container --driver-opt network=host \
  --buildkitd-flags '--allow-insecure-entitlement network.host'
```

If a build fails with `error getting credentials - err: exit status 1`, that is the credential
helper, not your registry. Point `DOCKER_CONFIG` at a directory whose `config.json` is `{}`.

**Scripts are bash.** On Windows run them from Git Bash or WSL.

**Resources.** Exercise 2 deletes and rebuilds the image several times and runs
`docker buildx prune -af`, which also empties the build cache for everything else on your machine.
Budget about 3 GB of disk and ten minutes.

---

## Exercise 1 - The pipeline

**Goal**: build the five gates of a pipeline as commands you can run, prove each one fails when it
should, and then write the GitHub Actions workflow that runs them.

**Part A - the lint gate**

1. Run hadolint against `01-pipeline/Dockerfile.messy` with the supplied configuration. Before you
   look at the output, write down what you expect it to flag.

   ```bash
   docker run --rm -i -v "$PWD/pipeline/.hadolint.yaml:/.hadolint.yaml:ro" \
     hadolint/hadolint:v2.14.0-alpine hadolint --config /.hadolint.yaml - < 01-pipeline/Dockerfile.messy
   ```

2. Compare with your list. Which problems in that file did hadolint **not** find? There are at least
   two serious ones. What does that tell you about a lint gate's place in a pipeline?
3. Run it against the real Dockerfile
   (`../../week-07-production-and-security/exercises/app/Dockerfile`). Record the exit code.

**Part B - the test gate**

1. Build the application image locally as `week08-jobs:ci`, then run
   `pipeline/smoke-test.sh week08-jobs:ci`. Record which checks run and how long it takes.
2. Prove the gate works by making it fail. Build a variant image that breaks exactly one assertion -
   the easiest is a Dockerfile that drops `USER node` - and run the test against it. Record which
   check goes red and what the exit code is.
3. Why does this test gate run against the **built image** rather than against the source tree? Name
   a failure that only this form catches.

**Part C - the scan gate**

1. Scan `week08-jobs:ci` with Trivy, with `--exit-code 1 --severity HIGH,CRITICAL`. Record the exit
   code.
2. Scan `week06-node:before` the same way. Record the exit code and the counts.
3. Add `--ignore-unfixed`. Should the gate use it? Argue both sides in two sentences, then decide.

**Part D - the push gate**

1. Start the local registry, tag the image by short commit SHA, and push it. Record the digest the
   push returns.
2. Push the same image again, unchanged, and compare the digest. Then rebuild it after touching a
   source file and compare again.
3. Why should a pull request be built, tested and scanned but never pushed?

**Part E - the workflow**

Write `build-test-scan-push.yml`: a GitHub Actions workflow that runs the four gates in order and
pushes only on `main` and tags. It must:

- Use `permissions:` at the workflow level, with the narrowest set that works.
- Derive tags from git metadata rather than hard-coding them.
- Run the tests against the built image before anything is pushed.
- Skip the push for pull requests.
- Use a build cache (exercise 2 measures whether it was worth it).

**Acceptance criteria**

- Exit codes recorded for every gate, in both the passing and the failing case.
- A one-sentence answer for each gate: what class of problem it catches that the others do not.
- At least two real problems in `Dockerfile.messy` that hadolint did not report.
- A workflow file whose `permissions:` block you can justify line by line.

**Self-check**

```bash
bash pipeline/smoke-test.sh week08-jobs:ci; echo "exit=$?"
docker run --rm -i hadolint/hadolint:v2.14.0-alpine hadolint - < 01-pipeline/Dockerfile.messy; echo "exit=$?"
```

---

## Exercise 2 - CI cache (measurement)

**Goal**: measure what a build cache is worth on a CI runner, where nothing is warm, and find the
case where it is worth nothing.

A CI runner starts with an empty Docker state every time. A `docker-container` builder plus
`docker buildx prune -af` reproduces that locally, which is the only honest way to measure this
without burning CI minutes.

1. Build the application with a `docker-container` builder and **no cache**, three times, pruning
   between each. Record the three times and take the median, not the mean - the first build also
   pulls base images.
2. Add a registry cache (`--cache-to type=registry,ref=127.0.0.1:5000/jobs:buildcache,mode=max` and
   the matching `--cache-from`). Build once to populate it, prune, then build again. Record the
   warm time.
3. Compute the saving as a ratio, and say which layers were reused. `--progress=plain` labels each
   step `CACHED` or not.
4. Now change one line of `src/api.js` and rebuild warm. Record the time. Then change
   `package.json` and rebuild warm. Record that too. **Explain the difference** in terms of Week
   02's layer ordering.
5. Compare `mode=min` with `mode=max` for the cache export: measure the warm build time and the size
   of the cache in the registry.
6. Measure the cost side: how long does `--cache-to` add to a build that was going to happen anyway?

**Acceptance criteria**

- A table: cold, warm, warm-after-source-change, warm-after-lockfile-change, with three runs each.
- The ratio, and a statement of which layers the cache actually saved.
- A case where the cache saved nothing, with the reason.
- A sentence on when a registry cache is not worth configuring.

---

## Exercise 3 - Supply chain

**Goal**: attach SBOM and provenance attestations, sign the image, verify the signature, and watch
verification fail on a tampered image.

**Part A - attestations**

1. Build with `--sbom=true --provenance=mode=max` to the local registry using a `docker-container`
   builder. Inspect the result with `docker buildx imagetools inspect`. How many manifests are under
   the tag, and what distinguishes the extra one?
2. Read the provenance (`--format '{{json .Provenance}}'`). Find the base image digest in it. Why is
   that field more useful than the SBOM for answering "is this image affected by the new Node CVE?"
3. Build the same context **without** the attestation flags and compare the number of manifests.

**Part B - signing**

1. Generate a cosign key pair, sign the image **by digest**, and verify it.
2. Verify the image **by tag** instead. Does it work? Should it?
3. Inspect what signing added to the registry: list the tags before and after.

**Part C - tampering**

1. Build a different image - any change will do - and push it to the **same tag** the signature was
   made against.
2. Run the same `cosign verify` command, by tag. Record exactly what happens and what the error says.
3. Run it by the original digest. Record what happens, and explain the difference in one sentence.
4. What does this tell you about the difference between signing a tag and signing a digest?

**Part D - keyless**

Keyless signing needs a CI OIDC token, so you cannot run it here. From the documentation, answer in
writing:

1. What does `cosign sign --yes` do differently in GitHub Actions than with a key pair?
2. What is recorded in the Rekor transparency log, and what is *not*?
3. What exactly does
   `cosign verify --certificate-identity-regexp ... --certificate-oidc-issuer ...` assert? Name
   something it does **not** assert.

**Acceptance criteria**

- The manifest list with and without attestations, side by side.
- The base image digest, read out of the provenance.
- `cosign verify` exiting 0 for the signed digest and non-zero for the tampered tag, with the output.
- A paragraph on why deployment must reference a digest, grounded in what you measured in part C.

---

## Exercise 4 - Release and rollback (diagnosis)

**Goal**: release by digest, roll back, and find out the hard way which parts of a rollback Compose
does not do.

1. Build and push version `1.0.0` to the local registry, tagged `1.0.0` and by short SHA. Record the
   digest.
2. Deploy it with `04-release/compose.deploy.yaml` by **digest**, not tag. Post a job and confirm it
   completes.
3. Make a visible change to the application - the `greeting` in `src/config.js` is enough - build and
   push `1.1.0`, and deploy that digest. Confirm `GET /` shows the change.
4. **Roll back** to the 1.0.0 digest. Measure how long the rollback takes and whether any request
   fails during it. Use `src/load.js` against `/` throughout so you have numbers rather than
   impressions.
5. Now the diagnosis. Add a migration to 1.1.0 that the 1.0.0 code cannot work with - rename a column
   the old code reads. Deploy 1.1.0, then roll back to 1.0.0. What happens, and at which layer? Write
   the root cause in one sentence, then state the rule it implies about migrations and rollbacks.
6. Re-point the `1.0.0` **tag** in the registry at the 1.1.0 image, then run `docker compose up -d`
   on a deployment that referenced `1.0.0` by tag, and on one that referenced it by digest. Record
   the difference.

**Acceptance criteria**

- The two digests, and evidence that the deployed one is what is running
  (`docker inspect --format '{{.Image}}'`, or `docker compose config`).
- Rollback time and error count, measured under load.
- A one-sentence root cause for the migration failure, and the rule it implies.
- The tag-versus-digest experiment, with both outcomes.

---

## Capstone

[capstone/rubric.md](capstone/rubric.md) has the eight rows and what "pass" means for each.

Build `compose.prod.yaml` and `verify.sh`, then prove `verify.sh` works by breaking one row at a time
and confirming it goes red. A checker that has never failed has never been tested.

Expect the checker to be the hard part. In the worked solution, three of the eight checks were
wrong on the first attempt - all of them reporting a correct stack as broken, which is the safe
direction and also the one that tempts you to loosen the check until it goes green. Break-testing
is what tells you which kind of wrong you have.

---

## Cleanup

```bash
docker compose -f pipeline/compose.test.yaml down -v
APP_IMAGE=unused docker compose -f 04-release/compose.deploy.yaml down -v
APP_IMAGE=unused docker compose -f ../solutions/capstone/compose.prod.yaml down -v
docker rm -f w8-registry
docker buildx rm w8builder
docker image rm $(docker image ls -q 'week08-*') 2>/dev/null
docker ps -a --filter label=course=docker-practice
docker volume ls --filter label=course=docker-practice
```
