# Exercise 2 - Explanation

## Why this exercise exists

Running containers is easy. The skill that distinguishes people who can actually operate containers is
*observation*: knowing which command answers which question. Build the reflex now, because from Week 03
onwards the failures get more interesting and guessing stops working.

## Task 1: Logs

`docker logs web` shows Nginx's access and error output. The reason you see anything at all is that the
official Nginx image symlinks `/var/log/nginx/access.log` to `/dev/stdout` and the error log to
`/dev/stderr`. That is a deliberate design choice by the image authors so that the container follows the
Twelve-Factor logging model (https://12factor.net/logs).

This is the single most useful thing to understand about container logging: **`docker logs` shows only
what PID 1 wrote to stdout/stderr.** An application that writes to a log file inside the container
produces an empty `docker logs`, which is the usual reason for "my container has no logs." The fix is
always to change the application's log destination, not to go fishing in the container's filesystem.

`-f` follows, `--tail N` limits the backlog, `--since 10m` windows by time, `-t` adds timestamps.
`docker logs -f --tail 50` is the combination you will use most.

## Task 2: Getting inside

```bash
docker exec -it web sh
```

`-i` keeps stdin open, `-t` allocates a pseudo-TTY. Without both you get a non-interactive session that
behaves oddly.

Use `sh` for Alpine-based images (they ship BusyBox `ash`, not bash) and `bash` for Debian/Ubuntu-based
ones. If `bash` is missing you get exit code 127; that is scenario C of exercise 5.

Key files in the Nginx image:
- Config: `/etc/nginx/nginx.conf` and `/etc/nginx/conf.d/default.conf`
- Document root: `/usr/share/nginx/html`

Editing `index.html` from inside works, and the change is visible immediately because Nginx serves it
from disk on each request. Note what you just did, though: you made an **undocumented, unreproducible
change to a running container**. That is exactly the configuration drift containers were supposed to
eliminate. In real work, the change belongs in the image or in a mounted volume. "Don't `exec` into
production to fix things" is a cultural rule for this reason, and it is worth being able to articulate.

## Task 3: Finding the IP with a template

```bash
docker inspect -f '{{.NetworkSettings.IPAddress}}' web
```

`docker inspect` outputs a large JSON document. Reading it all to find one field is slow, and in a
script it is unusable. `-f` (or `--format`) applies a Go template.

Important subtlety: `.NetworkSettings.IPAddress` is only populated for containers on the **default
bridge** network. Once you attach a container to a user-defined network (Week 04), that top-level field
is empty and the address lives under `.NetworkSettings.Networks.<networkname>.IPAddress`. The
range-based form in `commands.sh` works in both cases, which is why it is the safer idiom:

```bash
docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}} {{end}}' web
```

Also worth internalising: you will rarely use a container IP directly. Container IPs are ephemeral and
change on every recreation. Service discovery by name is the correct mechanism.

## Task 4: Processes

- `docker top web` asks the **daemon** for the container's processes, shown with host PIDs. It needs no
  tools inside the container, which is why it works even on distroless images that have no shell.
- `docker exec web ps aux` runs `ps` **inside** the container, showing container PIDs (your app as PID 1).

The same process therefore has two different PIDs depending on which namespace you look from. That is
the PID namespace made visible, and it is a nice thing to be able to demonstrate in an interview.

## Task 5: `docker stats`

`docker stats --no-stream` gives a one-shot snapshot of CPU, memory, network and block I/O. The memory
column shows `used / limit`, where the limit is the host's total memory unless you set `--memory`. A
container with no limit showing "1.2GiB / 15.6GiB" is not using 8 percent of its allowance; it has no
allowance, and that is a production risk (Week 07).

`docker stats` reads from cgroups. It is fine for ad-hoc checks and useless as monitoring, because it
has no history and no alerting. Real observability is a Week 07 topic.

## Task 6: `docker diff`

```
C /usr/share/nginx/html
C /usr/share/nginx/html/index.html
C /run
A /run/nginx.pid
```

- `A` = added, `C` = changed, `D` = deleted, relative to the image's layers.
- `C` on the parent directory appears because changing a file also changes its directory's metadata.
- `/run/nginx.pid` was added by Nginx at startup.

`docker diff` is a genuinely useful diagnostic: it tells you what a container has written outside of
volumes, which is how you discover that an application is quietly writing gigabytes of cache or logs
into its writable layer.

## Task 7: Why the edit disappeared

`docker rm -f web` deleted the container, including its writable layer, which is where your modified
`index.html` lived. The image was never touched: images are read-only. A new container from the same
image therefore starts from the same pristine state.

This is the mechanism behind two of the most important properties of containers:

1. **Reproducibility.** Every container from an image starts identical. No snowflakes.
2. **Statelessness by default.** If you want data to survive, you must say so explicitly, with a volume
   or bind mount. Week 03 is entirely about this.

It is also the mechanism behind the most common beginner disaster: running a database in a container
with no volume, then recreating the container and losing everything.

## Common mistakes

| Mistake | Why it happens | Fix |
| --- | --- | --- |
| `docker exec -it web bash` fails | Alpine images have no bash | Use `sh` |
| `docker exec` on a stopped container | `exec` requires a running process | `docker start` first, or use `--entrypoint` |
| Reading all of `docker inspect` | Habit | Learn three `-f` templates |
| Using the container IP to connect from the host | It is on an internal bridge network | Publish a port, or use a shared network |
| Expecting `docker logs` to show a log file | App logs to a file | Configure the app to log to stdout |
