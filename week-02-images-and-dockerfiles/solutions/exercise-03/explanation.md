# Exercise 3 - Explanation (verified output)

## Part A: the four combinations, actually run

These are measured outputs, not predictions.

| Dockerfile | `docker run IMG` | `docker run IMG world` | Image config |
| --- | --- | --- | --- |
| `CMD ["echo","hello"]` | `hello` | **error**: `exec: "world": executable file not found in $PATH` | `ep=[] cmd=[echo hello]` |
| `ENTRYPOINT ["echo","hello"]` | `hello` | `hello world` | `ep=[echo hello] cmd=[]` |
| `ENTRYPOINT ["echo"]` + `CMD ["hello"]` | `hello` | `world` | `ep=[echo] cmd=[hello]` |
| neither | *(nothing)* | **error**: `exec: "world": executable file not found` | `ep=[] cmd=[/bin/sh]` |

### Reading each row

**Row 1, `CMD` only.** Run-time arguments **replace `CMD` entirely**. `docker run IMG world` therefore
means "run the program `world`," which does not exist. This is the single most common surprise, and it is
why `docker run myapi --port 8080` fails with "executable file not found" on a `CMD`-only image: Docker
is trying to execute `--port` as a binary.

**Row 2, `ENTRYPOINT` only.** Run-time arguments are **appended**, producing `echo hello world`. The
entrypoint is fixed and the user can only add to it. Useful when the image must always run one specific
program, with no override path short of `--entrypoint`.

**Row 3, `ENTRYPOINT` + `CMD`.** The entrypoint is the executable; `CMD` is the **default argument** and
is replaced by whatever the user passes. `docker run IMG world` gives `echo world`. This is the pattern
that makes a container feel like a native CLI, and it is why `docker run hadolint/hadolint --version`
behaves like hadolint.

**Row 4, neither.** The base image's config is inherited. `alpine`'s default is `/bin/sh`, which with no
TTY reads EOF and exits immediately with no output, exactly as in Week 01 exercise 5 scenario A.

### The mental model that makes this stick

```
final command = ENTRYPOINT + (run-time args if given, else CMD)
```

`ENTRYPOINT` is the verb, `CMD` is the default object, and the user can swap the object but not the verb.
Only `--entrypoint` changes the verb.

## Part B: the signal bug, measured

| | Exec form `CMD ["node","server.js"]` | Shell form `CMD node server.js` |
| --- | --- | --- |
| `docker stop` duration | under 1 second | about 10 seconds |
| `SIGTERM received` in logs | yes | no |
| Exit code | 0 | 137 |
| PID 1 inside the container | `node` | `/bin/sh` |

### Why

`docker stop` sends `SIGTERM` to **PID 1 only**.

- **Exec form**: `node` is PID 1. Your handler runs, `server.close()` drains connections, the process
  exits 0.
- **Shell form**: the command becomes `/bin/sh -c "node server.js"`, so `sh` is PID 1 and `node` is its
  child. `sh` receives `SIGTERM` and does not forward it. Node never learns it should stop. Ten seconds
  later the runtime escalates to `SIGKILL`, killing both. Exit code 137 = 128 + 9.

Confirm PID 1 yourself:

```bash
docker exec CONTAINER ps -o pid,comm
```

### Why this is a production bug and not a detail

Every deployment stops containers. If each takes the full grace period and is then hard-killed:

- In-flight HTTP requests are dropped, surfacing as intermittent 502s during deploys.
- Database transactions are abandoned rather than rolled back cleanly.
- Message consumers do not acknowledge or re-queue, so messages are lost or redelivered.
- Instances do not deregister from load balancers, so traffic is routed to dead containers for seconds.

These present as "flaky deploys" and are frequently misattributed to the load balancer or the
orchestrator. The root cause is two square brackets in a Dockerfile.

### When you genuinely need a shell

Sometimes you need variable expansion at start time:

```dockerfile
# WRONG: sh stays as PID 1, signals do not reach node
ENTRYPOINT ["sh", "-c", "node server.js --port ${PORT}"]

# RIGHT: the exec builtin REPLACES the shell process, so node becomes PID 1
ENTRYPOINT ["sh", "-c", "exec node server.js --port ${PORT}"]
```

The `exec` builtin is the key detail and is almost always missing from examples online. The alternative
is to read environment variables inside the application (which the starter app does) and avoid the shell
entirely, which is cleaner.

Related: `docker run --init` inserts `tini` as PID 1, which forwards signals *and* reaps zombie
processes. Use it when your container legitimately spawns child processes. It solves zombie reaping,
which `exec` does not.

### `STOPSIGNAL`

Some programs define graceful shutdown on a different signal. Nginx treats `SIGQUIT` as "finish current
requests then exit" and `SIGTERM` as "exit now." For an Nginx image, `STOPSIGNAL SIGQUIT` makes
`docker stop` do the graceful thing. One line, and almost nobody knows it exists.

## Part C: the CLI image

```dockerfile
ENTRYPOINT ["python", "-u", "/app/report.py"]
CMD []
```

Verify:

```bash
docker run --rm week02-report:1.0                 # text report
docker run --rm week02-report:1.0 --help          # argparse usage
docker run --rm week02-report:1.0 --version       # report-tool 1.0.0
docker run --rm week02-report:1.0 --format json   # JSON
docker run --rm week02-report:1.0 --fail; echo $?  # 3
```

Three decisions worth defending in a review:

1. **`ENTRYPOINT` holds the interpreter and the script**, so every argument the user supplies goes to
   `argparse` rather than to Docker. Without this, `--help` is interpreted as a command to execute.
2. **`-u` for unbuffered output.** When stdout is a pipe rather than a TTY, Python buffers output in
   4 KB blocks, so a short-lived container can exit before anything is flushed and `docker logs` shows
   nothing. The same class of problem exists for other runtimes: `PYTHONUNBUFFERED=1` is the environment
   variable equivalent, and it is why so many Python Dockerfiles set it.
3. **`CMD []` rather than `CMD ["--help"]`.** Both are defensible. `CMD ["--help"]` makes a bare
   `docker run` self-documenting, which is friendlier for a tool nobody has seen before. `CMD []` makes a
   bare run do the useful thing. Pick based on whether the tool's default action is safe to run
   accidentally. For anything destructive, default to `--help`.

**The trade-off of `ENTRYPOINT`**: it makes `docker run IMG sh` stop working, because `sh` becomes an
argument to your script. This is why many application images use `CMD` alone: keeping a debugging shell
one command away is worth more than CLI ergonomics for a service nobody invokes with flags. Know the
trade-off and state which you chose and why.

## Common mistakes

| Mistake | Symptom | Fix |
| --- | --- | --- |
| `CMD` only, then passing flags | `exec: "--help": executable file not found` | Use `ENTRYPOINT` for the program |
| Shell form `CMD` | `docker stop` takes 10 s, exit 137 | Exec form |
| `ENTRYPOINT ["sh","-c","node app.js"]` | Signals still lost | Add `exec` before the command |
| `ENTRYPOINT` on an app image | `docker run img sh` no longer works | Use `CMD`, or `--entrypoint sh` to debug |
| No `-u` / `PYTHONUNBUFFERED` | No logs from a Python container | Add one of them |
| `CMD "node server.js"` (string, not array) | Treated as shell form | Use a JSON array of separate strings |
