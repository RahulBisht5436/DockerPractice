# Week 07 - Production Readiness and Security

> The image works. Now make it safe to run, safe to operate, and honest about its health.

Week 06 produced a small, patched, digest-pinned, non-root image. This week starts by running that
image in a stack that would pass code review, pointing eleven ordinary attacker actions at it, and
watching ten of them succeed. Everything after that is closing them, one measured control at a time.

## Who this week is for

Anyone who can build a good image (Week 06) and run a multi-service stack (Week 05), and who is now
responsible for that stack when it is running, failing, leaking or being attacked.

## Learning outcomes

By the end of this week you should be able to:

1. Run containers as non-root with `cap_drop: [ALL]`, `no-new-privileges` and a read-only root
   filesystem plus `tmpfs`, and state precisely which attack each control prevents.
2. Explain why the Docker socket is root-equivalent, and what rootless Docker and a socket proxy
   change about that.
3. Size memory, CPU and PID limits from measured usage, and tell a container OOM kill, a V8 heap
   exhaustion and a CPU throttle apart from the evidence each leaves.
4. Write a `HEALTHCHECK` whose timing you can defend, distinguish liveness from readiness, and say
   what Docker Engine does and does not do with the result.
5. Configure restart policies, predict the back-off, and recognise the crash loop that never backs
   off.
6. Deliver runtime secrets as files rather than environment variables, rotate one, and describe
   exactly what that mechanism does and does not protect against.
7. Configure log rotation, shut down gracefully under load, and keep PID 1 signal handling intact.
8. Scan images, generate and read an SBOM, and write a triage note that a reviewer could check -
   rather than chasing a zero that an ignore file can fake.

## Time budget

Roughly 10 to 12 hours.

- Reading `01-concepts.md`: 2.5 hours
- Videos from `02-resources.md`: 1 hour
- Exercises 1 to 5: 5 to 6 hours (exercise 2 is the longest: load tests, OOM runs, a 20 MB log flood)
- Solutions and interview questions: 1.5 hours

## Prerequisites

- Weeks 01 to 06 completed. Week 05's stack and Week 06's images are both used directly.
- About 3 GB of free disk and 3 GB of memory for Docker Desktop. Exercise 2 deliberately runs
  containers out of memory; each experiment is capped at 128 MB, so none of them can take the VM
  down.
- Internet access (base images, and exercise 1's egress probe).
- Week 06's `w6-trivy-cache` volume, if you have it, saves a database download in exercise 5.
- **Windows users**: the scripts are bash. Run them from Git Bash or WSL.

## Files in this folder

| File | What it is for |
| --- | --- |
| [01-concepts.md](01-concepts.md) | Users and capabilities, read-only rootfs, the socket, limits and OOM, health, restarts, signals, secrets, logging, scanning |
| [02-resources.md](02-resources.md) | Videos, the official security documentation, and the standards worth knowing |
| [03-cheatsheet.md](03-cheatsheet.md) | Every flag, Compose key and diagnostic command used this week |
| [interview-questions.md](interview-questions.md) | Level 1, 2 and 3 questions on running containers in production |
| [exercises/](exercises/) | The `week07-jobs` app, the base stack, and five exercises |
| [solutions/](solutions/) | Worked solutions with real measured output |

## Suggested order

1. Read `01-concepts.md` sections 1 to 5 (users, capabilities, read-only rootfs, the socket), then do
   exercise 1. Do this one first whatever else you skip; the rest of the week runs on its stack.
2. Read sections 6 to 8 (memory and OOM, CPU and throttling, PIDs), then do exercise 2.
3. Read sections 9 to 11 (health, restarts, signals and shutdown), then do exercise 3.
4. Read section 12 (secrets), then do exercise 4.
5. Read sections 13 and 14 (logs and metrics, scanning and SBOMs), then do exercise 5.
6. Read section 15 and work through the interview questions.

## Completion checklist

- [ ] I can name an attack that `USER node` stops, and three it does not.
- [ ] I can explain why capabilities matter for a container that already runs as non-root.
- [ ] I know why a root process with no capabilities still rewrote `/etc/passwd`, and what fixed it.
- [ ] I can say in one paragraph what I am agreeing to when a vendor's agent wants the Docker socket.
- [ ] I sized a memory limit from a measured peak rather than a round number.
- [ ] I can tell an OOM kill from a V8 heap exhaustion by looking at the exit code and the logs.
- [ ] I know why Node's default heap ceiling ignores the container's memory limit.
- [ ] I can compute how long my healthcheck takes to notice a failure, and say what Docker then does.
- [ ] I can explain the difference between liveness and readiness with an example where restarting
      would have made things worse.
- [ ] I know which crash loop never triggers restart back-off.
- [ ] I proved that a password in `environment:` is readable from four different places.
- [ ] I rotated a secret and know why changing the file alone was not enough.
- [ ] My containers shut down in seconds with no dropped requests, and I know why `sh -c` breaks that.
- [ ] I know that `json-file` does not rotate by default, and I measured what that costs.
- [ ] I wrote a triage note where every row has a decision a reviewer could check.
- [ ] I know why an ignore file did not turn the gate green, and what did.

## Common traps this week

- Treating "runs as non-root" as the end of hardening rather than the first step.
- Adding `cap_drop: [ALL]` without `read_only`, and assuming a root process is now contained.
- Mounting the Docker socket into anything, including monitoring agents and CI runners.
- Sizing limits from round numbers instead of measured peaks.
- Assuming Node, the JVM or Postgres read the container's memory limit. None of them do by default.
- Reading exit 137 as "the app crashed" rather than "something sent SIGKILL".
- A `HEALTHCHECK` that tests the process rather than the dependency the request needs.
- Expecting Docker Engine to restart an `unhealthy` container. It does not.
- `restart: always` on a container that crashes slowly, where back-off never engages.
- Wrapping the entrypoint in `sh -c`, so the application never sees SIGTERM.
- Leaving `json-file` unrotated on a chatty service.
- Putting a secret in `environment:` and believing `docker inspect` is a privileged view.
- Rotating a secret file and expecting the database to notice.
- Generating a `.trivyignore.yaml` from the scan output, which suppresses everything and reads nothing.
- Believing a config scanner that says "clean" without checking which files it read.

---

Previous: [Week 06 - Advanced Builds](../week-06-advanced-builds/README.md) |
Next: [Week 08 - CI/CD and Capstone](../week-08-cicd-and-capstone/README.md)
