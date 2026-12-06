# Exercise 5 - Explanation

Before the scenarios, the method. Debugging containers is a funnel with four stages, and you should
know which stage you are in at all times:

```mermaid
graph LR
    A["1. Does the container exist and what state is it in?<br/>docker ps -a"] --> B["2. What did the process say and how did it die?<br/>docker logs, .State.ExitCode"]
    B --> C["3. Is the configuration what I think it is?<br/>docker inspect, docker port"]
    C --> D["4. What does it look like from the inside?<br/>docker exec, or --entrypoint sh"]
```

Most people skip straight to stage 4 and start poking around inside the container. That works
eventually, but it is slow and it fails entirely when the container will not stay up. Go in order.

---

## Scenario A: The container exits immediately

**Symptom**: `docker ps` shows nothing. `docker ps -a` shows `Exited (0) 5 seconds ago`.

**Diagnosis**

```bash
docker logs broken-a                                    # empty
docker inspect -f '{{.State.ExitCode}}' broken-a        # 0
docker inspect -f '{{.Config.Cmd}}' node:20-alpine      # [node]
```

The exit code is **0**, which is the most important clue. Nothing crashed. The container did exactly
what it was told and then finished.

**Root cause in one sentence**: the `node:20-alpine` image's default command is the `node` REPL, and a
REPL with no TTY attached immediately reads end-of-input and exits cleanly, so PID 1 terminates and the
container stops with it.

**Why beginners find this confusing**: nothing is broken. There is no error message because there is no
error. The mental model "a container is a lightweight VM that boots and sits there" predicts a running
machine; the correct model, "a container is a process," predicts exactly what happened.

**Fixes**

1. `docker run -it node:20-alpine` - `-i` keeps stdin open and `-t` allocates a TTY, so the REPL has
   something to talk to. Useful for experimentation, useless as a service.
2. Give the container a real long-running foreground process. That is what `week01-app:1.0` does.

**The production version of this bug**, which is what interviewers actually care about: an application
configured to daemonize. Think `nginx` without `daemon off;`, Apache without `-DFOREGROUND`, or a Java
service started by a wrapper script that backgrounds the JVM and returns. The parent exits, so PID 1
exits, so the container dies, even though the "real" process would have worked fine. **Containers want
exactly one process in the foreground.** When you find yourself reaching for `sleep infinity` or
`tail -f /dev/null` to keep a container alive, you are papering over a design error.

---

## Scenario B: The port is not reachable

This scenario has four variants that produce an identical symptom from the outside: connection refused
or a hang. Distinguishing them quickly is the actual skill.

### B2 - Nothing was published

```bash
docker run -d --name broken-b1 week01-app:1.0
docker port broken-b1          # prints nothing at all
```

`docker port` is the fastest check: no output means no published ports. The container is running
happily, listening on port 3000 *inside its own network namespace*, which no host process can reach.

Note that the image's `EXPOSE 3000` did not help. `EXPOSE` is metadata. The only thing that creates a
host-to-container forwarding rule is `-p` at run time (or `ports:` in Compose).

### B3 - The mapping is reversed

```bash
docker run -d --name broken-b2 -p 3000:3003 week01-app:1.0
docker port broken-b2          # 3003/tcp -> 0.0.0.0:3000
```

Read that output carefully: Docker has faithfully forwarded host port 3000 to **container port 3003**,
where nothing is listening. The container listens on 3000. The forwarding rule exists, the host port is
bound, the connection is accepted and then nothing answers.

`docker port` output is the giveaway. If the container port on the left is not the port your app
actually listens on, you have reversed the mapping. Remember: `-p host:container`, same order as the
URL you would type, host first.

### B4 - The application binds to `127.0.0.1` inside the container

This is the interesting one, and the one that catches experienced engineers.

```bash
docker run -d --name broken-b3 -p 3004:3000 -e BIND_HOST=127.0.0.1 week01-app:1.0
docker logs broken-b3                       # "listening on http://127.0.0.1:3000" - it IS running
docker port broken-b3                       # 3000/tcp -> 0.0.0.0:3004 - mapping IS correct
docker exec broken-b3 wget -qO- http://127.0.0.1:3000/health   # works from inside!
curl http://localhost:3004                  # fails from the host
```

Everything looks right. The app is up, the logs are clean, the port mapping is correct, and the service
answers requests *from inside the container*. It is unreachable from the host anyway.

**Root cause in one sentence**: `127.0.0.1` inside the container refers to the container's own loopback
interface in its own network namespace, so a socket bound there is unreachable from the host's
forwarding rule, which arrives on `eth0`.

**The fix**: bind to `0.0.0.0` (all interfaces in that namespace), which is this app's default.

This failure is extremely common in real life because binding to localhost is the *correct, secure
default* for a process running directly on a host, where it prevents accidental network exposure. Move
that same process into a container and the same setting makes it unreachable. Frameworks that default
to localhost (Flask's development server, Rails, many Spring Boot `server.address` configurations,
Vite's dev server) all produce this exact ticket.

The reasoning that makes it click: the container's network namespace is a *separate machine* as far as
`127.0.0.1` is concerned. Your laptop's localhost and the container's localhost are two different
loopback interfaces that happen to share an address. The same insight explains why, in Week 04, a
container cannot reach a database on the host via `localhost`, and why `host.docker.internal` exists.

### A diagnostic order for "port not reachable"

```bash
docker ps                      # is it even running?
docker port NAME               # is anything published, and is the mapping the right way round?
docker logs NAME               # what address and port does the app say it bound to?
docker exec NAME wget -qO- http://127.0.0.1:PORT/health   # does it work from inside?
```

If it works from inside but not outside, it is either a missing/reversed `-p` or a localhost bind. Those
four commands resolve the overwhelming majority of cases in under a minute.

---

## Scenario C: Command not found

```bash
docker run --name broken-c alpine bash
# OCI runtime exec failed: exec: "bash": executable file not found in $PATH
docker inspect -f '{{.State.ExitCode}}' broken-c   # 127
```

**Exit code 127 means "command not found."** (126, by contrast, means "found but not executable.")

**Root cause in one sentence**: Alpine Linux ships BusyBox, which provides `/bin/sh` (`ash`), and does
not include GNU bash at all.

**Three fixes, with trade-offs**

1. **Use `sh`.** `docker run --rm alpine sh -c '...'`. Correct for Alpine. The cost is that BusyBox `ash`
   is not bash: no arrays, no `[[ ]]`, no `pipefail` in older versions, different `echo` behaviour. If
   your script uses bashisms with a `#!/bin/sh` shebang, it will fail in confusing ways on Alpine while
   working fine on Debian, where `/bin/sh` is dash but bash is also present.
2. **Use an image that has bash.** `debian:12-slim` is about 75 MB versus Alpine's 8 MB, and ships bash,
   glibc and a familiar package manager. For anything with native dependencies or complex shell scripts
   this is often the better engineering decision, and `-slim` variants keep the size reasonable.
3. **Install bash into the image.** `apk add --no-cache bash` in the Dockerfile. Legitimate when you
   genuinely need bash, but adding a package to every image in a fleet to support one script is a smell.

**The deeper lesson**: this is a *base image literacy* problem. Alpine's minimalism is not free, and the
missing-bash case is the gentlest way you will discover that. The harsher versions are musl libc
breaking native Node modules, Python packages having no musl wheels and compiling from source (turning a
30-second build into 10 minutes), and DNS resolution differences under musl. Week 06 covers base image
selection properly; for now, know that "smallest image" and "best image" are not synonyms.

---

## Write-up template

For each scenario you should have recorded four things. Compare yours:

| | Symptom | Revealing command | Root cause | Fix |
| --- | --- | --- | --- | --- |
| A | Exits instantly, no logs | `.State.ExitCode` = 0, `.Config.Cmd` = `[node]` | Default command is a REPL that reads EOF and exits | Run a long-running foreground process |
| B2 | Connection refused | `docker port` prints nothing | No port published; `EXPOSE` is only metadata | Add `-p 3000:3000` |
| B3 | Connection accepted, no response | `docker port` shows the wrong container port | Mapping reversed | `-p host:container` |
| B4 | Works inside, not outside | `docker logs` shows it bound to 127.0.0.1 | Bound to the container's loopback namespace | Bind `0.0.0.0` |
| C | Immediate failure | Exit code 127 | `bash` absent from Alpine | Use `sh`, or a Debian-based image |

If your root-cause sentences were vaguer than these ("it didn't work so I added `-p`"), that is the
thing to practise. Being able to state a root cause precisely is what makes you trustworthy during an
incident, and it is exactly what the senior-level interview questions are probing for.
