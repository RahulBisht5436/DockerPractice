# Exercise 5 - Explanation (with measured results)

## The problem list, ordered by severity

This ordering is the actual deliverable. A reviewer who leads with "you should pin the base image" and a
reviewer who leads with "there is a production credential in this image, rotate it now" are operating at
different levels.

### Severity 1 - security incident

**1. `ENV DATABASE_PASSWORD=p@ssw0rd-prod-2024` and `ENV NPM_TOKEN=npm_...`**

Verified recoverable from the built image in two independent ways:

```bash
docker history --no-trunc week02-app:bad | grep DATABASE_PASSWORD
# ENV DATABASE_PASSWORD=p@ssw0rd-prod-2024

docker run --rm week02-app:bad sh -c 'echo $DATABASE_PASSWORD'
# p@ssw0rd-prod-2024
```

Anyone who can pull the image can read both credentials without running anything. The correct response
to a real occurrence is **rotate both credentials immediately**, then fix the Dockerfile. You cannot
un-publish an image: deleting the tag leaves pulled copies, mirror caches, CI artifact stores and local
image caches untouched.

Note that `hadolint` flags this as `DL3064 warning`, not as an error. Tooling can detect the *shape* of
the problem; only a human can judge that `p@ssw0rd-prod-2024` is a live production credential. That gap
is worth naming in an interview.

### Severity 2 - correctness and reliability

**2. `CMD npm start` (shell form, via npm)**

Two bugs stacked. Shell form makes `/bin/sh` PID 1, and running through `npm` adds another process that
does not reliably forward signals. `SIGTERM` reaches neither. Every `docker stop` takes the full 10
second grace period and ends in `SIGKILL` (exit 137), dropping in-flight requests on every deploy.
Fix: `CMD ["node", "server.js"]`.

**3. `RUN npm install` instead of `npm ci`**

Resolves version ranges rather than installing the lockfile, so two builds from identical source can
produce different dependency trees. An immutable image built from non-deterministic dependency
resolution is only half an artifact.

**4. `RUN apt-get update` and `RUN apt-get install` as separate layers**

The stale-index trap. Editing the install line later reuses a cached `apt-get update` layer that may be
months old, referencing package versions the mirror has since removed. The build then fails with 404s
or silently installs stale packages. Also missing `--no-install-recommends` and
`rm -rf /var/lib/apt/lists/*`.

**5. `ADD . /app` before `npm install`, with no `.dockerignore`**

Three problems in one line: `ADD` where `COPY` is meant; the cache-destroying ordering from exercise 1;
and no `.dockerignore`, so `node_modules`, `.git` and any `.env` are swept into the image (exercise 2).

### Severity 3 - supply chain

**6. `RUN curl -fsSL https://...install.sh -o /tmp/unused.sh`**

Downloads an unverified script from the internet into the image. No checksum, no pinned revision, a
network dependency inside the build, and 32.8 kB of dead weight shipped forever. If the remote content
changes, your build silently changes with it. If a remote file is genuinely needed, verify it:

```dockerfile
RUN curl -fsSL "$URL" -o f && echo "<sha256>  f" | sha256sum -c
```

### Severity 4 - size and attack surface

**7. `apt-get install -y curl vim git build-essential`**

None of these are needed at runtime. `vim` and `git` in a production image are attack surface and a
post-exploitation convenience for an attacker, not a convenience for you. Measured cost: 53 MB for the
install plus 21.6 MB for the package index.

**8. `RUN dd ... 120 MB` then `RUN rm -rf /app/cache` in the next layer**

The clearest demonstration in this course that deletions do not shrink images. Measured from
`docker history`:

```
126MB     RUN /bin/sh -c mkdir -p /app/cache && dd if=/dev/zero ...
8.19kB    RUN /bin/sh -c rm -rf /app/cache
```

The removal layer is 8 kB. The 126 MB is still in the image and still ships. Confirm from inside:

```bash
docker run --rm week02-app:bad ls /app/cache
# ls: cannot access '/app/cache': No such file or directory
```

Invisible in the container, present in the image. Cleanup must happen in the **same** `RUN`.

**9. `FROM node:latest`**

Unpinned and non-reproducible, and `latest` is the full Debian variant. On the machine used for these
measurements, `node:latest` resolved to **Node 26.14.0** with a 134 MB Debian base plus a 243 MB Node
layer. The starter app declares `"node": ">=20"` and was never tested on 26. "Unpinned" is not only a
reproducibility problem; it is an untested-runtime problem.

**10. `ENV DEBIAN_FRONTEND=noninteractive`**

Persists into the running container and silently changes the behaviour of anything run inside it later.
Scope it to the one command instead: `RUN DEBIAN_FRONTEND=noninteractive apt-get install -y ...`.

### Deferred to later weeks (name them anyway)

- Runs as **root** (no `USER`) - Week 07.
- **Single stage**, so `build-essential` ships in the runtime image - Week 06.
- No **`HEALTHCHECK`** - Week 07.
- No **OCI labels**, so you cannot tell which commit an image came from - fixed in exercise 4.

## Measured before and after

| Metric | `Dockerfile.bad` | `Dockerfile.fixed` | Change |
| --- | --- | --- | --- |
| Image size | **2.06 GB** | **198 MB** | 10.4x smaller |
| Base image | `node:latest` -> Node 26.14.0, Debian | `node:20.18-alpine` | pinned and tested |
| Secrets in the image | 2 | 0 | |
| Dead weight shipped | 126 MB cache + 32.8 kB script + 53 MB tools | none | |
| hadolint findings | 11 (2 errors/warnings on severity-1 issues) | **0** | clean |
| `docker stop` duration | ~10 s, exit 137 | under 1 s, exit 0 | graceful |

### Where the 2.06 GB actually went

```
243MB     RUN ... node install (from node:latest base)
134MB     debian.sh --arch 'amd64' ... (base rootfs)
126MB     RUN mkdir -p /app/cache && dd ...        <- deleted, still shipped
 53MB     RUN apt-get install -y curl vim git build-essential
 21.6MB   RUN apt-get update                       <- index never cleaned
 18.8MB   RUN npm install                          <- includes devDependencies
 32.8kB   RUN curl ... install.sh                  <- unverified, unused
  8.19kB  RUN rm -rf /app/cache                    <- the "fix" that fixed nothing
```

Reading this output is the skill. The 8.19 kB removal layer sitting directly above the 126 MB creation
layer is the entire union-filesystem lesson in two lines.

## What hadolint caught, and what it could not

Actual output against `Dockerfile.bad`:

```
DL3007 warning: Using latest is prone to errors ... pin the version explicitly
DL3020 error:   Use COPY instead of ADD for files and folders
DL3009 info:    Delete the apt lists (/var/lib/apt/lists) after installing something
DL3059 info:    Multiple consecutive RUN instructions. Consider consolidation.
DL3015 info:    Avoid additional packages by specifying --no-install-recommends
DL3008 warning: Pin versions in apt get install
DL3064 warning: Potentially sensitive data should not be used in ARG or ENV   (x2)
DL3025 warning: Use arguments JSON notation for CMD and ENTRYPOINT arguments
```

`Dockerfile.fixed` produces **no findings at all**.

**What the linter missed, and why it matters:**

- **The 126 MB dd-then-delete layer.** A linter reads text; it cannot reason about layer sizes. Only
  `docker history` or `dive` finds this.
- **The unverified `curl` download.** Syntactically unremarkable, a genuine supply-chain risk.
- **`npm install` versus `npm ci`.** No rule for it; it is a correctness convention.
- **Instruction ordering.** The cache-destroying `ADD . /app` before `npm install` is flagged only as
  "use COPY", not as the performance bug it is.
- **The significance of the secrets.** DL3064 says "potentially sensitive." It cannot tell a test
  fixture from a live production password, and it cannot tell you to rotate it.

The conclusion to carry forward: **linters are a floor, not a review.** Put hadolint in CI so nobody
argues about the mechanical rules, and spend human review time on ordering, size, supply chain and
severity judgement.

## Verifying the fix did not break anything

A smaller, faster, broken image is not a win. Always confirm:

```bash
docker run --rm -d --name chk -p 3000:3000 week02-app:fixed
curl -s http://localhost:3000/health     # {"status":"ok"}
docker logs chk                          # structured startup log
docker stop chk                          # fast, graceful
docker rm chk
```

## Common mistakes

| Mistake | Why it matters |
| --- | --- |
| Listing problems without ordering by severity | The secret and the missing `--no-install-recommends` are not comparable |
| Fixing the secret by deleting it in a later layer | It is in the metadata and the history; rotate instead |
| Treating `rm -rf` as a size fix | Only works within the same `RUN` |
| Trusting hadolint as the review | It cannot see sizes, ordering or severity |
| Optimising size without re-testing | A 40 MB image that does not start is worse than 2 GB |
| Reporting "much smaller" | Report 2.06 GB to 198 MB, and which layers account for the difference |
