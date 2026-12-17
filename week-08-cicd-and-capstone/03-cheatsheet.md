# Week 08 Cheatsheet - CI/CD and Capstone

Every command, flag and snippet used this week, with the gotcha attached where there is one.

## The four gates, as commands

```bash
# 1. lint
docker run --rm -i -v "$PWD/.hadolint.yaml:/.hadolint.yaml:ro" \
  hadolint/hadolint:v2.14.0-alpine hadolint --config /.hadolint.yaml - < Dockerfile

# 2. build (for test, not for push)
docker build -t app:ci .

# 3. test the built image
bash smoke-test.sh app:ci

# 4. scan - a tarball, so no Docker socket is needed
docker save app:ci -o /tmp/img.tar
docker run --rm -v /tmp:/scan -v trivy-cache:/root/.cache/trivy aquasec/trivy:0.77.0 \
  image --input /scan/img.tar --severity HIGH,CRITICAL --exit-code 1

# 5. push - only on main and tags
docker push registry/app:sha-$(git rev-parse --short HEAD)
```

## hadolint

```yaml
# .hadolint.yaml
failure-threshold: warning     # error | warning | info | style | ignore
override:
  error: [DL3006, DL3007, DL3002]
  warning: [DL3008]
ignored: [DL3059]
trustedRegistries: ["docker.io", "ghcr.io"]
```

| Rule | What it catches | Does **not** catch |
| --- | --- | --- |
| DL3002 | an explicit `USER root` at the end | a file with no `USER` at all |
| DL3006 / DL3007 | untagged base / `:latest` | an unpinned digest |
| DL3008 | unpinned `apt-get install` versions | unpinned `apk add` (that is DL3018) |
| DL3025 | shell-form `CMD`/`ENTRYPOINT` | - |
| - | - | secrets in `ENV`, `COPY . .`, a missing `.dockerignore` |

```bash
docker run --rm -i hadolint/hadolint:v2.14.0-alpine hadolint - < Dockerfile; echo "exit=$?"
```

## Asserting things about a built image

```bash
# identity
docker compose exec -T api id -u                       # must not be 0
# no package manager
docker compose exec -T api sh -c 'command -v npm' && echo BAD
# PID 1 - NOT /proc/1/comm, which reads "MainThread" for Node
docker compose exec -T api sh -c 'tr "\0" "\n" < /proc/1/cmdline | head -1 | xargs basename'
# exec-form CMD: a JSON array, not a string
docker image inspect app:ci --format '{{json .Config.Cmd}}'
# credentials baked into a layer
docker history --no-trunc --format '{{.CreatedBy}}' app:ci | grep -iE 'password=|_token='
```

## Build cache

```bash
# a builder that behaves like CI
docker buildx create --name ci --driver docker-container --driver-opt network=host
docker buildx prune -af                 # empties the cache for EVERYTHING on the machine

docker buildx build --builder ci \
  --cache-from type=registry,ref=127.0.0.1:5000/app:buildcache \
  --cache-to   type=registry,ref=127.0.0.1:5000/app:buildcache,mode=max \
  --progress=plain -t app:ci --load .
```

| Backend | Scope |
| --- | --- |
| `type=registry` | anywhere; inspectable; needs a registry |
| `type=gha` | GitHub Actions only, ~10 GB per repository |
| `type=local` | persistent-disk self-hosted runners |
| `type=inline` | rides inside the image; `mode=min` only |

```bash
# which steps the cache supplied
docker buildx build --progress=plain … 2>&1 | grep -E '^#[0-9]+ (CACHED|\[)'
```

- `--cache-from` never covers the base image pull. `FROM` is an input, not a step.
- `mode=max` exports intermediate stage layers too. Measure it: here it cached the same 8 steps,
  1.2 s slower and 1.5 MB larger.
- `--cache-to` costs about 1.0 s (13%) on every build, including throwaway ones.

## Tags and digests

```bash
# resolve a tag to a digest, three ways
docker buildx imagetools inspect REF --raw | sha256sum          # the index digest
docker buildx imagetools inspect REF --format '{{json .Manifest}}'
docker image inspect REF --format '{{index .RepoDigests 0}}'    # only after a push or pull
```

```bash
# what is under a tag
docker buildx imagetools inspect 127.0.0.1:5000/app:1.0.0
# the registry API directly
curl -s http://127.0.0.1:5000/v2/app/tags/list
curl -s http://127.0.0.1:5000/v2/app/manifests/1.0.0 \
  -H 'Accept: application/vnd.oci.image.index.v1+json'
```

| Digest | Reproducible across identical builds? |
| --- | --- |
| image manifest | **yes** |
| OCI index | **no** - provenance embeds build time |
| attestation manifest | no |

## Attestations

```bash
docker buildx build --builder ci --sbom=true --provenance=mode=max \
  -t 127.0.0.1:5000/app:1.0.0 --push .

docker buildx imagetools inspect 127.0.0.1:5000/app:1.0.0 --format '{{json .Provenance}}'
docker buildx imagetools inspect 127.0.0.1:5000/app:1.0.0 --format '{{json .SBOM}}'
docker buildx imagetools inspect 127.0.0.1:5000/app:1.0.0 --raw | grep attestation-manifest
```

- Requires a `docker-container` builder. The default `docker` driver silently produces nothing.
- The base image digest lives at `buildDefinition.resolvedDependencies` (SLSA v1), **not**
  `materials`. The builder identity is `runDetails.builder.id`.
- A build without these flags produces a bare manifest with no index - nowhere to attach anything.

## cosign

```bash
COSIGN='docker run --rm --network host -e COSIGN_PASSWORD= -w /w -v "$PWD:/w" \
  gcr.io/projectsigstore/cosign:v2.6.1'

$COSIGN generate-key-pair
$COSIGN sign   --key /w/cosign.key --tlog-upload=false --yes \
  --allow-insecure-registry --allow-http-registry REF@sha256:…
$COSIGN verify --key /w/cosign.pub --insecure-ignore-tlog=true \
  --allow-insecure-registry --allow-http-registry REF@sha256:…; echo "exit=$?"
```

| Exit | Meaning |
| --- | --- |
| 0 | verified - **the only acceptable result** |
| 10 | no signature found (this is what tampering looks like) |
| other | transport, key or parse failure |

- The container runs as **uid 65532**: `chmod 777` the mounted directory or key generation fails.
- A plain-HTTP registry needs `--allow-insecure-registry --allow-http-registry` **and**
  `--network host`.
- Signing adds a `sha256-<digest>.sig` tag. The image itself is untouched.
- Always verify by digest. By tag it is a time-of-check question with a gap before the pull.

Keyless, in CI:

```yaml
permissions:
  id-token: write
- run: cosign sign --yes ghcr.io/org/app@${{ steps.push.outputs.digest }}
- run: |
    cosign verify ghcr.io/org/app@${{ steps.push.outputs.digest }} \
      --certificate-identity-regexp '^https://github.com/org/repo/\.github/workflows/.+@refs/heads/main$' \
      --certificate-oidc-issuer https://token.actions.githubusercontent.com
```

## GitHub Actions

```yaml
permissions:            # at workflow level this REPLACES the default, it does not add to it
  contents: read        # checkout
  packages: write       # push to ghcr.io
  id-token: write       # keyless signing; grant on the signing job if you can split them

concurrency:
  group: ${{ github.workflow }}-${{ github.ref }}
  cancel-in-progress: true
```

```yaml
- uses: docker/metadata-action@v5
  id: meta
  with:
    images: ghcr.io/${{ github.repository }}
    tags: |
      type=ref,event=branch
      type=sha,prefix=sha-
      type=semver,pattern={{version}}

- uses: docker/build-push-action@v6
  with:
    load: true                      # build for the test gate, do not push yet
    tags: app:ci
    cache-from: type=gha
    cache-to: type=gha,mode=min

- uses: docker/build-push-action@v6
  if: github.event_name != 'pull_request'
  id: push
  with:
    push: true
    tags: ${{ steps.meta.outputs.tags }}
    sbom: true
    provenance: mode=max
```

- Build with `load: true`, test, **then** push. Pushing first puts an untested image where
  something can pull it.
- Pull requests build, test and scan; they never push.

## Deploying by digest

```yaml
services:
  api:
    image: ${APP_IMAGE:?deploy by digest, not by tag}   # no build:, no tag
```

```bash
APP_IMAGE=registry/app@sha256:… docker compose -f compose.prod.yaml up -d --wait
docker compose -f compose.prod.yaml config | grep 'image:'      # before: what will run
docker inspect --format '{{.Image}}' week08-deploy-api-1        # after: what is running
```

- Every service interpolating `${APP_IMAGE:?}` means even `docker compose logs` needs it set;
  interpolation happens before Compose reads the subcommand.
- Rolling back is setting that one string to its previous value.

## Verifying a stack

```bash
# port bindings - `docker compose port` prints ":0" when there is no mapping, so test this instead
docker inspect --format '{{json .HostConfig.PortBindings}}' CONTAINER   # {} means none

docker network inspect PROJECT_back --format '{{.Internal}}'            # true
docker inspect --format '{{.Config.User}} {{.HostConfig.ReadonlyRootfs}} {{.HostConfig.Memory}} {{.HostConfig.PidsLimit}}' C
docker inspect --format '{{json .HostConfig.CapDrop}}' C | grep '"ALL"'
docker inspect --format '{{json .HostConfig.SecurityOpt}}' C | grep no-new-privileges
docker inspect --format '{{json .HostConfig.LogConfig.Config}}' C | grep max-size
docker inspect --format '{{.State.Status}} {{.State.ExitCode}}' MIGRATE  # exited 0
docker inspect --format '{{.State.Health.Status}}' API                   # healthy
```

```bash
# a digest-pinned base hidden behind an ARG - a plain grep calls this unpinned
awk '/^ARG[ \t]+[A-Za-z_]+=/ { split($2, kv, "="); v[kv[1]] = substr($0, index($0, "=") + 1) }
     /^FROM[ \t]/ { img = $2
       while (match(img, /\$\{[A-Za-z_]+\}/)) {
         k = substr(img, RSTART + 2, RLENGTH - 3)
         img = substr(img, 1, RSTART - 1) v[k] substr(img, RSTART + RLENGTH) }
       if (img !~ /@sha256:[0-9a-f]{64}$/) print "UNPINNED " img }' Dockerfile
```

## Local registry

```bash
docker run -d --name reg -p 127.0.0.1:5000:5000 registry:3
curl -s http://127.0.0.1:5000/v2/_catalog
curl -s http://127.0.0.1:5000/v2/app/tags/list
docker rm -f reg
```

`127.0.0.1` is insecure-by-default to the Docker CLI, so no registry configuration is needed - but
cosign still needs its two `--allow-*` flags.

## Two failures that waste an afternoon

```
ERROR: failed to build: error getting credentials - err: exit status 1, out: ``
```

The Docker Desktop credential helper, **not** your registry - it happens on builds that need no
credentials at all. Give it nothing to ask:

```bash
mkdir -p /tmp/dockercfg && printf '{}' > /tmp/dockercfg/config.json
export DOCKER_CONFIG=/tmp/dockercfg
```

```
Error: open cosign.key: permission denied
```

The cosign image runs as uid 65532. `chmod 777` the directory you mount.

## Cleanup

```bash
docker compose -f compose.prod.yaml down -v
docker rm -f w8-registry
docker buildx rm w8builder
docker buildx prune -af
docker image rm $(docker image ls -q 'week08-*') 2>/dev/null
docker ps -a     --filter label=course=docker-practice
docker volume ls --filter label=course=docker-practice
```
