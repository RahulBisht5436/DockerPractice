# Exercise 1 - Explanation (with measured results)

## The two Dockerfiles

The only difference that matters is three lines:

```dockerfile
# Dockerfile.naive                    # Dockerfile (correct)
COPY . .                              COPY package.json package-lock.json ./
RUN npm ci                            RUN npm ci --omit=dev
                                      COPY server.js ./
```

## Measured results

Taken on Docker Engine 29.1.3, Windows with the WSL2 backend, on the starter app in
`exercises/app` (express + pino + pino-http, 3 production dependencies).

| Scenario | `Dockerfile.naive` | `Dockerfile` (correct) |
| --- | --- | --- |
| Cold build (`--no-cache`) | 19.0 s | 6.7 s |
| Warm build, no changes | 3.8 s | 3.2 s |
| After editing `server.js` | 8.4 s | 3.8 s |
| First cache miss after the edit | `COPY . .` (step 3 of 5) | `COPY server.js ./` (step 5 of 5) |
| Final image size | 213 MB | 206 MB |

Your absolute numbers will differ. The **ratios and the cache-miss position** are the result.

Two observations from the table:

- **Row 3 is the headline.** After a one-line source change, the naive build re-runs `npm ci`; the
  correct build does not. Here that is 8.4 s versus 3.8 s. With three dependencies, that is a modest
  difference, which is exactly why you must extrapolate: a real application with 800 transitive
  dependencies, or a Maven or pip build that compiles native extensions, spends 60 to 180 seconds in
  that step. The naive ordering pays it on *every single build*.
- **The cold build is also faster** (19.0 s versus 6.7 s) and the image is smaller (213 MB versus
  206 MB), both because of `--omit=dev`, which excludes `supertest` from the runtime image.

### How to scale the result honestly

Multiply by frequency: at 20 builds per developer per day, 50 developers, and a 60-second penalty, the
naive ordering burns roughly 16 engineer-hours per day in waiting. That is the number to put in front of
a manager, and it is the framing interview question 12 is looking for.

## Why the correct ordering works

Each instruction's cache key is derived from the parent layer plus instruction-specific input. For
`COPY`, that input includes a **checksum of the contents of the copied files**.

```
Dockerfile.naive                           Dockerfile (correct)
---------------------------------------    ---------------------------------------
FROM node:20-alpine        [stable]        FROM node:20-alpine        [stable]
WORKDIR /app               [stable]        WORKDIR /app               [stable]
COPY . .                   [CHURNS]        COPY package*.json ./      [stable-ish]
RUN npm ci                 [cascade]       RUN npm ci --omit=dev      [cached]
                                           COPY server.js ./          [CHURNS]
```

In the naive file, `COPY . .` depends on every file in the context, so any source edit changes its key.
A cache miss cascades to every later instruction, so `npm ci` re-runs. In the correct file, the churning
`COPY` is the *last* instruction, so a miss there cascades to nothing.

The rule, stated as a question you can ask about any Dockerfile line: **"how often does the input to
this instruction change?"** Sort by the answer, least frequent first.

## Why `npm ci --omit=dev` rather than `npm install`

Three separate reasons, all of which come up in review:

1. **Determinism.** `npm install` resolves the version *ranges* in `package.json` and may rewrite the
   lockfile. Two builds a week apart from identical source can therefore produce different dependency
   trees. `npm ci` installs exactly what `package-lock.json` specifies and fails loudly if the lockfile
   and manifest disagree. An immutable image built from a non-deterministic dependency resolution is
   only half an artifact.
2. **Speed.** `ci` skips resolution entirely and deletes `node_modules` first, so it is faster and has
   no partial-state failure mode.
3. **Size and attack surface.** `--omit=dev` excludes development dependencies. Test frameworks,
   linters and build tools have CVEs too, and shipping them in a runtime image means patching them.

The equivalent in other ecosystems: `pip install -r requirements.txt` with pinned versions (or
`pip-sync`/`uv`), `mvn -o` after `dependency:go-offline`, `cargo build --locked`, `go mod download` with
a committed `go.sum`.

## Reading the cache in build output

```bash
docker build --progress=plain -f Dockerfile -t week02-app:good .
```

Look for `CACHED` prefixes. The useful discipline is to find the **first** step that is not cached.
Everything after it is re-executing because of it, so that is the only step worth changing. People often
try to optimise the slow step they see at the bottom, when the actual problem is a cheap step near the
top that keeps missing.

## Why the context transfer looks tiny with the correct Dockerfile

When you measure, you may notice something that is not in older tutorials: with the correct Dockerfile,
`transferring context` reports around 47 kB even with no `.dockerignore`. With `Dockerfile.naive` and the
same directory it reports 12 MB.

That is not a measurement error. **BuildKit transfers the context lazily**, sending only the files that a
`COPY` actually references. `COPY package.json package-lock.json ./` needs two files, so two files move.
`COPY . .` needs everything, so everything moves.

This matters for how you reason about `.dockerignore` (exercise 2): with explicit, narrow `COPY`
instructions, `.dockerignore` contributes less to *speed* than the old advice suggests. Its security and
correctness benefits are undiminished, which is why "`.dockerignore` makes builds faster" is an
incomplete justification, and the one most people give.

## Common mistakes

| Mistake | Symptom | Fix |
| --- | --- | --- |
| `COPY package.json ./` without the lockfile | `npm ci` fails: "can only install with an existing package-lock.json" | Copy both |
| `COPY package*.json ./` on Windows PowerShell | Works; the glob is expanded by the builder, not the shell | None needed |
| Running `npm ci` before `WORKDIR` | Installs into `/` | `WORKDIR` first |
| Adding `LABEL` with a git SHA at the top | Cache misses on every commit | Labels at the bottom |
| Measuring only once | Noise mistaken for signal | Build each scenario twice and use the second number |
| Leaving `--no-cache` in a script | Permanently cold builds | Only use it deliberately |
