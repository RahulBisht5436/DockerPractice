# Docker Practice
8-week Docker learning path: hands-on practice questions and implementation exercises, from basics (images, containers) to advanced topics (compose, networking, volumes, production workflows).
<img width="1200" height="675" alt="docker-course-cover" src="https://github.com/user-attachments/assets/750566d9-59f4-450f-aab9-a11216533beb" />

## Weeks

| Week | Topic | Status |
| --- | --- | --- |
| 01 | [Foundations](week-01-foundations/README.md) | Written |
| 02 | [Images and Dockerfiles](week-02-images-and-dockerfiles/README.md) | Written |
| 03 | [Data and Storage](week-03-data-and-storage/README.md) | Written |
| 04 | [Networking](week-04-networking/README.md) | Written |
| 05 | [Docker Compose](week-05-docker-compose/README.md) | Written |
| 06 | [Advanced Builds: multi-stage, base images, multi-architecture](week-06-advanced-builds/README.md) | Written |
| 07 | [Production Readiness and Security](week-07-production-and-security/README.md) | Written |
| 08 | [CI/CD and Capstone](week-08-cicd-and-capstone/README.md) | Written |

Every week has the same shape: `README.md`, concepts, resources, a cheatsheet, interview questions at
three levels, exercises with acceptance criteria, and solutions with real measured output.

The scope and outcomes for every week are in [COURSE-PLAN.md](COURSE-PLAN.md).

## How to use it

Start at [Week 01](week-01-foundations/README.md) and work forward. The weeks build on each other
deliberately: Week 08's capstone deploys Week 07's hardened stack, running Week 06's image, built
from the application Week 05 wired together.

**Every number in the solutions was measured**, on Docker Desktop with the WSL 2 backend. Each
solution folder has a `commands.sh` that reproduces the result and an `explanation.md` with the
reasoning, the real output and the mistakes people make. Where a number depends on hardware or on a
vulnerability database, the solution says so - compare ratios and shapes, not absolute values.

A theme runs through the exercises: each week has at least one **measurement** exercise and one
**diagnosis** exercise, and several results contradict widely repeated advice. Those are the ones
worth running yourself rather than reading.
