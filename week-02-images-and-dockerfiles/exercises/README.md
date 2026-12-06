# Week 02 Exercises

Five exercises. Exercises 1 and 2 are **measurement** exercises: you will record real numbers before and
after a change. Do not skip the measuring. "It feels faster" is not an engineering result, and
interview question 12 is specifically about reporting improvements quantitatively.

Two starter projects are provided:

- [app/](app/) - a Node.js + Express API **with real dependencies**, so dependency installation is
  genuinely expensive and the cache lesson is visible.
- [report-tool/](report-tool/) - a small Python CLI, used to practise `ENTRYPOINT` + `CMD` and to show
  that the layering principles are language-independent.

---

## Exercise 1 - The build cache lab (measurement)

**Goal**: Prove to yourself what instruction ordering does to build time.

**Setup**: `cd app`. It contains `Dockerfile.naive`, which is deliberately badly ordered, and no
`.dockerignore` yet.

**Tasks**

1. Build the naive Dockerfile and record the time of a **cold** build:
   ```bash
   docker build --no-cache -f Dockerfile.naive -t week02-app:naive .
   ```
2. Build it again with no changes. Record the time. Note which steps say `CACHED`.
3. Change one character in a comment in `server.js`. Build again. Record the time and note which step
   was the first cache miss.
4. Now write `Dockerfile` (no suffix) implementing the correct ordering from `01-concepts.md`
   section 5. Build it cold, then warm, then after a source change. Record all three.
5. Fill in this table with your own numbers:

   | Scenario | `Dockerfile.naive` | `Dockerfile` (yours) |
   | --- | --- | --- |
   | Cold build (`--no-cache`) | | |
   | Warm build, no changes | | |
   | After editing `server.js` | | |
   | First step that missed cache after the edit | | |

6. Explain in one sentence why the numbers in row 3 differ.

**Acceptance criteria**

- Both images build and run (`/health` returns 200).
- Row 3 for your Dockerfile is dramatically faster than for the naive one (expect under 3 seconds
  versus tens of seconds).
- You can name the exact instruction that is the cache boundary.

**Self-check**

```bash
docker build --progress=plain -t week02-app:good . 2>&1 | Select-String -Pattern "CACHED|load build context"
docker run --rm -d --name w2 -p 3000:3000 week02-app:good
curl -s http://localhost:3000/health
docker rm -f w2
```

---

## Exercise 2 - `.dockerignore` (measurement)

**Goal**: Measure context size, and find a real correctness bug.

**Tasks**

1. In `app/`, create some realistic junk so the context resembles a real project:
   ```bash
   npm install                      # creates a real node_modules (approx. 2-5 MB, thousands of files)
   mkdir -p coverage && node -e "require('fs').writeFileSync('coverage/lcov.info','x'.repeat(5*1024*1024))"
   echo "DB_PASSWORD=super-secret-do-not-ship" > .env
   ```
2. Build with **no** `.dockerignore` and record the "transferring context" size from
   `--progress=plain` output, plus the total build time.
3. Prove the security problem: confirm the secret is now inside the image.
   ```bash
   docker run --rm week02-app:good cat /app/.env
   ```
   Write down why this is serious even if you delete the file in a later layer.
4. Prove the correctness problem: `node_modules` built on your host is now inside the image, shadowing
   the one installed by `npm ci`. Show that it is there:
   ```bash
   docker run --rm week02-app:good sh -c 'ls /app/node_modules | wc -l'
   ```
   Explain what would happen if this project used a native module compiled for Windows or macOS.
5. Write a `.dockerignore`. Rebuild. Record the new context size and build time, and confirm `.env` is
   gone from the image.
6. Fill in:

   | | Without `.dockerignore` | With `.dockerignore` |
   | --- | --- | --- |
   | Context transferred | | |
   | Build time (cold) | | |
   | Image size | | |
   | `.env` present in image | yes | |

**Acceptance criteria**

- Context size drops by at least an order of magnitude.
- `docker run --rm week02-app:good cat /app/.env` fails with "No such file or directory".
- You can explain both the security and the correctness reason, not just the speed one.

**Self-check**

```bash
docker build --no-cache --progress=plain -t week02-app:good . 2>&1 | Select-String "transferring context"
docker run --rm week02-app:good sh -c 'ls -a /app'
```

---

## Exercise 3 - `CMD`, `ENTRYPOINT` and signals

**Goal**: Understand all four combinations and see the signal bug with your own eyes.

**Part A - the four combinations**

Build four tiny images from `app/` using `--build-arg`-free, purpose-made Dockerfiles (create them as
`Dockerfile.a` through `Dockerfile.d`), each based on `alpine:3.20`:

| File | Content |
| --- | --- |
| `Dockerfile.a` | `CMD ["echo", "hello"]` |
| `Dockerfile.b` | `ENTRYPOINT ["echo", "hello"]` |
| `Dockerfile.c` | `ENTRYPOINT ["echo"]` + `CMD ["hello"]` |
| `Dockerfile.d` | no `CMD`, no `ENTRYPOINT` |

For each, predict the output of `docker run IMG` and `docker run IMG world` **before** running them.
Then run them and compare against your prediction. Where you were wrong, write down why.

**Part B - the signal bug**

1. Build the app with `CMD ["node", "server.js"]` (exec form) and time `docker stop`.
2. Build it with `CMD node server.js` (shell form) and time `docker stop`.
3. For each, check `docker logs` for the `SIGTERM received` message and check the exit code.
4. Explain the difference in terms of what PID 1 is in each case.

**Part C - a CLI-style image**

Make `report-tool/` behave like a native CLI: `docker run report-tool --help` should print help, and
`docker run report-tool --format json` should run with that flag. Use `ENTRYPOINT` + `CMD` correctly.

**Acceptance criteria**

- You have a written prediction-versus-actual table for Part A.
- Exec form: `docker stop` completes in well under a second and the log shows `SIGTERM received`.
- Shell form: `docker stop` takes about 10 seconds, no `SIGTERM received` in the log, exit code 137.
- `docker run week02-report --help` prints usage text.

**Self-check**

```bash
docker inspect -f 'entrypoint={{.Config.Entrypoint}} cmd={{.Config.Cmd}}' week02-report:1.0
docker run --rm week02-report:1.0 --help
```

---

## Exercise 4 - `ARG`, `ENV`, labels and tags

**Goal**: Use build-time configuration correctly, and see why neither `ARG` nor `ENV` holds a secret.

**Tasks**

1. Parameterise the Node version in your Dockerfile with an `ARG` used in `FROM`:
   ```dockerfile
   ARG NODE_VERSION=20
   FROM node:${NODE_VERSION}-alpine
   ```
   Build once with the default and once with `--build-arg NODE_VERSION=22`. Confirm the difference with
   `docker run --rm IMG node --version`.
2. Accept `APP_VERSION` and `GIT_SHA` as build arguments, promote them into `ENV` so the running app can
   report them, and add OCI labels for source, revision and version.
3. Confirm the labels: `docker inspect -f '{{json .Config.Labels}}' IMG`.
4. Demonstrate the ARG scope rule: declare an `ARG` before `FROM`, try to use it after `FROM` without
   re-declaring, and observe that it is empty. Then fix it.
5. **The leak demonstration.** Build with `--build-arg FAKE_TOKEN=sk-test-leak-me` where the Dockerfile
   has `ARG FAKE_TOKEN` and uses it in a `RUN echo`. Then find that value using only the resulting
   image:
   ```bash
   docker history --no-trunc IMG | Select-String "sk-test"
   ```
   Write down what this means for a real token.
6. Tag the final image four ways: `week02-app:1.2.0`, `week02-app:1.2`, `week02-app:sha-<short-sha>`,
   and `week02-app:latest`. Confirm with `docker images week02-app` that all four point to the same
   image ID, and explain what that tells you about what a tag is.

**Acceptance criteria**

- Two images with genuinely different Node versions, proven by `node --version`.
- `/info` (or equivalent) reports your `APP_VERSION`.
- You found the fake token in `docker history`.
- Four tags, one image ID.

---

## Exercise 5 - Diagnose and fix a bad Dockerfile

**Goal**: Apply everything, and practise the Level 2 interview question 13 skill.

`app/Dockerfile.bad` contains a Dockerfile with at least eight distinct problems.

**Tasks**

1. Review it **before building**. Write a numbered list of every problem you find, ordered by severity,
   with a one-line justification for each. This is the deliverable that matters.
2. Build it and measure: image size, build time, and the three largest layers from `docker history`.
3. Run hadolint against it and compare its findings with yours. Note anything it caught that you missed,
   and anything you caught that it cannot (hint: linters cannot detect a leaked credential's
   *significance*, only its shape).
4. Write `Dockerfile.fixed` addressing every problem you can with this week's material. Leave the
   multi-stage and non-root fixes as `# TODO: Week 06` / `# TODO: Week 07` comments so you can see the
   progression later.
5. Measure the fixed version and produce a before/after comparison.
6. Use `dive` to inspect both images and record the efficiency score of each:
   ```bash
   docker run --rm -it -v /var/run/docker.sock:/var/run/docker.sock wagoodman/dive:latest week02-app:bad
   ```

**Acceptance criteria**

- Your problem list has at least 8 items and puts the secret first.
- `Dockerfile.fixed` passes `hadolint` with no errors (warnings about `USER` are expected and should be
  marked as a Week 07 TODO).
- Image size reduced by a meaningful margin, with the reduction explained layer by layer.
- Both images still serve `/health` successfully. A faster, smaller, broken image is not a win.

**Self-check**

```bash
docker images week02-app --format '{{.Tag}}\t{{.Size}}'
docker run --rm -i hadolint/hadolint < Dockerfile.fixed
```

---

## Cleanup

```bash
docker rm -f $(docker ps -aq --filter "ancestor=week02-app:bad") 2>$null
docker image prune -f
```

Keep `week02-app:good`; Week 03 mounts volumes into it.
