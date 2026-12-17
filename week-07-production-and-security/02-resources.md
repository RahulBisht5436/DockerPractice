# Week 07 Resources - Production Readiness and Security

## Videos

Container security talks date faster than build talks, because the defaults move. Where a talk is a
few years old, the *reasoning* is what to take from it; check the flags against the current docs.

### 1. Running with Scissors - Liz Rice
- **Channel**: DockerCon / KubeCon conference recordings
- **Find it**: https://www.youtube.com/results?search_query=Liz+Rice+Running+with+Scissors
- **Level**: Intermediate
- **Why**: The canonical live demonstration of why a container is not a security boundary, and of
  what an attacker does with the Docker socket. Watch it before exercise 1, part C.
- **One thing to carry with you**: every escalation shown is the API working as designed. There is no
  exploit to patch.

### 2. Docker Security Best Practices - Bret Fisher
- **Channel**: Bret Fisher Docker and DevOps
- **Find it**: https://www.youtube.com/results?search_query=Bret+Fisher+docker+security+best+practices
- **Level**: Beginner to intermediate
- **Why**: A practical pass through non-root users, capabilities, read-only filesystems and the
  socket, from someone who runs this in production rather than in a slide deck.

### 3. Anything on cgroup v2 and container resource limits
- **Find it**: https://www.youtube.com/results?search_query=cgroup+v2+container+memory+limits+oom
- **Level**: Intermediate to advanced
- **Why**: Exercise 2 reads `memory.events` and `cpu.stat` directly. Seeing someone walk the cgroup
  filesystem once makes those files stop looking like trivia.

Search links rather than video IDs, deliberately: a dead link is worse than a search that finds the
current version of the talk.

## Official documentation (read these properly)

| Topic | Link |
| --- | --- |
| Docker engine security overview | https://docs.docker.com/engine/security/ |
| Rootless mode | https://docs.docker.com/engine/security/rootless/ |
| User namespace remapping | https://docs.docker.com/engine/security/userns-remap/ |
| Seccomp profiles | https://docs.docker.com/engine/security/seccomp/ |
| AppArmor profiles | https://docs.docker.com/engine/security/apparmor/ |
| Runtime resource constraints (memory, CPU, PIDs) | https://docs.docker.com/engine/containers/resource_constraints/ |
| `docker run` reference, including restart policies | https://docs.docker.com/reference/cli/docker/container/run/ |
| `HEALTHCHECK` in the Dockerfile reference | https://docs.docker.com/reference/dockerfile/#healthcheck |
| Compose file reference (`read_only`, `cap_drop`, `tmpfs`, `healthcheck`, `deploy`) | https://docs.docker.com/reference/compose-file/services/ |
| Compose merge and override semantics, including `!reset` | https://docs.docker.com/reference/compose-file/merge/ |
| Compose secrets | https://docs.docker.com/compose/how-tos/use-secrets/ |
| Configure logging drivers | https://docs.docker.com/engine/logging/configure/ |
| The `local` logging driver | https://docs.docker.com/engine/logging/drivers/local/ |
| Build attestations (SBOM and provenance) | https://docs.docker.com/build/metadata/attestations/ |
| SLSA provenance attestation | https://docs.docker.com/build/metadata/attestations/slsa-provenance/ |
| Docker Scout | https://docs.docker.com/scout/ |

The four to read end to end are **Docker engine security overview**, **Runtime resource
constraints**, **Compose merge and override semantics** and **Compose secrets**. The merge page in
particular: exercise 4 loses an hour to `!reset` behaviour that is documented there in one paragraph.

## Beyond Docker

| Topic | Link | Why |
| --- | --- | --- |
| `capabilities(7)` man page | https://man7.org/linux/man-pages/man7/capabilities.7.html | The authoritative list, and the bounding-set rules in section 3 |
| cgroup v2 admin guide | https://docs.kernel.org/admin-guide/cgroup-v2.html | What `memory.events`, `cpu.stat` and `pids.current` actually mean |
| OWASP Docker Security Cheat Sheet | https://cheatsheetseries.owasp.org/cheatsheets/Docker_Security_Cheat_Sheet.html | A short, opinionated checklist that agrees with most of this week |
| CIS Docker Benchmark | https://www.cisecurity.org/benchmark/docker | The audit standard your organisation is probably measured against |
| Trivy documentation | https://trivy.dev/latest/docs/ | Scanning, SBOM generation, `--ignore-unfixed`, the ignore file format |
| Trivy ignore file reference | https://trivy.dev/latest/docs/configuration/filtering/ | `statement`, `expired_at` and `paths`, used in exercise 5 |
| CycloneDX | https://cyclonedx.org/ | The SBOM format Trivy emits |
| SPDX | https://spdx.dev/ | The SBOM format BuildKit emits |
| SLSA | https://slsa.dev/ | What a provenance attestation is claiming, and the levels |
| `tini` | https://github.com/krallin/tini | What `init: true` runs, and the zombie-reaping problem it solves |
| Docker socket proxy | https://github.com/Tecnativa/docker-socket-proxy | The cheap alternative to handing an agent the raw socket |
| Node `--max-old-space-size` | https://nodejs.org/api/cli.html#--max-old-space-sizesize-in-megabytes | The flag that makes Node respect a container memory limit |
| Postgres `initdb` behaviour in the official image | https://hub.docker.com/_/postgres | Why rotating a secret file does not change the password |

## Suggested media diet for this week

1. The **Docker engine security overview** (20 minutes), before exercise 1.
2. Liz Rice's talk (40 minutes), after exercise 1 part B and before part C.
3. **Runtime resource constraints** (20 minutes), before exercise 2.
4. The `HEALTHCHECK` reference and the Compose `healthcheck` keys (15 minutes), before exercise 3.
5. **Compose secrets** and **Compose merge** (20 minutes), before exercise 4.
6. The **Trivy filtering** page (10 minutes), before exercise 5 part 6.
7. The OWASP cheat sheet (15 minutes), at the end of the week, as a check on what you now disagree
   with.

Everything else is reference material for when you need it.
