# Week 02 - Images and Dockerfile Authoring

> From "my Dockerfile works" to "my Dockerfile is correct, cached, reproducible and small."

## Who this week is for

Anyone who can already build and run an image. This is the week that separates a Dockerfile that
happens to work from one a reviewer would approve. If you have been copy-pasting Dockerfiles from
Stack Overflow for years, this is the week that explains *why* they look the way they do.

## Learning outcomes

By the end of this week you should be able to:

1. Explain what each Dockerfile instruction does, and which ones create layers.
2. Predict which layers will be cache hits before running a build, and order instructions to maximise
   cache reuse.
3. Write a `.dockerignore` and explain its two distinct benefits (context size and correctness).
4. Explain `CMD` versus `ENTRYPOINT` in all four combinations, and pick the right one.
5. Explain shell form versus exec form, and the signal-handling bug the shell form causes.
6. Explain `ARG` versus `ENV`, including why neither is safe for secrets.
7. Use build arguments, labels (OCI annotations) and a sane tagging scheme.
8. Read `docker history` and explain why an image is the size it is.
9. Lint a Dockerfile with hadolint and understand the findings.

## Time budget

Roughly 7 to 9 hours.

- Reading `01-concepts.md`: 2 hours
- Videos from `02-resources.md`: 45 minutes
- Exercises 1 to 5: 4 hours
- Solutions and interview questions: 1.5 hours

## Prerequisites

- Week 01 completed, including a working `week01-app:1.0` image.
- BuildKit enabled. It is the default in modern Docker; confirm with `docker build --help | grep -i buildkit`
  or simply check that build output is the modern progress style. If you see the legacy
  `Step 1/7 : FROM ...` output, set `DOCKER_BUILDKIT=1`.
- Optional but recommended: hadolint, run as a container so you do not need to install it:
  `docker run --rm -i hadolint/hadolint < Dockerfile`

## Files in this folder

| File | What it is for |
| --- | --- |
| [01-concepts.md](01-concepts.md) | Instructions, layers, cache, context, CMD/ENTRYPOINT, ARG/ENV |
| [02-resources.md](02-resources.md) | Videos and official references for image authoring |
| [03-cheatsheet.md](03-cheatsheet.md) | Every instruction and build flag, with the gotchas |
| [interview-questions.md](interview-questions.md) | Level 1, 2 and 3 questions on images and builds |
| [exercises/](exercises/) | Five exercises including a measurable cache-optimisation lab |
| [solutions/](solutions/) | Worked solutions with reasoning and measured results |

## Suggested order

1. Read `01-concepts.md` sections 1 to 5 (the build model and the cache).
2. Do exercises 1 and 2. These are measurement exercises; you will see real numbers change.
3. Read sections 6 to 9 (`CMD`/`ENTRYPOINT`, `ARG`/`ENV`, metadata).
4. Do exercises 3, 4 and 5.
5. Lint everything you wrote, then do the interview questions.

## Completion checklist

- [ ] I can state, for any Dockerfile, which instruction will break the cache when I edit a source file.
- [ ] I reduced a real build from tens of seconds to under two seconds by reordering instructions.
- [ ] I can explain why `COPY . .` before `RUN npm ci` is a bug, not a style preference.
- [ ] I can write `ENTRYPOINT` + `CMD` so the image behaves like a CLI tool with a default argument.
- [ ] I can explain why `docker history` shows a 400 MB layer that `du` inside the container does not.
- [ ] I know why `ARG SECRET` and `ENV SECRET` both leak, and what to use instead.
- [ ] My Dockerfiles pass hadolint with no errors.

## Common traps this week

- Believing `rm -rf` in a later `RUN` makes the image smaller. It does not.
- Putting `COPY . .` high in the file, which invalidates the cache on every single code change.
- Using `ADD` when `COPY` is meant.
- Using the shell form of `CMD`, then wondering why `docker stop` takes ten seconds.
- Assuming a build argument disappears after the build. It is in the image history forever.
- Treating `.dockerignore` as a nice-to-have rather than a correctness and security control.

---

Previous: [Week 01 - Foundations](../week-01-foundations/README.md) |
Next: [Week 03 - Data and Storage](../week-03-data-and-storage/README.md)
