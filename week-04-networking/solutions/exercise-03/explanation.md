# Exercise 3 - Explanation

## Task 1: `localhost` is the container

```
localhost:18090: ok:false phase:connect errorCode:ECONNREFUSED resolvedAddress:127.0.0.1 latencyMs:5
```

**Root cause in one sentence**: every container has its own network namespace with its own loopback
interface, so `localhost` inside `fe` is `fe` itself, where nothing listens on 18090; the host's
`127.0.0.1:18090` is a different interface in a different namespace.

This is the most common Docker networking question there is, usually phrased as "my app can't connect to
the database on localhost". The database is on the host, or in another container, and neither is
`localhost` from inside a container.

## Task 2: `host.docker.internal`

```
host.docker.internal:18090: ok:true resolvedAddress:192.168.65.254 latencyMs:11 service:backend
192.168.65.254    host.docker.internal  host.docker.internal
0                                  <- not in /etc/hosts
```

On Docker Desktop, `host.docker.internal` is answered by Docker's DNS, not by `/etc/hosts`, and points at
an address (`192.168.65.254` here) that Docker Desktop routes to the host. The request then reached the
host's `127.0.0.1:18090` forwarding rule, and through it, `be`.

## Task 3: `host-gateway`

```
with host-gateway: ok:true resolvedAddress:192.168.65.254 ...
192.168.65.254       host.docker.internal
fdc4:f303:9324::254  host.docker.internal
```

`--add-host=host.docker.internal:host-gateway` writes an `/etc/hosts` entry, and Docker substitutes the
special value `host-gateway` with the host's address as seen from containers. On Docker Desktop that is
the same address the DNS already returned, so nothing changes.

On **Linux Docker Engine**, `host.docker.internal` does not exist by default. Without this flag, task 2
fails with `ENOTFOUND`. With it, the name points at the bridge gateway (typically `172.17.0.1`), and the
host service must listen on an address reachable from the bridge, so a host service bound to
`127.0.0.1` only is still unreachable. In Compose, the equivalent is:

```yaml
extra_hosts:
  - "host.docker.internal:host-gateway"
```

Adding it everywhere makes the same configuration portable across Docker Desktop and Linux.

## Task 4: which caller IP does the backend see?

```
direct, fe=172.21.0.3:     backend saw 172.21.0.3
via host.docker.internal:  backend saw 172.21.0.1
from the host with curl:   backend saw 172.21.0.1
w4net gateway:             172.21.0.1
```

- **Direct, container to container**: the backend sees the caller's real IP.
- **Anything through a published port**: on Docker Desktop, the connection is re-originated inside the
  Docker VM, so the backend sees the **network's gateway** address for every caller. On Linux the result
  depends on configuration (the userland proxy, or kernel NAT), but you should not assume the original
  client IP survives.

Consequences for a real backend:

- **Logs** show one IP for every user, which makes incident investigation much harder.
- **Rate limiting or blocking by IP** either limits everyone together, or nobody.
- **IP allow-lists** see the gateway, which may be on the list.

Behind a reverse proxy (Week 05), the real client IP travels in `X-Forwarded-For` instead, and the
backend must be configured to trust that header **only** from the proxy. Trusting it from anyone lets
any client claim to be anyone.

## Task 5: why not route container traffic through the host

It works, and it is a bad idea:

1. **Coupling to host ports.** The service now depends on a host port mapping that exists for a different
   purpose, can change, or can be taken by something else (exercise 2's `localhost` trap shows what
   "something else" looks like).
2. **Wider exposure.** The backend must be published on the host to be reachable at all, so it is also
   reachable by everything else on the host, and, if it is published on `0.0.0.0`, from the network.
3. **Lost identity and extra hops.** The caller's IP is replaced (task 4), and every request takes an
   extra trip through the host's forwarding path.

Containers that talk to each other should share a user-defined network and use names.

## Common mistakes

| Mistake | Symptom | Fix |
| --- | --- | --- |
| `localhost` for a host service from inside a container | `ECONNREFUSED`, fast | `host.docker.internal` |
| Relying on `host.docker.internal` on Linux | `ENOTFOUND` | `--add-host=host.docker.internal:host-gateway` |
| Host service bound to `127.0.0.1` on Linux | Timeout or refused from containers, even with `host-gateway` | Bind the bridge address, or run the service in a container |
| Container-to-container through published ports | Works, loses caller IP, exposes the backend | Shared network and container names |
| Trusting `X-Forwarded-For` from any client | IP spoofing | Trust it only from the proxy's address |
