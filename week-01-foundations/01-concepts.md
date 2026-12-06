# Week 01 Concepts - Docker Foundations

## 1. In plain English: the problem Docker solves

Imagine you cook a dish at home and it comes out perfect. You send the recipe to a friend and theirs
comes out wrong. Not because the recipe is wrong, but because their oven runs hotter, their flour is
a different brand, and they are at a different altitude. The recipe assumed an environment it never
described.

Software has the same problem. Your application does not just need your code. It needs a specific
version of Node or Python, a specific set of system libraries, specific environment variables, a
specific folder layout. On your laptop all of that happens to be present. On the test server it is
not, or it is a slightly different version. The result is the oldest sentence in software:
"it works on my machine."

The old fix was to ship a whole computer. You take an entire virtual machine, install the operating
system, install your dependencies, install your app, and ship that image. It works, but you just
shipped a 4 GB file containing an entire operating system to run a 10 MB app. It takes minutes to
boot and a lot of RAM.

Docker's answer: **ship the application together with everything it needs, but reuse the host's
operating system kernel instead of shipping one.** You get a sealed, portable package that starts in
under a second and weighs tens of megabytes instead of gigabytes.

So, in one sentence:

> Docker packages an application and all its dependencies into a single portable unit that runs the
> same way on any machine with a container runtime.

### A second analogy: shipping containers

Before standard shipping containers, loading a ship meant handling barrels, sacks and crates, each
needing different equipment. The steel shipping container standardized the *outside* so that ports,
cranes, trucks and ships stopped caring about what was *inside*.

Software containers do the same thing. Your container might hold a Java service, a Python worker, or
a Postgres database. The platform running it does not care. It only needs to know how to start, stop,
network and monitor a standard container. This is why containers unlocked modern platforms: the
interface between "the app" and "the infrastructure" finally became standard.

## 2. In plain English: image vs container vs registry

Three words get mixed up constantly. Keep them straight from day one.

- **Image**: the frozen, read-only template. A recipe plus all the ingredients, sealed in a box. It
  does nothing on its own. `node:20-alpine` is an image.
- **Container**: a running (or stopped) instance created from an image. The actual dish being cooked.
  You can create ten containers from one image, and they do not interfere with each other.
- **Registry**: the shared library of images. Docker Hub is the default public one. You `pull` images
  down and `push` images up.

The classic programmer analogy: **an image is a class, a container is an object**. One class, many
instances, each with its own state.

The thing beginners get wrong: *containers do not contain your data by default*. A container's
writable layer dies with the container. That is a feature, not a bug, and Week 03 is entirely about
how to deal with it.

## 3. In plain English: containers vs virtual machines

A virtual machine virtualizes **hardware**. The hypervisor pretends to be a CPU, disk and network
card, and then you install a full guest operating system on top of that fake hardware. Each VM runs
its own kernel.

A container virtualizes the **operating system**. There is only one kernel: the host's. The container
is just a set of processes that the kernel has been told to isolate, so they see their own filesystem,
their own process list, and their own network interfaces, while sharing the same kernel as everything
else on the machine.

That single difference explains everything people say about containers:

- **Fast startup** (milliseconds, not minutes): there is no operating system to boot, just a process
  to start.
- **Small size**: no kernel, no systemd, no device drivers in the image.
- **High density**: you can run dozens on a laptop.
- **Weaker isolation than a VM**: a kernel vulnerability is a shared risk. A VM has a hardware-level
  boundary; a container has a kernel-level one. This is the trade-off senior engineers are expected
  to articulate, and it is why multi-tenant platforms often run containers *inside* VMs.
- **Kernel coupling**: a Linux container needs a Linux kernel. On Windows and macOS, Docker Desktop
  quietly runs a small Linux VM to provide one. On Windows that VM is WSL2.

```mermaid
graph TB
    subgraph vmStack [Virtual Machine Model]
        vmHw[Physical Hardware]
        vmHyp[Hypervisor]
        vmA["Guest OS + Kernel #1"]
        vmB["Guest OS + Kernel #2"]
        appA[App A]
        appB[App B]
        vmHw --> vmHyp
        vmHyp --> vmA
        vmHyp --> vmB
        vmA --> appA
        vmB --> appB
    end
    subgraph ctrStack [Container Model]
        cHw[Physical Hardware]
        cOs[Host OS with ONE shared kernel]
        cEngine[Container Runtime]
        c1["Container A: app + libs"]
        c2["Container B: app + libs"]
        c3["Container C: app + libs"]
        cHw --> cOs
        cOs --> cEngine
        cEngine --> c1
        cEngine --> c2
        cEngine --> c3
    end
```

Notice what is missing in the right-hand stack: there is no second kernel. That is the whole story.

## 4. Mental model: what actually happens when you type `docker run`

```mermaid
sequenceDiagram
    participant You as You (docker CLI)
    participant D as Docker daemon (dockerd)
    participant R as Registry (Docker Hub)
    participant C as containerd + runc
    You->>D: POST /containers/create (via socket, not the network)
    D->>D: Is image nginx:1.27 in the local image store?
    alt Image missing
        D->>R: Pull manifest, then pull each missing layer
        R-->>D: Layers (content-addressed blobs)
        D->>D: Unpack layers into the local store
    end
    D->>C: Create container from image config
    C->>C: Set up namespaces, cgroups, mounts, rootfs
    C->>C: Start PID 1 inside the container
    C-->>D: Container ID + running state
    D-->>You: Container ID, then streamed logs if attached
```

Four things worth internalizing from this diagram:

1. **The CLI is a thin client.** `docker` is just an HTTP client talking to `dockerd` over a Unix
   socket (`/var/run/docker.sock`) or a named pipe on Windows. The daemon does all the work. This is
   why "can I talk to the Docker daemon?" is the first thing to check when any command fails.
2. **Pulling is lazy and layer-based.** Docker only downloads layers it does not already have, which
   is why your second `docker run node:20-alpine` is instant.
3. **The runtime is not Docker.** Docker delegates to `containerd`, which delegates to `runc`, which
   makes the actual Linux syscalls. Docker is the user experience around a standards-based stack.
4. **PID 1 is your process.** Whatever the image's `CMD`/`ENTRYPOINT` says becomes process 1 inside
   the container. When PID 1 exits, the container stops. Full stop. Memorize this; it explains most
   beginner confusion.

## 5. Technically speaking: what a container actually is

A container is not a thing. There is no "container" object in the Linux kernel. A container is a
**normal Linux process** that the kernel has been asked to run with a restricted view of the system.
Three groups of kernel features produce that illusion.

### 5.1 Namespaces: what the process can see

Namespaces partition kernel resources so that one set of processes sees a different view than another.
The ones Docker uses:

| Namespace | Isolates | Visible effect |
| --- | --- | --- |
| `pid` | Process IDs | Your app is PID 1 inside, and cannot see host processes |
| `net` | Network stack | Own interfaces, own routing table, own ports, own `lo` |
| `mnt` | Mount points | Own filesystem tree, rooted at the image's rootfs |
| `uts` | Hostname and domain | `hostname` returns the container ID by default |
| `ipc` | Shared memory, semaphores | Cannot touch host System V IPC or POSIX message queues |
| `user` | UID/GID mapping | Root inside can map to an unprivileged UID outside (opt-in) |
| `cgroup` | cgroup root | Hides the host's cgroup hierarchy |

Prove it to yourself:

```bash
docker run --rm alpine ps aux          # Only one or two processes, not the host's hundreds
docker run --rm alpine hostname        # A short hex string, not your machine name
docker run --rm alpine ip addr         # eth0 with a private IP, not your laptop's interfaces
```

### 5.2 cgroups: what the process can use

Control groups (cgroups, v2 on modern kernels) limit, account for, and prioritize resource usage: CPU
time, memory, block I/O, process count, device access. Namespaces answer "what can I see"; cgroups
answer "how much can I take."

```bash
docker run --rm --memory=64m --cpus=0.5 alpine sh -c 'echo limited'
```

Without a memory limit, a leaking container can consume every byte on the host and get other
processes killed by the OOM killer. This is why Week 07 treats resource limits as a reliability
control, not an optimization.

### 5.3 Union filesystems: how images are layered

An image is an ordered stack of read-only layers, each one a tarball of filesystem changes. A storage
driver (`overlay2` on modern Linux) unions those layers into a single coherent filesystem view, then
adds a thin **writable container layer** on top.

```mermaid
graph TB
    w["Writable container layer (per container, ephemeral)"]
    l4["Layer 4: COPY . /app"]
    l3["Layer 3: RUN npm ci"]
    l2["Layer 2: COPY package.json"]
    l1["Layer 1: node:20-alpine base rootfs"]
    w --> l4 --> l3 --> l2 --> l1
```

Consequences you must be able to explain:

- **Copy-on-write.** Reading a file reads it from whichever layer has it, topmost wins. Writing copies
  it up into the writable layer first. Writing a 1 GB file into a container copies 1 GB, which is why
  write-heavy workloads belong on volumes, not in the container layer.
- **Deleting does not shrink.** A `RUN rm -rf /big-thing` in a later layer adds a "whiteout" marker;
  the data is still in the earlier layer and still in the image. This is *the* classic image-bloat bug.
- **Layers are shared.** Ten images built on `node:20-alpine` share one copy of those base layers on
  disk and on the wire. Standardizing base images across a fleet is therefore a real cost lever.
- **Layers are content-addressed.** A layer's identity is the digest of its content, which is what
  makes caching, deduplication, and `docker pull` efficiency possible.

### 5.4 The OCI standard

Docker donated its image and runtime formats to the **Open Container Initiative**. Three specs matter:

- **Image spec**: what an image is (a manifest, a config blob, and layer blobs).
- **Runtime spec**: how to run an unpacked filesystem bundle as a container.
- **Distribution spec**: how registries serve images over HTTP.

Why a senior engineer cares: because of OCI, "Docker image" is really "OCI image." The same artifact
runs under containerd, CRI-O, Podman or Kubernetes, and can be built by BuildKit, Buildah, Kaniko or
ko. Docker is an implementation, not a lock-in. Say "container image," not "Docker image," in a
design review and people will notice.

## 6. Technically speaking: the container lifecycle

A container moves through a small state machine. Knowing it removes most day-one confusion.

```mermaid
stateDiagram-v2
    [*] --> created: docker create
    created --> running: docker start
    running --> paused: docker pause
    paused --> running: docker unpause
    running --> stopped: process exits / docker stop
    stopped --> running: docker start
    stopped --> [*]: docker rm
    running --> stopped: docker kill (SIGKILL)
```

`docker run` is just `docker create` plus `docker start` (plus `docker pull` when needed).

**Stop is not kill.** `docker stop` sends `SIGTERM`, waits for a grace period (10 seconds by default),
then sends `SIGKILL`. A well-behaved application traps `SIGTERM`, stops accepting new work, finishes
in-flight requests and exits. An application that ignores `SIGTERM` is killed hard every deploy, which
means dropped connections. Graceful shutdown is an application concern that containers make visible.

**A stopped container still exists.** It keeps its writable layer, its configuration and its logs until
you `docker rm` it. That is why `docker ps` (running only) and `docker ps -a` (all) give very different
answers, and why `--rm` is the right habit for throwaway experiments.

## 7. Commands in context

Not a reference list; see `03-cheatsheet.md` for that. These are the ones you will actually reach for,
grouped by the question you are trying to answer.

**"Start something."**

```bash
docker run --rm -d --name web -p 8080:80 nginx:1.27-alpine
```

Read the flags: `--rm` delete the container when it exits, `-d` detached (background), `--name` a
stable name so you stop guessing IDs, `-p 8080:80` publish **host port 8080** to **container port 80**.
The order is `host:container`, and getting it backwards is a rite of passage.

**"What is running?"**

```bash
docker ps                 # running containers
docker ps -a              # including stopped ones
docker ps --format '{{.Names}}\t{{.Status}}\t{{.Ports}}'
```

**"Why is it broken?"** This is the real skill. In order:

```bash
docker logs web                 # what did the app say?
docker logs -f --tail 50 web    # follow the last 50 lines
docker inspect web              # full config and state as JSON
docker inspect -f '{{.State.ExitCode}}' web
docker exec -it web sh          # get a shell in a RUNNING container
docker stats                    # live CPU/memory/IO
docker events                   # what the daemon is doing right now
```

`docker exec` only works on a running container. If the container exits instantly you cannot exec into
it, so you override the entrypoint instead and poke around by hand:

```bash
docker run --rm -it --entrypoint sh my-broken-image
```

That one trick solves a large share of "my image is broken" tickets.

**"Clean up."**

```bash
docker stop web && docker rm web
docker image ls
docker system df         # where is my disk going?
docker system prune      # remove stopped containers, unused networks, dangling images
docker system prune -a --volumes   # aggressive: also unused images AND volumes. Careful.
```

`docker system prune -a --volumes` will happily delete the database volume you forgot about. Learn the
difference now, not during an incident.

## 8. Common pitfalls

**"My container exits immediately."**
A container lives exactly as long as its PID 1. `docker run ubuntu` starts bash, bash has no terminal
attached and nothing to read, so it exits, so the container stops. `nginx` stays alive because nginx is
a long-running foreground process. The fix is never `sleep infinity` in production; it is to run a real
foreground process. Also beware of applications that daemonize themselves into the background: inside a
container that makes PID 1 exit and takes the container down with it.

**"The port is not reachable."**
Three different mistakes look identical from outside:
- You forgot `-p`, so nothing is published. `EXPOSE` in a Dockerfile is documentation only; it does
  not publish anything.
- You reversed `host:container`.
- Your app binds to `127.0.0.1` *inside* the container. Localhost inside the container is not your
  laptop. Bind to `0.0.0.0` so the port is reachable from outside the network namespace.

**"It worked yesterday."**
You used `:latest`. `latest` is not a version, it is just the tag applied by default. Pin real tags,
and in production pin digests (`image@sha256:...`) when reproducibility matters.

**"I lost my data."**
You wrote into the container's writable layer and then removed the container. Expected behaviour.
Week 03 fixes this properly with volumes.

**"Permission denied" on Linux.**
Your user is not in the `docker` group. Also worth knowing: membership in the `docker` group is
effectively root on the host, because you can mount `/` into a container. That is a real finding in a
security review, and `rootless` mode exists for exactly this reason.

**"No space left on device."**
Images, stopped containers, volumes and build cache accumulate silently. `docker system df` tells you
which of the four is eating the disk.

## 9. Self-check questions

Answer out loud, in your own words, before looking anything up.

1. What does a container virtualize that a VM does not, and what is the consequence for isolation?
2. Why can a Linux container not run on a Windows kernel, and what does Docker Desktop do about it?
3. What is the relationship between `docker`, `dockerd`, `containerd` and `runc`?
4. Why does `docker run alpine` exit immediately while `docker run nginx` keeps running?
5. In `-p 8080:80`, which number is the host and which is the container?
6. What exactly does `docker stop` do, and how is it different from `docker kill`?
7. If you `rm -rf` a 500 MB directory in a Dockerfile, does the image get smaller? Why not?
8. Why do ten images built from the same base image not take ten times the disk space?
9. What does `EXPOSE` do? (Trick question.)
10. Why is "Docker image" technically the wrong term, and what is the right one?

## 10. Where this goes next

Week 02 takes the `Dockerfile` you wrote in exercise 3 and makes it correct: layer ordering, build
cache, `.dockerignore`, and the `CMD` versus `ENTRYPOINT` distinction that trips up even experienced
engineers.

---

Study material: [02-resources.md](02-resources.md) | Commands: [03-cheatsheet.md](03-cheatsheet.md) |
Practice: [exercises/](exercises/) | Interview prep: [interview-questions.md](interview-questions.md)
