# Week 04 Concepts - Networking

## 1. The plain-English version

Think of a Docker host as an office building.

- Every **container** is an office with its own phone extension list, its own internal line
  (`localhost`), and its own door numbers (ports). Calling "extension 8080" from inside one office never
  rings another office.
- A **network** is a floor. Offices on the same floor can walk over to each other. Offices on different
  floors cannot, unless an office has a door on both floors.
- The **embedded DNS** is the floor's directory board. On a floor you set up yourself, the board lists
  every office by name. The lobby floor that came with the building (the **default bridge**) has no
  board, so you can only find someone if you already know their room number.
- A **published port** is the reception desk forwarding outside calls to an office. It only affects
  calls coming in from outside the building. Offices calling each other never go through reception.

Almost every Docker networking bug is one of those four things confused with another.

```mermaid
graph TB
    subgraph host["Docker host"]
        H["host process<br/>curl 127.0.0.1:18080"]
        subgraph netA["user-defined network w4net (172.21.0.0/16)"]
            FE["fe<br/>eth0 172.21.0.3<br/>lo 127.0.0.1"]
            BE["be<br/>eth0 172.21.0.2<br/>listens 0.0.0.0:8080"]
            DNS["embedded DNS<br/>127.0.0.11"]
        end
    end
    H -- "published port<br/>-p 127.0.0.1:18080:8080" --> BE
    FE -- "http://be:8080<br/>container port" --> BE
    FE -. "who is be?" .-> DNS
```

## 2. Network namespaces: every container has its own network stack

A Linux **network namespace** is an isolated copy of the networking stack: its own interfaces, IP
addresses, routing table, firewall rules, and port numbers. Every container gets one by default.

Consequences you will meet all week:

- **`localhost` is per container.** `127.0.0.1` inside a container is that container's own loopback
  interface. It is not the host, and it is not any other container.
- **Ports are per container.** Ten containers can all listen on port 8080 at once, because each has its
  own port space. They only collide when you **publish** them on the same host port.
- **`ss -lnt` inside the namespace is the truth.** What a process listens on, and on which address, is
  visible only from inside its namespace. `docker run --network container:<name> nicolaka/netshoot`
  joins an existing container's namespace, so you can inspect it even when its image has no tools.

## 3. The bridge, veth pairs and the path of a packet

On the default `bridge` driver, Docker creates a virtual switch (a Linux bridge) for each network. Each
container is plugged into it with a **veth pair**: a virtual cable with one end (`eth0`) inside the
container's namespace and the other end attached to the bridge on the host. The bridge has an IP address
too, the network's **gateway** (`172.21.0.1` on a `172.21.0.0/16` network), which is the container's
default route.

The path of a request from the host to a published container:

```mermaid
sequenceDiagram
    participant C as curl on host
    participant H as host port 127.0.0.1:18080
    participant N as NAT / proxy (iptables or docker-proxy)
    participant B as bridge (gateway 172.21.0.1)
    participant E as container eth0 172.21.0.2:8080
    C->>H: connect
    H->>N: matches the published-port rule
    N->>B: destination rewritten to 172.21.0.2:8080
    B->>E: delivered over the veth pair
    E-->>C: response retraces the path
```

Container to container on the same network is simpler: `eth0` to the bridge to the other container's
`eth0`. No NAT, no published port, no host involvement.

On **Docker Desktop**, all of this happens inside a Linux VM. The host's published ports are forwarded
into that VM by Docker Desktop's own networking layer, which is why some behaviours differ from Linux
Docker Engine (section 15).

## 4. Network drivers, briefly

| Driver | What it is | Use it for |
| --- | --- | --- |
| `bridge` | A virtual switch on one host. The default | Almost everything on a single host |
| `host` | No network namespace: the container uses the host's stack directly | Rare performance or discovery cases on Linux; removes all network isolation |
| `none` | Loopback only | Jobs that must have no network access |
| `overlay` | A network spanning several hosts (Swarm) | Multi-host clusters |
| `macvlan` / `ipvlan` | The container gets an address on the physical LAN | Legacy apps that must appear as a machine on the LAN |

This week is about `bridge`, with `none` and the `container:` mode as tools. `host` is covered in
section 12 mostly as a warning.

## 5. The default bridge versus a user-defined bridge

When you `docker run` without `--network`, the container joins the network called `bridge`. It exists
for backwards compatibility, and it is missing the features you want:

| | Default `bridge` | User-defined bridge (`docker network create`) |
| --- | --- | --- |
| Name resolution between containers | **None** | Yes, by container name and alias |
| `/etc/resolv.conf` | The host's resolver | `nameserver 127.0.0.11` (embedded DNS) |
| Isolation | Every container that did not choose a network shares it | Only containers you attach |
| Attach or detach while running | No | `docker network connect` / `disconnect` |
| Legacy workaround | `--link` (deprecated) | Not needed |

Measured this week:

```
default bridge, by name: phase:dns errorCode:EAI_AGAIN latencyMs:5005
default bridge, by IP:   ok:true latencyMs:13
user-defined, by name:   ok:true latencyMs:15
```

**Rule: never run multi-container applications on the default bridge.** Create a network per
application. Compose (Week 05) does this for you automatically.

## 6. The embedded DNS server

On a user-defined network, Docker writes this into every container:

```
nameserver 127.0.0.11
options ndots:0
# ExtServers: [host(192.168.65.7)]
```

`127.0.0.11` is Docker's **embedded DNS server**, reachable inside each container's namespace. For each
query it:

1. answers with the IP of a **container name** or **network alias**, but only for containers on a network
   the asking container is attached to;
2. forwards everything else to the external servers listed in `ExtServers`, which are taken from the
   host's configuration (or from `--dns`).

Things that follow from this:

- **Name scope is network scope.** A container cannot resolve a container it shares no network with.
  The lookup is forwarded upstream instead, and fails there, slowly on Docker Desktop (`EAI_AGAIN` after
  about 5 seconds in this week's measurements).
- **Names update immediately.** A stopped container's record disappears; a started one appears. Do not
  cache container IPs in your application.
- **`ndots:0`** means a bare name like `db` is tried as-is first, without search domains appended. That
  keeps service lookups to one query.
- **`--network-alias`** gives a container an extra name on a specific network. Several containers can
  share an alias.
- Custom `--dns` servers are used as the **upstream** for external names; container names still resolve
  through the embedded server.

## 7. DNS round-robin, and why it is not load balancing

When several containers share an alias, the embedded DNS returns all their addresses, in rotating order:

```
$ dig +short api
172.21.0.5
172.21.0.4
```

A client that opens a new connection per request will spread across them roughly evenly. Most real
clients do not: HTTP clients, database drivers and gRPC channels keep **persistent connections**, and a
persistent connection is pinned to whichever address it was opened to.

```
keep-alive on,  20 calls: 20 api-2
keep-alive off, 20 calls:  9 api-1, 11 api-2
```

And after the pinned backend was stopped and restarted, the client stayed on the other one. Nothing
rebalances a healthy connection. DNS round-robin distributes **connections at the moment they are
opened**; for per-request balancing you need a proxy (Week 05) or a client-side balancer.

## 8. Three different "ports"

| | Set by | What it controls |
| --- | --- | --- |
| **Container port** | The application: `server.listen(8080)` | Where the process listens inside its namespace. Other containers connect here |
| **Bind address** | The application: `listen(8080, '0.0.0.0')` | Which interfaces accept connections. `127.0.0.1` means "only from inside this container" |
| **Published port** | `docker run -p 127.0.0.1:18080:8080` | A rule forwarding **host** traffic into the container |

Two different mistakes produce the identical error, `ECONNREFUSED` in a few milliseconds:

- calling another container on its **published** port (that port exists only on the host);
- calling a container whose app **binds `127.0.0.1`**.

Only `ss -lnt` inside the target's namespace tells them apart:

```
LISTEN 0  511    0.0.0.0:8080   <- listening for everyone; the caller used the wrong port
LISTEN 0  511  127.0.0.1:8080   <- listening for itself only; the caller cannot be heard
```

**`EXPOSE` publishes nothing.** It is image metadata: documentation, plus the list `-P` uses to publish
every exposed port on a random host port. It is not needed for container-to-container traffic.

**Inside containers, bind `0.0.0.0`.** Control exposure with networks and `-p`, not by binding loopback.

## 9. Publishing safely: the host-side address

```
-p 18091:8080            ->  0.0.0.0:18091 and [::]:18091    every interface, IPv4 and IPv6
-p 127.0.0.1:18090:8080  ->  127.0.0.1:18090                 this machine only
```

The short form listens on **every** interface of the host. On a laptop that means anyone on the same
Wi-Fi can reach your database. On a server, it is worse: on Linux, Docker programs `iptables` directly
for published ports, and those rules are evaluated before the rules that host firewalls such as `ufw`
manage. A port can be published and reachable while `ufw status` claims it is blocked. The official fix
is to filter in the `DOCKER-USER` chain; the simpler habit is to publish only what must be reachable,
on the address it must be reachable on.

Least exposure, in order of preference:

1. Do not publish at all. Other containers reach it over a shared network.
2. Publish on `127.0.0.1`, and put a reverse proxy in front if outside access is needed.
3. Publish on a specific interface address.
4. Publish on all interfaces, deliberately, with a firewall you have tested.

### The `localhost` trap

`localhost` may resolve to IPv6 `::1` before `127.0.0.1`. If a different process listens on `[::1]:3000`
and your container is published on `127.0.0.1:3000`, both binds succeed, and `curl localhost:3000`
reaches the **other process**. This happened on the machine these exercises were written on:

```
127.0.0.1:3000 -> {"status":"ok","service":"container-on-3000"}
localhost:3000 -> HTTP 200 from ::1          <- a different application, answering 200
```

No error appears anywhere. Use `127.0.0.1` explicitly in scripts and health checks.

## 10. Containers and the host

| From inside a container, to reach... | Use |
| --- | --- |
| Another container | Its name, on a shared user-defined network |
| A service on the host (Docker Desktop) | `host.docker.internal` |
| A service on the host (Linux Engine) | `--add-host=host.docker.internal:host-gateway`, and the host service must listen on an address the bridge can reach |
| The container itself | `localhost` |

`localhost` from inside a container fails to reach the host for the reason in section 2: it is the
container's own loopback.

On Docker Desktop, `host.docker.internal` is answered by Docker's DNS (`192.168.65.254` here). On Linux
Engine it does not exist unless you add it; `host-gateway` is a special value that Docker replaces with
the host's address on the default bridge (typically `172.17.0.1`). Adding the flag everywhere makes the
same configuration work on both. In Compose:

```yaml
extra_hosts:
  - "host.docker.internal:host-gateway"
```

### Who is calling? Source addresses through published ports

```
direct, container to container:  backend saw 172.21.0.3   (the caller)
via a published port:            backend saw 172.21.0.1   (the gateway, for everyone)
```

Traffic arriving through a published port may reach the container with its source address replaced by
the gateway's: always on Docker Desktop, and on Linux depending on the userland-proxy configuration.
Logs, IP rate limiting and IP allow-lists then see one address for every user. Behind a reverse proxy,
the client address travels in `X-Forwarded-For`, which the backend must trust **only** from the proxy.

## 11. Segmentation: multi-network containers and `--internal`

Containers on different user-defined networks cannot reach each other: not by name (no DNS record), and
not by IP (Docker's isolation rules drop the packets). A container can join several networks, getting
one interface per network, and becomes the only path between them.

```mermaid
graph LR
    Host["host 127.0.0.1:18095"] --> web
    subgraph front["w4-front"]
        web
        api1["api (eth0)"]
    end
    subgraph back["w4-back (--internal)"]
        api2["api (eth1)"]
        db
    end
    web --> api1
    api2 --> db
```

`--internal` removes the network's route out, so its containers cannot reach the internet or the host,
and their ports cannot be published. Measured:

| Attempt | Result |
| --- | --- |
| `web` to `api` by name | OK |
| `api` to `db` by name | OK |
| `web` to `db` by name | `dns` `EAI_AGAIN`, 5,005 ms |
| `web` to `db` by IP | `connect` `ETIMEDOUT`, the full 3,000 ms timeout |
| `db` to the internet by name | `dns` `EAI_AGAIN` |
| `db` to the internet by IP | `connect` `ENETUNREACH`, 4 ms |
| `docker port db` | Empty, although `-p` was accepted |

What `--internal` does **not** do: isolate containers on the internal network from each other, or limit
a multi-homed container like `api`, which still reaches the internet through its other network. Segment
networks to limit **who can reach** the data; Week 07 limits **what a compromised container can do**.

`docker network connect` and `disconnect` work on running containers, without a restart. A container
connected to a user-defined network after starting on the default bridge switches to the embedded DNS
on the spot.

## 12. Special network modes

- **`--network none`**: loopback only. Use it for work that must be provably offline.
- **`--network container:<name>`**: share another container's namespace: same interfaces, same
  `localhost`, same ports. This is how debugging sidecars work, and how Kubernetes pods share a network.
- **`--network host`**: no isolation at all. The container's ports are the host's ports, `-p` is
  ignored, and nothing separates the container from the host's network. On Linux it removes the NAT hop,
  which matters for a very small number of high-throughput or multicast workloads. On Docker Desktop it
  is supported only from version 4.34, as an opt-in setting, and "host" still means the Docker VM's
  stack in several respects. Treat it as a last resort and never as a fix for a name or port mistake.

## 13. Reading a failure: phase, code and latency

The error code alone is ambiguous. The **phase** and **latency** narrow it down to a layer:

| Phase | Code | Typical latency | Usually means |
| --- | --- | --- | --- |
| DNS | `ENOTFOUND` | ms to seconds | The name does not exist from here: wrong network, default bridge, typo |
| DNS | `EAI_AGAIN` | seconds | The resolver did not answer in time: unknown name forwarded upstream, or no route to a resolver (`--internal`) |
| Connect | `ECONNREFUSED` | ms | Reached the host, nothing listening: wrong port, published port used internally, loopback bind, container stopped |
| Connect | `ETIMEDOUT` | the full timeout | Packets dropped: an IP on another network, a firewall, a stale IP |
| Connect | `ENETUNREACH` / `EHOSTUNREACH` | ms | No route at all from this container |
| Response | `ETIMEDOUT` | the full timeout | Connected fine; the application is slow or hung. Not a network problem |
| Response | `ECONNRESET` | varies | The other side, or something between, dropped an open connection |

This week's app reports all three fields, which is why five broken labs can be told apart in a minute.
A good production client logs the same three things.

## 14. Timeouts are a networking feature

A connection attempt to an address that drops packets does not fail; it waits. Measured with `curl` and
no timeout:

```
curl gave up after 134.516532s, exit=28
```

Over two minutes per request, during which a thread, a connection-pool slot or a queue worker is stuck.
Under load, one unreachable dependency then exhausts the caller's capacity, and the outage spreads.

- Set a **connect timeout** and a **total timeout** on every outbound call.
- Make them shorter than the timeout of whoever calls you, so failures propagate as errors, not as
  hangs.
- Retry only idempotent requests, with a limit and backoff, and only on errors where a retry can help.

## 15. Docker Desktop versus Linux Docker Engine

| Behaviour | Docker Desktop | Linux Docker Engine |
| --- | --- | --- |
| Where the bridge lives | Inside a Linux VM | On the host itself |
| `host.docker.internal` | Built in (DNS) | Add with `--add-host=...:host-gateway` |
| Unknown name lookup | Slow `EAI_AGAIN` (~5 s) in these measurements | Depends on the host resolver; often a fast `ENOTFOUND` |
| Source IP through a published port | Gateway address | Client IP preserved or not, depending on the userland proxy |
| Published ports versus host firewall | Docker Desktop's forwarding | `iptables` rules ahead of `ufw`; filter in `DOCKER-USER` |
| `--network host` | 4.34+, opt-in, limited | Full host stack |
| Container IPs from the host | Not routable | Routable from the host |

Write configuration that works on both: names on user-defined networks, `host-gateway` for the host,
`127.0.0.1` when publishing, and no container IPs anywhere.

## 16. The debugging toolkit

```bash
# What networks exist, and who is on one
docker network ls
docker network inspect w4net -f '{{range .Containers}}{{.Name}} {{.IPv4Address}}{{println}}{{end}}'

# Which networks a container is on, and its IP on each
docker inspect -f '{{range $k, $v := .NetworkSettings.Networks}}{{$k}} {{$v.IPAddress}}{{println}}{{end}}' be

# Published ports
docker port be

# DNS, from the client's point of view
docker run --rm --network w4net nicolaka/netshoot:v0.14 dig be
docker exec fe cat /etc/resolv.conf

# Listening sockets, from inside the target's namespace
docker run --rm --network container:be nicolaka/netshoot:v0.14 ss -lnt

# Can I reach it, and how long does it take?
docker run --rm --network w4net nicolaka/netshoot:v0.14 curl -sv -m 5 http://be:8080/health

# What is actually on the wire
docker run --rm --network container:be nicolaka/netshoot:v0.14 tcpdump -ni eth0 port 8080
```

Work from the bottom up: **name** (does it resolve, to what), then **route** (am I on that network), then
**port** (is anything listening there, on which address), then **application** (does it answer in time).
Stop at the first layer that fails.
