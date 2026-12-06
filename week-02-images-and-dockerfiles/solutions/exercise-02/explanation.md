# Exercise 2 - Explanation (with measured results)

## Measured results

Measured with `Dockerfile.naive` (which uses `COPY . .`) against a context containing a real
`node_modules` (1,507 files), a 5 MB fake coverage report, and a `.env` file.

| | Without `.dockerignore` | With `.dockerignore` |
| --- | --- | --- |
| Context transferred | **12.01 MB** | **130 B** |
| Image size | **232 MB** | **213 MB** |
| `.env` readable inside the image | **yes** - `DB_PASSWORD=super-secret-do-not-ship` | no: `cat: can't open '/app/.env'` |
| Host `node_modules` inside the image | yes, overwriting the container-built one | no |

A caveat on the second column, because honest measurement matters: BuildKit's context transfer is
content-addressed, so files it has already seen in a previous build are not re-sent. The headline
comparison is therefore the *first* transfer of a given context. Either way, the security and
correctness rows are the ones that should change your behaviour.

## Reason 1: security (the one that gets people fired)

```bash
docker run --rm week02-app:noignore cat /app/.env
DB_PASSWORD=super-secret-do-not-ship
```

The credential is now a file in an image layer. Consequences people underestimate:

- **Anyone who can pull the image can read it.** Not just run it: `docker save` plus `tar -x` extracts
  every layer without ever starting a container.
- **Deleting it later does not help.** A `RUN rm /app/.env` in a subsequent layer adds a whiteout marker;
  the bytes remain in the earlier layer and are still pushed, pulled and stored.
- **You cannot un-publish it.** Deleting the tag does not delete pulled copies, mirror caches, CI
  artifact stores, or anyone's local image store. The only correct response to a credential in a
  published image is **rotate the credential**.
- **`.git` is the same problem, amplified.** If `.git` is in the context, the image contains your entire
  commit history, including every secret that was ever committed and later "removed" in a follow-up
  commit. Those are still in the object store.

This is why `.env`, `.git`, `*.pem`, `*.key`, `.npmrc`, `.aws` and `.ssh` are in the solution
`.dockerignore` under a heading that says "security" rather than "speed."

## Reason 2: correctness (the one that wastes afternoons)

```bash
docker run --rm week02-app:noignore sh -c 'ls /app/node_modules | wc -l'
```

With `COPY . .` and no `.dockerignore`, the sequence is:

1. `COPY . .` copies the **host's** `node_modules` into `/app/node_modules`.
2. `RUN npm ci` then runs... but in `Dockerfile.naive` it runs *after*, so it happens to repair the
   damage. Reverse the order (the correct ordering from exercise 1) and the host's `node_modules` is
   copied *on top of* the container-built one and wins.

Why that breaks things: packages with native bindings (`bcrypt`, `sharp`, `node-sass`, `canvas`,
`better-sqlite3`, and anything using node-gyp) compile a binary `.node` file for the OS, architecture and
libc of the machine that installed them. A module compiled on Windows or on macOS arm64 cannot load
inside a Linux amd64 container. The error messages are unhelpful, typically
`Error: /app/node_modules/x/build/Release/x.node: invalid ELF header` or a complaint about a missing
symbol, and they look like image corruption rather than a context problem.

The same failure exists in every ecosystem: a Python `.venv` or `__pycache__` copied from the host,
`target/` from a host Maven build, or Go build caches.

## Reason 3: cache stability

Any file in the context that is an input to a `COPY` participates in that layer's cache key. Logs,
coverage output, editor state and local build artifacts churn constantly and have nothing to do with the
image. Excluding them stops them from invalidating layers for no reason.

## Reason 4: speed

Last, deliberately. As exercise 1 showed, BuildKit only transfers what a `COPY` references, so with
narrow `COPY` instructions the speed benefit is small. It is still real for `COPY . .` builds and for
very large contexts, and it is the only benefit most engineers can name, which is why naming the other
three in an interview is a differentiator.

## Reading the solution `.dockerignore`

The file in this folder is grouped by *reason* rather than by file type. That is deliberate: a reviewer
can then tell whether a proposed addition belongs, and a newcomer learns the four categories.

Syntax notes that catch people out:

- The pattern language is Go's `filepath.Match` plus `**` for recursive matching. It is *similar* to
  `.gitignore`, not identical. In particular, a bare `node_modules` matches at the root; use
  `**/node_modules` to match at any depth.
- `!` negates, and **order matters**: `*.md` followed by `!README.md` keeps the readme. Reversed, it
  does not.
- Excluding `Dockerfile` itself is safe and conventional. The builder reads the Dockerfile through a
  separate channel, not from the copied context.

**Always verify rather than assume:**

```bash
docker build -t probe . && docker run --rm probe sh -c 'ls -a /app'
```

## The `.env.example` convention

```
.env
.env.*
!.env.example
```

Exclude every real environment file, but keep the template. `.env.example` documents which variables
exist without containing any values, which makes onboarding possible without making a leak possible.
Commit the example, never the real one, and make sure the root `.gitignore` agrees with the
`.dockerignore` so the two cannot drift apart.

## Common mistakes

| Mistake | Symptom | Fix |
| --- | --- | --- |
| No `.dockerignore` at all | Secrets and host artifacts in the image | Create one on day one of a project |
| `node_modules` but not `**/node_modules` | Nested workspaces still copied | Use `**/` for monorepos |
| `!README.md` before `*.md` | README still excluded | Negation must come after the exclusion |
| Assuming `.gitignore` is used by Docker | It is not | They are separate files; keep both |
| Excluding something a `COPY` needs | `COPY failed: no source files` | Verify with a probe build |
| Deleting a leaked secret in a later layer | Still in the image | Rotate the credential and rebuild |
