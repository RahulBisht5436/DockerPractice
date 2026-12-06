# Week 01 Cheatsheet - Core Docker CLI

Every command introduced this week, with only the flags that matter in practice.

## Environment and diagnostics

```bash
docker --version              # client version only
docker version                # client AND server versions (if server is missing, the daemon is down)
docker info                   # storage driver, cgroup version, kernel, resource totals
docker system df              # disk used by images, containers, volumes, build cache
docker events                 # live stream of daemon events, excellent for debugging
```

`docker version` failing with "cannot connect to the Docker daemon" means Docker Desktop is not
running, or on Linux your user is not in the `docker` group.

## Running containers

```bash
docker run IMAGE                        # create + start, attached to your terminal
docker run -d IMAGE                     # detached (background)
docker run -it IMAGE sh                 # interactive shell; -i keeps stdin open, -t allocates a TTY
docker run --rm IMAGE                   # auto-remove the container when it exits
docker run --name web IMAGE             # give it a stable name
docker run -p 8080:80 IMAGE             # publish HOST:CONTAINER
docker run -P IMAGE                     # publish all EXPOSEd ports to random host ports
docker run -e KEY=value IMAGE           # set an environment variable
docker run --env-file .env IMAGE        # load environment variables from a file
docker run -w /app IMAGE                # set the working directory
docker run -u 1000:1000 IMAGE           # run as a specific UID:GID
docker run --entrypoint sh IMAGE        # override the entrypoint (the key debugging trick)
docker run --memory=256m --cpus=0.5 IMAGE   # cgroup limits
docker run --restart unless-stopped IMAGE   # restart policy
```

The flag order matters: everything before the image name configures Docker, everything after the
image name is the command and arguments passed *into* the container.

```bash
docker run alpine echo hello     # 'echo hello' replaces the image's default CMD
docker run -d alpine sleep 60    # container lives 60 seconds, then PID 1 exits
```

## Listing and inspecting

```bash
docker ps                                   # running containers
docker ps -a                                # all containers, including stopped
docker ps -q                                # IDs only (useful for scripting)
docker ps --filter "status=exited"
docker ps --format '{{.Names}}\t{{.Status}}\t{{.Image}}'

docker inspect NAME                         # everything the daemon knows, as JSON
docker inspect -f '{{.State.Status}}' NAME
docker inspect -f '{{.State.ExitCode}}' NAME
docker inspect -f '{{.NetworkSettings.IPAddress}}' NAME
docker inspect -f '{{json .Config.Env}}' NAME

docker top NAME                             # processes inside the container
docker stats                                # live resource usage, all containers
docker stats --no-stream                    # one-shot snapshot
docker port NAME                            # published port mappings
docker diff NAME                            # files changed in the writable layer (A/C/D)
```

`docker inspect -f` uses Go templates. Learning three or four of these one-liners is worth more than
memorising the whole JSON structure.

## Logs

```bash
docker logs NAME
docker logs -f NAME                 # follow
docker logs --tail 100 NAME
docker logs --since 10m NAME
docker logs -t NAME                 # with timestamps
```

Important: `docker logs` only shows what PID 1 wrote to **stdout and stderr**. If your app writes to
a log file inside the container, `docker logs` shows nothing. Containerized applications should log
to stdout. This is point 11 of the Twelve-Factor App (https://12factor.net/logs) and it comes up in
interviews.

## Executing commands in a running container

```bash
docker exec -it NAME sh             # shell in an alpine-based image
docker exec -it NAME bash           # shell in a debian/ubuntu-based image
docker exec -it NAME /bin/sh -c 'ls -la /app'
docker exec -u root -it NAME sh     # as root, even if the container runs as another user
docker attach NAME                  # attach to PID 1's stdio (Ctrl-P Ctrl-Q to detach safely)
```

`exec` starts a *new* process; `attach` connects to the *existing* PID 1. Pressing `Ctrl-C` while
attached signals PID 1 and usually stops the container. `exec` is almost always what you want.

## Lifecycle

```bash
docker create IMAGE          # create without starting
docker start NAME
docker stop NAME             # SIGTERM, then SIGKILL after the grace period
docker stop -t 30 NAME       # 30-second grace period
docker kill NAME             # immediate SIGKILL
docker kill -s SIGHUP NAME   # send a specific signal
docker restart NAME
docker pause NAME            # freeze with the cgroup freezer
docker unpause NAME
docker rm NAME               # remove a stopped container
docker rm -f NAME            # kill and remove in one step
docker wait NAME             # block until it exits, then print the exit code
```

## Images

```bash
docker pull IMAGE:TAG
docker images                # or: docker image ls
docker image ls --digests    # show content digests
docker history IMAGE         # layers, sizes, and the instruction that created each one
docker inspect IMAGE
docker tag SOURCE TARGET     # add another name to the same image
docker rmi IMAGE             # remove an image
docker image prune           # remove dangling images
docker save -o out.tar IMAGE # export an image as a tarball
docker load -i out.tar       # import it again
```

`docker history` is the fastest way to find out why an image is 1.2 GB.

## Building (preview of Week 02)

```bash
docker build -t myapp:1.0 .
docker build -t myapp:1.0 -f path/to/Dockerfile .
docker build --no-cache -t myapp:1.0 .
docker build --progress=plain -t myapp:1.0 .    # show full build output
```

The trailing `.` is the **build context**, not an option. It is the directory sent to the daemon.

## Cleanup

```bash
docker container prune                 # all stopped containers
docker image prune                     # dangling images
docker image prune -a                  # all unused images
docker volume prune                    # unused volumes
docker network prune                   # unused networks
docker builder prune                   # build cache
docker system prune                    # containers + networks + dangling images + build cache
docker system prune -a --volumes       # everything unused, INCLUDING named volumes
```

Treat `docker system prune -a --volumes` as a loaded weapon. It deletes named volumes that no running
container is using, which includes your local database.

## Useful one-liners

```bash
# Stop and remove every container (nuclear option, local only)
docker rm -f $(docker ps -aq)

# Remove every image
docker rmi -f $(docker images -q)

# Follow the logs of the most recently started container
docker logs -f $(docker ps -lq)

# Find which container is using a port
docker ps --format '{{.Names}} {{.Ports}}' | Select-String 8080    # PowerShell
docker ps --format '{{.Names}} {{.Ports}}' | grep 8080             # bash

# Shell into an image whose entrypoint is broken
docker run --rm -it --entrypoint sh IMAGE

# Check what the image says it will run
docker inspect -f '{{.Config.Entrypoint}} {{.Config.Cmd}}' IMAGE
```

## PowerShell-specific notes (Windows)

- Line continuation is a backtick `` ` ``, not a backslash `\`.
- `$(docker ps -aq)` works, but if no containers exist it passes an empty argument and errors. Guard
  it or just use `docker container prune`.
- Volume paths need forward slashes or doubled backslashes:
  `-v ${PWD}:/app` works in PowerShell, `-v %cd%:/app` in cmd.exe, `-v $(pwd):/app` in bash.

## Flag mnemonics worth memorising

| Flag | Mnemonic |
| --- | --- |
| `-d` | **d**etached, runs in the background |
| `-it` | **i**nteractive + **t**ty, for shells |
| `--rm` | **r**e**m**ove on exit |
| `-p host:container` | **p**ublish; host first, same order as a URL you would type |
| `-v host:container` | **v**olume; also host first |
| `-e` | **e**nvironment variable |
| `-f` (on `logs`) | **f**ollow |
| `-f` (on `rm`) | **f**orce |
| `-f` (on `build`) | **f**ile |

Note that `-f` means three different things depending on the command. Read the subcommand first.
