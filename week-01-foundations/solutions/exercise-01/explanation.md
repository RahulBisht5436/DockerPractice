# Exercise 1 - Explanation

## Task 1: `hello-world`

The image is about 20 KB and contains a single statically linked binary. Its output describes exactly
the flow from `01-concepts.md` section 4: the CLI contacted the daemon, the daemon did not have the
image, pulled it from Docker Hub, created a container from it, and streamed the output back.

`--rm` matters here. Without it you accumulate a stopped container every time you run it, which is why
beginners' `docker ps -a` fills up with dozens of dead `hello-world` entries within a week.

## Task 2: Nginx with a published port

```bash
docker run -d --name web -p 8080:80 nginx:1.27-alpine
```

Three deliberate choices:

- **`-d`** because Nginx is a long-running foreground process. Without `-d` your terminal is occupied
  and `Ctrl-C` would signal the container.
- **`--name web`** because referring to containers by truncated IDs is miserable. Names are also how
  containers find each other by DNS once you use user-defined networks (Week 04).
- **`nginx:1.27-alpine`** rather than `nginx:latest` or `nginx`. Pinning a real tag is the habit; see
  interview question 13. The `-alpine` variant is roughly 50 MB versus about 190 MB for the Debian
  based default.

`-p 8080:80` is `host:container`. Nginx listens on 80 inside its own network namespace; the host
forwards 8080 to it. Nothing about the container changed; only the host's packet routing did.

**Why Nginx stays running and `hello-world` did not**: Nginx's default command runs the master process
in the foreground (`nginx -g daemon off;`). A container lives as long as PID 1.

## Task 3: Interactive Alpine

`docker run --rm -it alpine sh` gives you a shell. What you should have noticed:

- `ls /` shows a complete, normal-looking Linux filesystem (`bin`, `etc`, `usr`, `var`). That is the
  image's root filesystem, assembled from its layers by the storage driver. It is not your host's `/`.
- `ps aux` shows one or two processes, with your shell as PID 1. This is the PID namespace. The host's
  hundreds of processes are invisible.
- `hostname` returns a 12-character hex string: the container ID, courtesy of the UTS namespace.

Typing `exit` terminates the shell, which is PID 1, so the container stops. With `--rm` it is also
removed. Nothing is leaking; this is the designed behaviour.

## Task 4: One-shot container

```bash
docker run --rm alpine date
```

`date` replaces the image's default `CMD`. Everything after the image name is the command to run inside
the container, which is why this does not need any special syntax. The container exits when `date`
exits, in milliseconds. This pattern (ephemeral container, one command, auto-removed) is the backbone
of containerized CI jobs.

## Task 5: The port conflict

```
docker: Error response from daemon: driver failed programming external connectivity on endpoint web2:
Bind for 0.0.0.0:8080 failed: port is already allocated.
```

**Root cause**: a host port can be bound by exactly one listener. `web` already holds 8080 on the host.
Note what is *not* conflicting: both containers are perfectly happy to listen on container port 80,
because each has its own network namespace and therefore its own port space. Only the host side is
contended.

This is the first hint of why you eventually stop publishing ports for internal services at all. In a
Compose stack (Week 05) services talk to each other over a shared network by service name, and only the
public entry point gets a published port.

## Stretch: `127.0.0.1:8081:80` versus `8081:80`

- `-p 8081:80` binds `0.0.0.0:8081`, i.e. every interface on the host. Anyone who can reach your
  machine on the network can reach the container.
- `-p 127.0.0.1:8081:80` binds the loopback interface only, so only processes on the host can reach it.

For local development dependencies, especially databases with default credentials, the loopback form
is the correct default. On a laptop joined to a coffee-shop or office network, publishing a
password-less Postgres on `0.0.0.0` is a real exposure, and this is a finding that turns up in security
reviews of developer tooling.

## Common mistakes

| Mistake | Symptom | Fix |
| --- | --- | --- |
| `-p 80:8080` (reversed) | Connection refused on 8080 | Host first: `-p 8080:80` |
| `-p 8080` | Nothing published | Both sides required |
| Forgetting `-d` | Terminal hangs, `Ctrl-C` kills the container | Add `-d` for long-running services |
| Using `nginx` with no tag | Non-reproducible | Pin `nginx:1.27-alpine` |
| Forgetting `--rm` on throwaways | `docker ps -a` graveyard | Add `--rm`, or `docker container prune` |
