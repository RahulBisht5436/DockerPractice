# Exercise 4 - Explanation

## Task 1: `create` then `start`

`docker run` is a convenience that bundles `pull` (if needed) + `create` + `start`. Splitting them
shows the state machine from `01-concepts.md` section 6: a container exists in `Created` state with a
writable layer, a configuration and an ID, but no running process.

This matters in practice because it separates two kinds of failure. A `create` failure is a
configuration problem (bad image reference, invalid flag, port conflict, missing volume). A `start`
failure is a process problem (the entrypoint does not exist or exits). When you see exit code 125 from
`docker run`, the daemon failed before the container ever ran; 126 and 127 mean the container was
created and the command could not be executed.

## Task 2: `stop` versus `kill`, and why timing is the lesson

Three different results, and the differences are the whole point.

**`docker stop` on `sleep 300` takes about 10 seconds.** `stop` sends `SIGTERM`, waits the grace period
(10 seconds by default), then sends `SIGKILL`. BusyBox `sleep` does not install a `SIGTERM` handler and
does not terminate on it when it is PID 1, so the full grace period elapses. The exit code is 137
(128 + 9, i.e. `SIGKILL`).

An important kernel detail behind this: **PID 1 is special.** The kernel does not apply default signal
dispositions to PID 1, so a process that has no explicit handler simply ignores `SIGTERM` when it runs
as PID 1, where the same process would die instantly as PID 4000. This is why "it works when I run it
directly but ignores SIGTERM in a container" is a real and confusing bug.

**`docker kill` is immediate.** `SIGKILL` is not deliverable to a handler and cannot be blocked, even by
PID 1. Nothing gets to clean up: no connection draining, no buffer flush, no deregistration.

**`docker stop` on the starter app is fast.** `server.js` installs a `SIGTERM` handler that calls
`server.close()` and exits. `docker logs` shows `SIGTERM received, closing server`. This is what a
well-behaved containerized process looks like, and it is the difference between a deploy that drops
requests and one that does not.

Scale the consequence: if a service takes 10 seconds to die on every deploy because it ignores
`SIGTERM`, and you run 40 replicas and deploy 5 times a day, you are deliberately hard-killing 200
processes a day mid-request. That shows up in dashboards as unexplained 502s and "flaky" tests.

Useful variants:

```bash
docker stop -t 30 NAME          # longer grace period for slow-draining services
docker kill -s SIGHUP NAME      # send a specific signal, e.g. to trigger a config reload
```

## Task 3: Exit codes

```bash
docker run --name exiter alpine sh -c 'exit 42'
docker inspect -f '{{.State.ExitCode}}' exiter    # 42
```

The container's exit code is PID 1's exit code. This is how CI systems decide whether a containerized
test run passed, and it is why your test command must propagate its exit status rather than swallowing
it.

The exit codes you should recognise on sight:

| Code | Meaning | Typical cause |
| --- | --- | --- |
| 0 | Success | Normal completion |
| 1 | General application error | Unhandled exception, failed assertion |
| 125 | The Docker daemon itself failed | Bad flag, image not found, port conflict |
| 126 | Command found but not executable | Missing execute bit, wrong shebang, CRLF line endings on an entrypoint script |
| 127 | Command not found | Binary absent from the image (e.g. `bash` in Alpine) |
| 128+N | Killed by signal N | 130 = SIGINT (Ctrl-C), 137 = SIGKILL, 143 = SIGTERM |

The 126 case caused by CRLF line endings is worth remembering specifically: an entrypoint script edited
on Windows and committed with `\r\n` fails inside a Linux container with a baffling
`exec format error` or "not found" message, because the shebang line becomes `#!/bin/sh\r`.

## Task 4: The OOM kill

```bash
docker run --name hog -m 32m alpine sh -c 'tail /dev/zero'
docker inspect -f 'exit={{.State.ExitCode}} oom={{.State.OOMKilled}}' hog
```

`tail /dev/zero` reads an infinite stream of null bytes into memory. With `-m 32m` the cgroup memory
limit is reached in moments and the kernel's OOM killer terminates the process with `SIGKILL`, giving
exit code 137 and `OOMKilled: true`.

Why this matters more than it looks:

- **137 is ambiguous on its own.** It means `SIGKILL`, which could be an OOM kill *or* a stop that
  exceeded its grace period. `.State.OOMKilled` is how you tell them apart, and it is the first thing
  to check in that investigation (see interview question 12).
- **Without `-m`, there is no container limit at all.** A leaking container then competes with the host
  and the kernel may kill something else entirely, such as the database or the SSH daemon. Setting
  limits is a *blast radius* control, not a tuning exercise.
- **Runtime awareness is a separate problem.** A JVM or Node process must be told about the cgroup
  limit, or it will size its heap based on host memory and get killed while believing it has plenty of
  headroom. Modern JVMs are container-aware by default; older ones need
  `-XX:+UseContainerSupport`, and Node needs `--max-old-space-size` to be set sensibly.

## Task 5: Restart policies

```bash
docker run -d --restart unless-stopped ... && docker exec resilient kill 1
```

Killing PID 1 from inside stops the container; the restart policy then brings it back, and
`.RestartCount` increments.

The four policies:

| Policy | Behaviour |
| --- | --- |
| `no` (default) | Never restart |
| `on-failure[:N]` | Restart only on a non-zero exit, optionally at most N times |
| `always` | Restart on any exit, and start the container when the daemon starts |
| `unless-stopped` | Like `always`, but do not resurrect a container you explicitly stopped |

`unless-stopped` is usually the right choice for long-running local services: it survives a machine
reboot but respects an operator's deliberate `docker stop`. `always` will restart a container you
stopped on purpose after a daemon restart, which is surprising and occasionally dangerous.

Docker applies exponential backoff between restarts to avoid hot-looping. And the important caveat: a
restart policy is a *bandaid for transient faults*, not a fix for a crash loop. A container restarting
every 20 seconds with no alerting is an outage that looks like uptime. Week 07 pairs restart policies
with health checks so that "running" and "healthy" stop being the same thing.

## Task 6: Cleanup

```bash
docker ps -a --filter "status=exited" --format '{{.Names}}'
docker container prune -f
```

`docker container prune` removes all stopped containers. The alternative one-liner
`docker rm $(docker ps -aq -f status=exited)` works too but breaks when the list is empty, especially in
PowerShell. Prefer `prune` in scripts.

## Common mistakes

| Mistake | Symptom | Fix |
| --- | --- | --- |
| Assuming `docker stop` is instant | Deploys feel slow | The app must handle `SIGTERM` |
| Reading 137 as "out of memory" automatically | Wrong diagnosis | Check `.State.OOMKilled` |
| Running production containers with no memory limit | One leak takes down the host | Set `--memory` |
| Using `--restart always` to mask a crash loop | Hidden outage | Fix the crash, add health checks and alerting |
| `docker rm` on a running container | "container is running" error | `docker stop` first, or `rm -f` |
