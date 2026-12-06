# Week 01 Resources - Foundations

All links were checked at the time of writing. Each entry lists the title and the author or channel,
so if a URL ever rots you can still find the exact material by searching for those two things.

## Watch first (pick one)

### 1. Docker in 100 Seconds
- **Channel**: Fireship
- **Link**: https://www.youtube.com/watch?v=Gjnup-PuquQ
- **Length**: ~2 minutes
- **Level**: Absolute beginner
- **Why**: The fastest possible correct mental model of Dockerfile to image to container. Watch this
  before anything else, even if you then rewatch it after reading the concepts file.

### 2. you need to learn Docker RIGHT NOW!! // Docker Containers 101
- **Channel**: NetworkChuck
- **Link**: https://www.youtube.com/watch?v=eGz9DS-aIeY
- **Length**: ~23 minutes
- **Level**: Absolute beginner
- **Why**: High-energy, hands-on introduction that gets you running containers in the first ten
  minutes. Covers `docker pull`, `docker run -d -t --name`, `docker ps`, and `docker exec -it`, which
  is exactly the Week 01 command set. Note: the lab in the video uses a cloud VM sponsor; you can do
  everything locally with Docker Desktop instead.

## The main course (choose one and stick with it)

### 3. Docker Tutorial for Beginners [FULL COURSE in 3 Hours]
- **Channel**: TechWorld with Nana
- **Link**: https://www.youtube.com/watch?v=3c-iBn73dDE
- **Length**: 2 hours 46 minutes
- **Level**: Beginner to intermediate
- **Why**: The single most-recommended Docker course on the internet for a reason: it is a mix of
  animated theory and a complete demo project (Node + MongoDB), covering containers vs VMs, core
  commands, debugging, Compose, Dockerfile, a private registry, deployment and volumes.
- **For Week 01 specifically**, watch these chapters: `1:58` What is Docker, `10:56` What is a
  container, `19:40` Docker vs virtual machine, `42:02` Main Docker commands, `57:15` Debugging a
  container. Save the rest for Weeks 02, 03 and 05.
- **Note**: recorded in 2020, so it uses `docker-compose` (hyphen). The modern form is
  `docker compose` (space). A written, updated version is at
  https://www.techworld-with-nana.com/guides/docker-tutorial

### 4. Learn Docker - Full DevOps Course for Deploying Containerized Apps
- **Channel**: freeCodeCamp.org (instructor: Eissa Abu Sharif, DolfinEd)
- **Link**: https://www.youtube.com/watch?v=rjjES5IsPdg
- **Length**: 7 hours 29 minutes
- **Level**: Beginner to job-ready
- **Why**: The most thorough free course available, with quizzes and assignments. Structured from
  physical servers to VMs to containers, then Dockerfile, Docker Hub, networking, storage, Compose
  and an introduction to Swarm. Use this if you prefer a slow, complete, lecture-style path.
- **For Week 01**: chapters up to roughly `0:59` (course intro through Docker client/daemon/registry
  architecture). The AWS EC2 setup section is optional if you are using Docker Desktop locally.

### 5. Docker Tutorial for Beginners
- **Channel**: Programming with Mosh
- **Link**: https://www.youtube.com/watch?v=pTFZFxd4hOI
- **Level**: Beginner
- **Why**: A calmer, more structured teaching style than the two above. A good alternative if you
  find fast-paced videos hard to follow.

### 6. Docker Tutorial for Beginners | Full Course
- **Channel**: Amigoscode
- **Link**: https://www.youtube.com/watch?v=p28piYY_wv8
- **Level**: Beginner, developer-focused
- **Why**: Framed from an application-developer perspective rather than an ops perspective, which
  suits you if you write code and only want as much infrastructure as you need.

## Official documentation (the source of truth)

| Topic | Link |
| --- | --- |
| What Docker is, architecture overview | https://docs.docker.com/get-started/docker-overview/ |
| Get started guide | https://docs.docker.com/get-started/ |
| Docker Engine docs home | https://docs.docker.com/engine/ |
| Full CLI reference | https://docs.docker.com/reference/cli/docker/ |
| `docker run` reference (every flag) | https://docs.docker.com/reference/cli/docker/container/run/ |
| Install Docker Desktop on Windows | https://docs.docker.com/desktop/setup/install/windows-install/ |
| Docker Desktop WSL2 backend | https://docs.docker.com/desktop/features/wsl/ |
| Storage drivers (how layers work) | https://docs.docker.com/engine/storage/drivers/ |
| Linux post-install (docker group, rootless note) | https://docs.docker.com/engine/install/linux-postinstall/ |

## Standards and deeper reading

- **Open Container Initiative**: https://opencontainers.org/ - the organisation behind the image,
  runtime and distribution specs. Skim the homepage so you understand why "OCI image" is the correct
  term.
- **OCI image specification**: https://github.com/opencontainers/image-spec - read the
  `manifest.md` and `config.md` files if you want to see exactly what an image is made of. This is
  what separates an engineer who uses Docker from one who understands it.

## Practice environments

- **Play with Docker**: https://labs.play-with-docker.com/ - free, browser-based Docker hosts with a
  real Linux kernel, no install required. Useful if your machine cannot run Docker Desktop, or when
  you want to test something destructive without touching your own setup. Sessions expire after
  4 hours.

## How much of this to actually consume

You do not need all of it. A realistic Week 01 media diet:

1. Fireship (2 min) for the shape of the thing.
2. NetworkChuck (23 min) to see hands-on commands.
3. The five chapters listed above from TechWorld with Nana (about 45 min).
4. `docker run` reference, skimmed, kept open as a tab while doing the exercises.

Everything else is a reference for when you get stuck or want more depth.
