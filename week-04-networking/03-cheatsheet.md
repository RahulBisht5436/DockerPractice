# Week 04 Cheatsheet - Networking

## Networks

```bash
docker network ls
docker network create --label course=docker-practice app-net        # user-defined bridge
docker network create --internal back-net                           # no route out, no publishing
docker network create --subnet 10.50.0.0/24 fixed-net               # choose the range (avoid VPN clashes)
docker network inspect app-net
docker network inspect app-net -f '{{range .Containers}}{{.Name}} {{.IPv4Address}}{{println}}{{end}}'
docker network connect app-net web                                  # live, no restart
docker network connect --alias api app-net web                      # with an extra DNS name
docker network disconnect app-net web
docker network rm app-net                                           # fails while containers are attached
```

| Gotcha | Detail |
| --- | --- |
| The default `bridge` has no DNS | Always create a network for multi-container apps |
| Subnet clashes with a VPN or office LAN | Containers cannot reach that LAN; set `--subnet`, or configure `default-address-pools` |
| `docker network prune` | Removes **every** unused network, including other projects'. Delete by name or label |

## Running containers on networks

```bash
docker run -d --name api --network app-net app:1.0
docker run -d --name api --network app-net --network-alias backend app:1.0
docker run -d --network none job:1.0                                # loopback only
docker run --rm --network container:api nicolaka/netshoot:v0.14 ss -lnt   # share api's namespace
docker run -d --network host app:1.0                                # no isolation; -p ignored
```

A second network at `run` time: `docker run --network a --network b` works on Engine 25 and later;
`docker network connect` works everywhere.

## Publishing ports

```bash
-p 127.0.0.1:8080:3000      # host 127.0.0.1:8080 -> container 3000. The default to reach for
-p 8080:3000                # every host interface, IPv4 and IPv6
-p 127.0.0.1::3000          # random host port on 127.0.0.1
-p 127.0.0.1:8080:3000/udp  # UDP
-P                          # every EXPOSEd port, random host ports, all interfaces
docker port api             # what is published, and where
```

| Gotcha | Detail |
| --- | --- |
| `EXPOSE` publishes nothing | Metadata only; used by `-P` |
| `-p` is irrelevant between containers | Containers use the container port |
| `-p` on an `--internal`-only container | Accepted, silently does nothing |
| Linux: published ports bypass `ufw` | Docker's `iptables` rules come first; filter in `DOCKER-USER` |
| `localhost` may be `::1` | Use `127.0.0.1` in scripts and health checks |

## DNS

```bash
docker exec web cat /etc/resolv.conf                     # 127.0.0.11 on user-defined networks
docker run --rm --network app-net nicolaka/netshoot:v0.14 dig +short api
docker run --rm --network app-net nicolaka/netshoot:v0.14 dig api   # full answer, timing, status
docker run --dns 1.1.1.1 ...                             # upstream for EXTERNAL names only
docker run --add-host db.local:10.0.0.5 ...              # static /etc/hosts entry
docker run --add-host host.docker.internal:host-gateway ...   # the host, on Linux too
```

## The host

| From a container, to... | Use |
| --- | --- |
| Another container | Its name, on a shared user-defined network |
| The host, Docker Desktop | `host.docker.internal` |
| The host, Linux Engine | `--add-host=host.docker.internal:host-gateway` |
| Itself | `localhost` |

## Debugging, bottom up

```bash
# 1. Name: does it resolve here, and to what?
docker run --rm --network app-net nicolaka/netshoot:v0.14 dig +short api

# 2. Route: are the two containers on a shared network?
docker inspect -f '{{range $k, $v := .NetworkSettings.Networks}}{{$k}} {{$v.IPAddress}}{{println}}{{end}}' web api

# 3. Port: is anything listening, and on which address?
docker run --rm --network container:api nicolaka/netshoot:v0.14 ss -lnt

# 4. Application: does it answer, and how fast?
docker run --rm --network app-net nicolaka/netshoot:v0.14 curl -sv -m 5 http://api:3000/health

# On the wire
docker run --rm --network container:api nicolaka/netshoot:v0.14 tcpdump -ni eth0 port 3000
```

## Error codes

| Phase | Code | Latency | Look at |
| --- | --- | --- | --- |
| DNS | `ENOTFOUND`, `EAI_AGAIN` | ms to ~5 s | Shared network? Default bridge? Typo? `--internal`? |
| Connect | `ECONNREFUSED` | ms | Container port, bind address (`ss -lnt`), is it running? |
| Connect | `ETIMEDOUT` | full timeout | Wrong network, stale IP, firewall |
| Connect | `ENETUNREACH`, `EHOSTUNREACH` | ms | No route: `--internal`, `--network none` |
| Response | `ETIMEDOUT` | full timeout | The application, not the network |
| Response | `ECONNRESET` | varies | Peer killed, proxy idle timeout, keep-alive mismatch |

## PowerShell equivalents

```powershell
curl.exe -s http://127.0.0.1:18080/upstream | ConvertFrom-Json        # readable result
Get-NetTCPConnection -State Listen -LocalPort 3000                     # who owns a host port
(docker inspect api | ConvertFrom-Json)[0].NetworkSettings.Networks    # networks and IPs
docker ps -aq --filter label=course=docker-practice | ForEach-Object { docker rm -f $_ }
```

Network names containing a hyphen need `index` in Go templates:
`docker inspect -f '{{(index .NetworkSettings.Networks "w4-back").IPAddress}}' db`. In PowerShell, the
double quotes inside that template are stripped when passed to `docker`, so use `ConvertFrom-Json`
instead.
