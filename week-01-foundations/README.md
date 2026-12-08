# Week 01 - Docker Foundations

> From "I have never used Docker" to "I can run, inspect, debug and containerize a small service."

## Who this week is for

Absolute beginners. If you have never typed `docker` into a terminal, start here. If you already
run containers daily, skim `01-concepts.md` from the "Technically speaking" section onwards and go
straight to the Level 2 and Level 3 interview questions.

## Learning outcomes

By the end of this week you should be able to:

1. Explain in one sentence what problem containers solve, and why "it works on my machine" is a
   packaging problem rather than a code problem.
2. Draw the difference between a virtual machine and a container, and name what each one virtualizes.
3. Explain the difference between an image, a container, and a registry, using the class/object analogy
   and then the technically correct layered-filesystem description.
4. Use the core CLI confidently: `run`, `ps`, `logs`, `exec`, `stop`, `start`, `rm`, `pull`, `images`, `inspect`.
5. Write a minimal `Dockerfile` for a Node.js service and run it.
6. Debug the three most common beginner failures: container exits immediately, port is not reachable,
   and image not found.
7. Name the Linux primitives that make containers possible: namespaces, cgroups, and union filesystems.

## Time budget

Roughly 6 to 8 hours total. A suggested split:

- Reading `01-concepts.md`: 90 minutes
- Watching one of the short videos from `02-resources.md`: 30 minutes
- Exercises 1 to 5: 3 to 4 hours
- Reviewing solutions and interview questions: 90 minutes

## Prerequisites

- Docker Desktop installed and running. Setup instructions for Windows, macOS and Linux are in the
  official [Get Docker](https://docs.docker.com/get-started/get-docker/) guide.
- A terminal you are comfortable with (PowerShell, Windows Terminal, bash, or zsh).
- Basic command-line skills: `cd`, `ls`/`dir`, editing a text file.
- No Node.js installation required. That is part of the point: the container brings its own runtime.

Verify your setup before starting:

```bash
docker --version
docker info
docker run --rm hello-world
```

If the third command prints a greeting, you are ready.

## Files in this folder

| File | What it is for |
| --- | --- |
| [01-concepts.md](01-concepts.md) | The study material. Plain English first, then the technical layer. |
| [02-resources.md](02-resources.md) | Curated third-party videos and official docs for this week's topics. |
| [03-cheatsheet.md](03-cheatsheet.md) | Every command introduced this week, with the flags that matter. |
| [interview-questions.md](interview-questions.md) | Questions at three levels: junior/mid, senior, architect. |
| [exercises/](exercises/) | Five hands-on tasks with acceptance criteria and self-check commands. |
| [solutions/](solutions/) | Worked solutions with an explanation of the reasoning behind each one. |

## Suggested order

1. Read `01-concepts.md` sections 1 to 4 (plain English and mental model).
2. Do exercises 1 and 2. Running things makes the rest of the reading concrete.
3. Read `01-concepts.md` sections 5 to 8 (technical layer and pitfalls).
4. Do exercises 3, 4 and 5.
5. Compare against `solutions/`, then self-test with `interview-questions.md`.

## Completion checklist

Tick these off honestly before moving to Week 02.

- [ ] I can explain containers vs VMs without saying "containers are lightweight VMs."
- [ ] I know why `docker run ubuntu` exits immediately but `docker run nginx` does not.
- [ ] I can get a shell inside a running container and read its logs.
- [ ] I can map a container port to a host port and explain which side of `-p` is which.
- [ ] I have written a `Dockerfile` from scratch, built it, and run it.
- [ ] I can explain what `docker rm` removes and what it does not.
- [ ] I can answer every Level 1 question in `interview-questions.md` out loud, without notes.

## Common traps this week

- Confusing `docker rm` (removes containers) with `docker rmi` (removes images).
- Writing `-p 3000` and expecting it to publish port 3000. It needs both sides: `-p 3000:3000`.
- Thinking a stopped container is gone. It is still on disk until you remove it, which is why
  `docker ps -a` shows a long graveyard after a few days of practice.
- Using `latest` as if it were a version. It is just a default tag name with no guarantees.

---

Next: [Week 02 - Images and Dockerfiles](../week-02-images-and-dockerfiles/README.md)
