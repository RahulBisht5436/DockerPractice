# Week 01 Interview Questions - Foundations

Three levels. Level 1 is what a junior or mid-level candidate is expected to answer. Level 2 is where
senior candidates are separated from mid-level ones: trade-offs, failure modes and debugging. Level 3
is architect and staff territory: organisational impact, standards, risk and cost.

Read the question, answer it out loud, *then* read the answer. Reading answers without attempting
them produces recognition, not recall, and interviews test recall.

---

## Level 1 - Junior and mid-level

### Q1. What is Docker and what problem does it solve?

**Short answer**: Docker is a platform for packaging an application together with all its dependencies
into a portable container image that runs identically on any host with a compatible container runtime.
It solves environment drift: the "works on my machine" class of failure caused by differences in
runtime versions, system libraries and configuration between environments.

**Deeper explanation**: The problem is not that code is unportable; it is that the *environment* was
never part of the deliverable. Before containers, the deployable artifact was a `.jar`, `.zip` or git
checkout, and the environment was assembled separately by a provisioning script, a runbook or a human.
Those two things drift independently. Containers make the environment part of the artifact, so the
thing you tested is the thing you ship. The secondary benefit, which eventually mattered more, is a
standard interface between workloads and platforms, which is what made orchestration possible.

**What the interviewer is testing**: Whether you can explain value, not just mechanics. A candidate who
only says "it containerizes apps" is defining a word with itself.

**Follow-ups**: "What did teams do before Docker?" "Does Docker guarantee your app behaves identically
everywhere?" (No: kernel version, CPU architecture, and host resources still differ.)

**Red flags**: Calling Docker a virtual machine. Claiming it makes apps faster. Saying it guarantees
security.

---

### Q2. What is the difference between an image and a container?

**Short answer**: An image is an immutable, read-only template made of filesystem layers plus metadata.
A container is a runnable instance of an image, consisting of those read-only layers plus a thin
writable layer and an isolated process. One image, many containers.

**Deeper explanation**: The class/object analogy is accurate and interviewers accept it, but add the
layer detail to show depth: the container's writable layer uses copy-on-write against the image's
layers, which is why containers start in milliseconds (nothing is copied up front) and why data written
inside a container is lost when the container is removed (the writable layer goes with it).

**Follow-ups**: "Where does a container's data live?" "Can two containers share an image's layers?"
(Yes, that is the point.)

**Red flags**: Saying the container "contains" the image rather than being an instance of it.

---

### Q3. How is a container different from a virtual machine?

**Short answer**: A VM virtualizes hardware and runs its own guest kernel on top of a hypervisor. A
container virtualizes the operating system: it is a set of host processes isolated by kernel features,
sharing the host kernel. Containers are therefore much smaller and start much faster, but provide a
weaker isolation boundary.

**Deeper explanation**: Name the mechanism, not just the outcome. Containers use namespaces for
visibility isolation and cgroups for resource limits. Because the kernel is shared, a kernel-level
vulnerability is a shared-fate risk across all containers on a host, whereas a VM's boundary is
enforced at the hardware virtualization layer. This is exactly why cloud providers run untrusted
multi-tenant containers inside VMs, and why technologies like Firecracker, gVisor and Kata Containers
exist: they add a stronger boundary while preserving a container-like interface.

**What the interviewer is testing**: Whether you understand the security trade-off, not just the
"lightweight" marketing line.

**Follow-ups**: "When would you choose a VM over a container?" (Different kernel required, strict
multi-tenant isolation, kernel modules, legacy OS, compliance boundaries.) "Can you run a Windows
container on a Linux host?" (No. The kernel must match.)

**Red flags**: "Containers are just lightweight VMs." It is the single most common wrong answer and
interviewers specifically listen for it.

---

### Q4. What is a Docker registry?

**Short answer**: A registry is a service that stores and distributes container images. Docker Hub is
the default public registry; others include GitHub Container Registry, Amazon ECR, Google Artifact
Registry, Azure Container Registry, and self-hosted options like Harbor or a plain `registry:2`.

**Deeper explanation**: A registry is specified by the OCI distribution spec and serves two kinds of
objects over HTTP: manifests (which describe an image: its config and its layer digests) and blobs
(the layers themselves and the config). Because blobs are content-addressed by digest, pushes and
pulls only transfer layers the other side does not already have. A "repository" is a named collection
of images within a registry, and a "tag" is a mutable pointer to a digest inside a repository.

**Follow-ups**: "What is the difference between a registry, a repository and a tag?" "What does
`docker pull nginx` expand to?" (`docker.io/library/nginx:latest`.)

---

### Q5. In `docker run -p 8080:80 nginx`, what does `-p 8080:80` mean?

**Short answer**: Publish host port 8080 to container port 80. Traffic arriving at the host on 8080 is
forwarded to port 80 inside the container's network namespace. The format is `host:container`.

**Deeper explanation**: Publishing works by configuring NAT rules (iptables/nftables on Linux) plus a
userland proxy in some configurations. You can bind to a specific host interface
(`-p 127.0.0.1:8080:80`) to avoid exposing a service on all host interfaces, which is a genuinely
useful security habit for local development dependencies like databases.

**Follow-ups**: "What does `EXPOSE 80` in a Dockerfile do?" (Documentation and a hint for `-P`; it does
not publish anything.) "Can two containers both publish host port 8080?" (No, the host port is
exclusive, though both can listen on container port 80.)

**Red flags**: Getting the order backwards and not self-correcting when asked which side is which.

---

### Q6. Why does `docker run ubuntu` exit immediately?

**Short answer**: Because a container runs exactly as long as its PID 1. The `ubuntu` image's default
command is a shell; with no TTY and no input it reaches end-of-input and exits, so the container stops.

**Deeper explanation**: `docker run -it ubuntu` keeps it alive because `-i` keeps stdin open and `-t`
allocates a pseudo-TTY, so the shell waits for input. Compare with `nginx`, whose default command is a
long-running foreground process. The same principle causes a subtler production bug: an application
configured to daemonize (fork into the background) makes its parent exit, which terminates the
container even though the "real" process would have run fine. Containers want one foreground process.

**Follow-ups**: "How would you keep a container running for debugging?"
(`docker run -d alpine sleep infinity`, but only as a debugging tool.) "What exit code does the
container report?"

---

### Q7. What is the difference between `docker stop` and `docker kill`?

**Short answer**: `docker stop` sends `SIGTERM`, waits for a grace period (10 seconds by default), and
only then sends `SIGKILL`. `docker kill` sends `SIGKILL` immediately (or another signal with `-s`).

**Deeper explanation**: This matters because `SIGTERM` is the application's chance to shut down
gracefully: stop accepting new connections, drain in-flight requests, flush buffers, close database
connections, deregister from service discovery. An application that does not handle `SIGTERM` will be
killed hard on every single deployment, producing dropped requests that look like random flakiness.
The grace period is tunable with `--time`, and in orchestrators with `terminationGracePeriodSeconds`.
A frequent real-world cause: the process is started via a shell (`CMD npm start` in shell form), so
PID 1 is `/bin/sh`, which does not forward signals to the child. Week 02 covers the exec-form fix.

**What the interviewer is testing**: Whether you connect container mechanics to real deployment
reliability. This is a classic mid-to-senior boundary question.

---

### Q8. How do you troubleshoot a container that is not working?

**Short answer**: In order: `docker ps -a` to see state and exit code, `docker logs` to read what the
app said, `docker inspect` for the effective configuration, `docker exec -it ... sh` to look from the
inside, and if the container will not stay up, `docker run --rm -it --entrypoint sh IMAGE` to explore
the image by hand.

**Deeper explanation**: The value is in having an *ordered* method rather than a list of commands.
Narrow down which layer is failing: the image (does it even contain what you think?), the
configuration (env vars, mounts, ports as shown by `inspect`), the process (logs and exit code), or
the network (can the container resolve and reach its dependency?). Exit codes carry information:
`125` means the daemon itself failed, `126` means the command was found but not executable, `127`
means command not found, and `137` means `SIGKILL` (commonly an out-of-memory kill, which you confirm
with `docker inspect -f '{{.State.OOMKilled}}'`).

**Follow-ups**: "A container shows exit code 137. What happened and how do you confirm it?"
"`docker logs` is empty. Why might that be?" (The app logs to a file instead of stdout.)

---

### Q9. What happens to data written inside a container when the container is removed?

**Short answer**: It is deleted along with the container's writable layer, unless it was written to a
volume or bind mount.

**Deeper explanation**: Each container gets a thin writable layer on top of the image's read-only
layers. All writes go there via copy-on-write. `docker rm` deletes that layer. Volumes exist precisely
to decouple data lifetime from container lifetime, and they also bypass the storage driver's
copy-on-write overhead, which makes them faster for write-heavy workloads such as databases.

---

### Q10. What is the difference between `docker rm` and `docker rmi`?

**Short answer**: `docker rm` removes containers. `docker rmi` removes images. `docker rm` on a running
container fails unless you add `-f`, and `docker rmi` fails if any container (even a stopped one) still
references the image.

---

## Level 2 - Senior engineer

### Q11. Walk me through exactly what happens when you run `docker run nginx` on a fresh machine.

**What a strong answer covers**:

1. The CLI serialises the request and sends it to the Docker daemon over a Unix socket or named pipe.
   The CLI itself does almost nothing; this is a client/server architecture.
2. The daemon resolves the image reference. `nginx` expands to `docker.io/library/nginx:latest`.
3. Not found locally, so it authenticates to the registry, fetches the manifest list, selects the
   manifest matching the host's OS and architecture, then fetches the config blob and any missing
   layer blobs, verifying each against its digest.
4. Layers are unpacked into the local store under the storage driver (overlay2) and deduplicated
   against existing layers.
5. The daemon calls containerd, which creates an OCI runtime bundle (rootfs plus `config.json`) and
   invokes runc.
6. runc creates the namespaces (pid, net, mnt, uts, ipc), applies cgroup limits, mounts the rootfs,
   applies the seccomp and AppArmor profiles, drops capabilities to Docker's default set, and then
   `execve`s the image's entrypoint as PID 1.
7. A shim process stays alive to own the container's stdio and reap it, so the container survives a
   daemon restart.
8. Networking: the container gets a veth pair, one end in the container's netns as `eth0`, the other
   attached to the `docker0` bridge, with an IP from the bridge subnet and NAT for egress.

**What the interviewer is testing**: Depth. Everyone can say "it runs a container." The signal is
whether you know the daemon/containerd/runc split, the role of digests, and the fact that namespaces
and cgroups are applied by the runtime, not by Docker itself.

**Follow-ups**: "Why is there a shim process?" "What happens to running containers if `dockerd`
restarts?" (With `live-restore` enabled they keep running.)

---

### Q12. Your container is killed with exit code 137 in production. How do you diagnose it?

**Structured answer**:

- 137 = 128 + 9, meaning the process received `SIGKILL`. Two realistic causes: the cgroup memory limit
  was exceeded and the kernel OOM killer fired, or an operator/orchestrator killed it after the
  `SIGTERM` grace period expired.
- Distinguish them: `docker inspect -f '{{.State.OOMKilled}}' NAME`. If true, it is memory. Check
  `docker stats`, the host's `dmesg` for OOM lines, and the configured `--memory` limit.
- If `OOMKilled` is false, suspect a slow shutdown: the app ignored `SIGTERM`, or PID 1 is a shell that
  did not forward the signal, so the grace period elapsed and the runtime escalated to `SIGKILL`.
- Then separate "the limit is too low" from "the app leaks." A limit that is too low fails quickly and
  predictably under normal load; a leak shows a sawtooth or monotonically rising memory curve over
  hours. For JVM or Node workloads also check that the runtime is container-aware: an older JVM that
  reads host memory instead of the cgroup limit will size its heap for the host and get killed.

**Red flags**: Immediately raising the memory limit without determining whether it is a leak. That
converts a daily crash into a weekly one and hides the bug.

---

### Q13. Why is `latest` considered an anti-pattern, and what should you use instead?

**Answer**: `latest` is not a semantic marker; it is simply the tag Docker assumes when none is given,
and nothing stops a publisher from pointing it anywhere. Relying on it means your builds and deploys
are not reproducible: the same `docker run` command can produce different software on different days,
and a rollback may not actually roll back.

Better practice, in increasing order of strictness:

1. Pin a specific semantic tag: `node:20.11.1-alpine3.19`.
2. Pin by digest for anything where reproducibility matters: `node@sha256:...`. A digest is
   immutable by construction, since it is the content hash.
3. Automate the upgrade of those pins (Renovate, Dependabot) so that pinning does not become
   permanent staleness, which is its own security problem.

The nuance a senior candidate adds: pinning trades freshness for reproducibility, and unmanaged
pinning quietly turns into unpatched CVEs. The correct answer is pinning plus automated bumping, not
pinning alone.

---

### Q14. A developer says "the container works locally but not in CI." What do you check?

**Answer, as a differential diagnosis**:

- **Architecture**: an image built on an Apple Silicon laptop is `linux/arm64`; CI on `linux/amd64`
  cannot run it (or runs it slowly under emulation). This is the single most common cause today.
  Fix with `docker buildx` multi-platform builds (Week 06).
- **Build context**: files present locally but excluded by `.dockerignore`, or files that exist only
  because they are gitignored and therefore absent in CI's clean checkout.
- **Cache**: local builds reuse cached layers that hide a broken `RUN` step; CI builds cold. Reproduce
  with `--no-cache`.
- **Implicit local state**: bind mounts, a `.env` file, a local database, or a `localhost` dependency
  that exists on the laptop but not in the CI network.
- **Tag drift**: a floating base tag resolved to a different digest between the two builds.
- **Resources**: CI runners have less memory and fewer CPUs; a build that fits in 16 GB locally gets
  OOM-killed in a 7 GB runner.
- **Permissions**: the laptop runs as root inside the container by default; CI may enforce a non-root
  user, which exposes file-ownership assumptions.

**What the interviewer is testing**: Whether you debug systematically and whether you know about
multi-architecture builds, which is now table stakes on mixed-hardware teams.

---

### Q15. How do you keep a container's size and attack surface small? (Opening question; Weeks 06 and 07 go deeper.)

**Answer**: Choose a minimal base image, install only runtime dependencies, do not ship build tooling
or source, do not ship secrets, and do not try to delete things in later layers because deletions do
not shrink earlier layers. Concretely: multi-stage builds so the final stage contains only the
artifact and its runtime, `-slim`/`-alpine`/distroless bases where the tradeoffs are acceptable, a
tight `.dockerignore`, and a non-root `USER`.

The senior framing: image size is not primarily a disk-cost question. It is a *deploy latency* and
*attack surface* question. Every package in the image is a package that can have a CVE and that
someone must patch. A 60 MB image pulls faster during an incident-time scale-out than a 1.2 GB one,
which makes it a reliability property.

**Follow-up**: "Why not always use Alpine?" (musl libc instead of glibc can break native modules and
has caused real DNS and performance surprises; Python wheels often need `-slim` rather than Alpine.
Smallest is not automatically best.)

---

### Q16. What does the `docker` group grant on a Linux host?

**Answer**: Effectively root. Any member can run
`docker run -v /:/host -it alpine chroot /host sh` and own the machine, because the daemon runs as
root and will happily mount the host filesystem. So "add the user to the docker group" is a privilege
grant equivalent to passwordless sudo, and should be treated that way in access reviews.

Mitigations: rootless mode (https://docs.docker.com/engine/security/rootless/), running builds in
ephemeral CI runners, using `userns-remap`, or exposing a brokered build service rather than the raw
socket. The related anti-pattern is mounting `/var/run/docker.sock` into a container ("Docker in
Docker" for CI), which hands that same root-equivalent power to whatever runs in the container.

---

### Q17. Where do container logs go, and why should an app log to stdout?

**Answer**: PID 1's stdout and stderr are captured by the daemon's configured logging driver. The
default `json-file` driver writes to `/var/lib/docker/containers/<id>/<id>-json.log` on the host, and
`docker logs` reads from there. Other drivers (`local`, `journald`, `fluentd`, `awslogs`, `gelf`) ship
elsewhere; note that `docker logs` does not work with most remote drivers.

Logging to stdout rather than to a file inside the container is Twelve-Factor practice because the
container should not own log retention, rotation or shipping. Treat logs as an event stream and let
the platform route it. Two practical consequences: unbounded `json-file` logs will fill the host disk
unless `max-size` and `max-file` are configured, and a file-logging app inside a container is
invisible to every standard observability pipeline.

---

### Q18. Can you run a Windows container on Linux, or a Linux container on Windows?

**Answer**: Not directly, because the kernel must match the image's OS. A Linux container needs a
Linux kernel. Docker Desktop on Windows and macOS runs a lightweight Linux VM (WSL2 on Windows) and
runs your "local" Linux containers inside it. Windows containers require a Windows host, and even
then have two isolation modes: process isolation (requires matching host and container Windows build
numbers) and Hyper-V isolation (more permissive but heavier).

This also clarifies a common misunderstanding: Docker Desktop is not Docker. It is a VM, a daemon, a
CLI, a Kubernetes distribution and a GUI bundled together, with licensing terms that matter for larger
companies.

---

## Level 3 - Architect and staff

### Q19. A company with 200 developers is adopting containers. What platform-level decisions would you make in the first 90 days, and why?

**Framing**: The question is not "how do I write a Dockerfile." It is about the decisions that are
expensive to reverse later. A strong answer picks a small number of high-leverage standards and
explains the cost of getting each one wrong.

1. **Golden base images.** One curated, patched base per language, published internally and rebuilt on
   a schedule. Rationale: when a CVE lands in glibc, you want to patch in one place and have 400
   services inherit it, rather than discover 80 different bases. This single decision dominates your
   future patch-response time.
2. **Image provenance and a single registry of record.** Where images live, who can push, what
   immutability rules apply (immutable tags), and retention. Without this you cannot answer "what is
   running in production and where did it come from," which is both a security and an audit problem.
3. **Tagging and versioning contract.** For example: every image is tagged with the git SHA, plus a
   semantic version on releases; `latest` is never deployed. This is what makes rollback mechanical
   instead of archaeological.
4. **Build standardization.** One blessed build path (shared CI templates or `docker bake` files) so
   that caching, multi-arch, scanning and SBOM generation are opt-out rather than opt-in. 200
   developers writing 200 bespoke pipelines is the failure mode.
5. **Security baseline as a gate, not a document.** Non-root by default, no secrets in images, scanning
   with a severity threshold, and a lint gate (hadolint). Policy that is not enforced in CI does not
   exist.
6. **Local developer experience.** A standard Compose-based local stack, because if containers make
   developers slower they will route around the whole programme. DX is an adoption strategy, not a
   nicety.
7. **Deliberately deferred**: orchestration choice. Teams often start by arguing about Kubernetes.
   Build the image supply chain first; the runtime can change later far more cheaply than the build
   and provenance layers can.

**What the interviewer is testing**: Prioritisation and reversibility reasoning. Mentioning which
decisions are hard to reverse (base images, registry, tagging) versus easy (orchestrator, CI vendor)
is the architect-level signal.

---

### Q20. When should a team *not* containerize something?

**Answer**: Containers are a packaging and isolation tool, not a universal good. Reasonable cases to
decline:

- **Stateful systems with mature operational tooling** where the container adds an abstraction without
  removing work: large relational databases, for instance, where you would still need to solve storage,
  failover, backup and upgrade, and where a managed service or a tuned VM is simply better. "We can run
  Postgres in a container" and "we should run our production Postgres in a container" are different
  claims.
- **Workloads needing kernel modules, specialized drivers or real-time guarantees**, where the shared
  kernel is a constraint rather than a benefit.
- **Strict multi-tenant isolation of untrusted code**, where the kernel boundary is insufficient and
  you need VM-level isolation, microVMs or sandboxed runtimes.
- **Desktop and GUI applications**, where the container model fits poorly.
- **Small, stable, single-deployment systems**, where the operational cost of a registry, pipeline and
  orchestrator exceeds the benefit. A cron job on a VM that has run unchanged for five years does not
  need a platform.
- **Teams without the operational capacity to run the platform.** Containerization transfers work from
  "installing software" to "operating a platform." If nobody owns the platform, you have moved the
  problem rather than solved it.

**What the interviewer is testing**: Whether you have judgement or just enthusiasm. Candidates who
cannot name a case against their favourite technology are usually junior in seniority terms, regardless
of years served.

---

### Q21. How would you explain the container security boundary to a risk or compliance stakeholder?

**Answer**: Frame it as a boundary with a named strength, not as "secure" or "insecure."

- A container's isolation is enforced by the **shared kernel**: namespaces restrict visibility, cgroups
  restrict consumption, and seccomp, AppArmor/SELinux and capability dropping restrict what syscalls
  and privileged operations are possible.
- The consequence: a kernel vulnerability is a **shared-fate** risk for every container on that host.
  A VM's boundary is enforced by hardware virtualization and is therefore stronger, at the cost of
  density and start time.
- Therefore, the architectural rule is: **do not use container boundaries alone as the primary
  isolation control between materially different trust levels.** Separate trust tiers by host, node
  pool or account, and reserve the container boundary for separating cooperating components.
- Supply chain is the other half, and usually the bigger risk in practice: where base images come from,
  whether they are scanned and patched, whether images are signed, and whether you can produce an SBOM
  when a CVE lands. Most real container incidents are vulnerable or malicious dependencies, not kernel
  escapes.
- Finally, give them the controls that evidence this: non-root execution, read-only root filesystems,
  dropped capabilities, no privileged containers, no mounted Docker socket, admission policy, image
  signing, and scanning with a severity gate.

**What the interviewer is testing**: Whether you can translate technical mechanics into risk language
without overclaiming. Saying "containers are secure" to a compliance stakeholder is how organisations
end up with audit findings.

---

### Q22. What is the real cost model of a container platform?

**Answer**: Most teams only count the compute. The full picture:

- **Compute**: improved by density and bin-packing, which is the usual headline saving over VMs.
- **Storage and egress**: registry storage grows without retention policies, and cross-region or
  cross-cloud image pulls generate real egress bills. Large images multiply this by every node that
  pulls them, which is why base image standardization is a cost control as well as a security one.
- **Build minutes**: poor cache strategy is expensive both in CI spend and in developer wait time. The
  latter is usually the larger number once you price engineer hours.
- **Platform staffing**: the dominant line item people forget. A container platform needs owners for
  upgrades, patching, incident response and developer support.
- **Migration and training**: one-time but substantial, and routinely underestimated.
- **Reliability upside, hard to quantify**: faster rollback, consistent environments and smaller blast
  radius reduce incident cost.

The architect's point: the business case for containers is rarely "cheaper servers." It is deployment
velocity and operational consistency. Framing it as a cost-cutting project sets up a disappointment,
because the platform staffing cost is real and immediate while the velocity gains arrive later.

---

## Scoring yourself

- **Level 1 all correct**: you are ready for Week 02.
- **Level 1 correct and Level 2 partially**: normal after one week. Revisit Level 2 after Week 07.
- **Level 3 confidently**: these questions are deliberately open-ended. There is no single right
  answer; the signal is structure, trade-off awareness and knowing what you would defer. Re-read these
  after the Week 08 capstone, when you have context to anchor them.
