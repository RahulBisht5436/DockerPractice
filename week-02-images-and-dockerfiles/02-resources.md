# Week 02 Resources - Images and Dockerfile Authoring

## Videos

### 1. Docker Tutorial for Beginners [FULL COURSE in 3 Hours] - Dockerfile chapter
- **Channel**: TechWorld with Nana
- **Link**: https://www.youtube.com/watch?v=3c-iBn73dDE
- **Watch from**: `1:42:02` ("Dockerfile: building our own Docker image") to about `2:04`
- **Level**: Beginner to intermediate
- **Why**: Builds a Dockerfile for a real Node application step by step and explains each instruction
  as it is added. The clearest walkthrough of the "why" behind instruction order.

### 2. Learn Docker - DevOps with Node.js & Express
- **Channel**: freeCodeCamp.org (instructor: Sanjeev Thiyagarajan)
- **Link**: https://www.youtube.com/watch?v=9zUHg7xjIqQ
- **Level**: Intermediate
- **Why**: The most relevant full course for this week if you work in the Node ecosystem. It builds a
  Node + Express + Redis application through a complete production workflow and spends real time on
  Dockerfile layering, `.dockerignore`, and the dependency-caching pattern this week is about.

### 3. Docker Multi-Stage Builds - Fast and Efficient Dockerfiles
- **Channel**: Depot
- **Link**: https://www.youtube.com/watch?v=_Q9KSFUZH0c
- **Level**: Intermediate
- **Why**: Watch the **first half only** this week, for the demonstration of *why* a naive Dockerfile is
  huge (a Rust hello-world at 2.5 GB). It makes the layer and size material concrete. Save the
  multi-stage half for Week 06.

### 4. Docker Tutorial for Beginners
- **Channel**: Programming with Mosh
- **Link**: https://www.youtube.com/watch?v=pTFZFxd4hOI
- **Level**: Beginner
- **Why**: Covers Dockerfile instructions methodically, one at a time, with clear explanations of
  `COPY` versus `ADD` and `CMD` versus `ENTRYPOINT`. Good if the faster courses skipped past something.

### 5. Automate your Docker Build/Test/Deploy pipelines!
- **Channel**: Bret Fisher (Docker Captain)
- **Link**: https://www.youtube.com/watch?v=aZzV6X7XhyI
- **Level**: Intermediate to advanced
- **Why**: Mostly a Week 08 resource, but the sections on using Dockerfile *stages* as the unit of
  testing, and on why he no longer recommends running tests inside the build, are the most
  senior-level commentary on Dockerfile design available for free. Worth a first pass now to see where
  you are heading.

## Official documentation (read these properly, not as a skim)

| Topic | Link |
| --- | --- |
| Dockerfile reference - every instruction | https://docs.docker.com/reference/dockerfile/ |
| Building best practices - the canonical guide | https://docs.docker.com/build/building/best-practices/ |
| Build concepts overview | https://docs.docker.com/build/concepts/overview/ |
| Build cache: how it works | https://docs.docker.com/build/cache/ |
| Optimising the build cache | https://docs.docker.com/build/cache/optimize/ |
| BuildKit | https://docs.docker.com/build/buildkit/ |
| `docker build` CLI reference | https://docs.docker.com/reference/cli/docker/image/build/ |

The two to actually read end to end are the **Dockerfile reference** and **Building best practices**.
They are not long, and roughly 80 percent of Dockerfile review comments in the industry are restatements
of something in those two pages.

## Tools

### hadolint - Dockerfile linter
- **Link**: https://github.com/hadolint/hadolint
- **Run without installing**:
  ```bash
  docker run --rm -i hadolint/hadolint < Dockerfile
  ```
- **Why**: It encodes most of this week's lessons as automated rules: pinned versions (DL3008),
  `--no-install-recommends` (DL3015), `apt` cache cleanup (DL3009), `COPY` versus `ADD` (DL3020),
  `WORKDIR` instead of `cd` (DL3003), and `latest` tags (DL3007). Run it on every Dockerfile you write
  this week and read each finding rather than just silencing it. Its rule wiki is itself a good
  reference.

### dive - explore image layers interactively
- **Link**: https://github.com/wagoodman/dive
- **Run without installing**:
  ```bash
  docker run --rm -it -v /var/run/docker.sock:/var/run/docker.sock wagoodman/dive:latest myimage:tag
  ```
- **Why**: Shows the file tree per layer and an "efficiency score" with a list of wasted space. It is
  the fastest way to *see* the "deleting files does not shrink the image" effect that section 9 of the
  concepts file describes. Note that it needs the Docker socket, which as Week 01 question 16 explains
  is a root-equivalent grant; fine locally, think twice in CI.

## Reference reading

- **Twelve-Factor App, factor 3 (Config)**: https://12factor.net/config - the reasoning behind
  configuring images through the environment instead of baking configuration in. Factor 5 (Build,
  release, run) is the formal statement of "one image, many environments."
- **OCI image specification**: https://github.com/opencontainers/image-spec - see `annotations.md` for
  the standard `org.opencontainers.image.*` label keys used in section 9 of the concepts file.
- **BretFisher/nodejs-rocks-in-docker**: https://github.com/bretfisher/dockercon19 - a Docker Captain's
  annotated walkthrough of how he structures Node Dockerfiles, including the dev/test/prod stage
  pattern. Read the README; it is a condensed version of several weeks of this course from someone who
  does it professionally.

## Suggested media diet for this week

1. TechWorld with Nana, Dockerfile chapter (about 22 minutes).
2. The Docker **Building best practices** page, read in full (about 20 minutes).
3. hadolint run against your own Dockerfile, with every finding looked up (about 20 minutes).
4. `dive` on one bloated image you built on purpose in exercise 5 (about 15 minutes).

Everything else is optional depth.
