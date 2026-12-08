# Exercise 2 - Explanation

## The three numbers people mix up

| Term | Set by | Controls | Affects |
| --- | --- | --- | --- |
| **Container port** | The application (`PORT=8080`, `server.listen(8080)`) | Where the process listens inside its own network namespace | Everyone: other containers connect here |
| **Bind address** | The application (`BIND_HOST`, `listen(port, host)`) | Which of the container's interfaces accept connections | `127.0.0.1` means only the container itself |
| **Published port** | `docker run -p [hostip:]hostport:containerport` | A forwarding rule from the host into the container | Only traffic arriving at the **host** |

Container-to-container traffic never touches the published port. It goes straight from one container's
interface to the other's, across the bridge.

## Task 2: calling the published port

```
8080/tcp -> 127.0.0.1:18090
be:18090 (published port):  ok:false phase:connect errorCode:ECONNREFUSED resolvedAddress:172.21.0.2 latencyMs:6
be:8080 (container port):   ok:true  resolvedAddress:172.21.0.2 latencyMs:11 service:backend
```

DNS worked (`resolvedAddress` is `be`'s IP), and the connection was refused in 6 ms: the packet reached
`be`'s interface, and nothing was listening on port 18090 there. Port 18090 exists only on the host.

## Tasks 3 and 4: same error, different cause

```
be-lo:8080 (bound 127.0.0.1): ok:false phase:connect errorCode:ECONNREFUSED latencyMs:6

--- ss -lnt in be:
LISTEN 0  511    0.0.0.0:8080   0.0.0.0:*
--- ss -lnt in be-lo:
LISTEN 0  511  127.0.0.1:8080   0.0.0.0:*
```

Both calls fail with `ECONNREFUSED` in single-digit milliseconds. Only `ss -lnt` inside the target's
network namespace distinguishes them:

- In task 2, `be` listens on `0.0.0.0:8080`, and the client knocked on port 18090. **Wrong port.**
- In task 3, `be-lo` listens on the right port, but only on its loopback interface. A connection
  arriving on `eth0` finds no listener. **Wrong bind address.**

`127.0.0.1` inside a container means "this container only". Code that defaults to `localhost` (many dev
servers, some framework defaults, `flask run`, Vite) works on a laptop and fails in a container. Bind
`0.0.0.0` inside containers, and control exposure with networks and `-p` instead.

`docker run --network container:<name> nicolaka/netshoot` is the technique to remember: it puts a
toolbox in the **same network namespace** as the target, so `ss`, `curl localhost`, and `tcpdump` see
exactly what the target sees, even if its image has no shell.

## Task 5: `EXPOSE` and `-P`

```
{"8080/tcp":{}}
8080/tcp -> 0.0.0.0:32769
```

`EXPOSE 8080` in the Dockerfile is **metadata**. It does not publish anything, does not open a firewall,
and is not required for container-to-container traffic. It has two effects: it documents the port, and
`-P` (publish all) uses it to publish every exposed port on a random high host port, **on all
interfaces**. `-P` is handy for a quick test and wrong for anything else, because the port changes on
every run and is reachable from your network.

## Task 6: the host-side bind address

```
-p 18091:8080           -> 8080/tcp -> 0.0.0.0:18091  8080/tcp -> [::]:18091
-p 127.0.0.1:18090:8080 -> 8080/tcp -> 127.0.0.1:18090
```

Without a host IP, `-p` listens on **every** host interface, IPv4 and IPv6. Anyone who can reach your
machine can reach the container, which on a laptop means the café's Wi-Fi. With `127.0.0.1:`, only
processes on your own machine can.

On a Linux server there is an additional trap: Docker inserts its own `iptables` rules for published
ports, and those rules are evaluated before the rules a host firewall such as `ufw` manages, so a port
published on `0.0.0.0` can be reachable even when `ufw` says it is blocked. Publish on a specific address,
or not at all, and filter in the `DOCKER-USER` chain. The links in `02-resources.md` cover this.

## Task 7: the `localhost` trap

On the machine these solutions were recorded on, another project's Node.js dev server listened on
`[::1]:3000`:

```
LocalAddress LocalPort OwningProcess proc
::1               3000         29220 node
```

Docker happily published a container on `127.0.0.1:3000`, because that is a different socket:

```
127.0.0.1:3000 -> {"status":"ok","service":"container-on-3000"}
localhost:3000 -> HTTP 200 from ::1
```

`localhost` resolved to `::1` first, and the request went to the **other application**, which also
answered 200. Nothing failed. A health check, a test suite or a developer would conclude that the
container was working, while it was never called.

Prevention:

- Call `127.0.0.1` explicitly in scripts and health checks, as every script in this course does.
- When something "works" but behaves strangely, check what actually answered: `curl -v` prints the
  address it connected to, and `Get-NetTCPConnection -State Listen` or `ss -lntp` shows who owns a port.

## Common mistakes

| Mistake | Symptom | Fix |
| --- | --- | --- |
| Calling another container on its published port | `ECONNREFUSED`, fast | Use the container port |
| App binds `127.0.0.1` / `localhost` inside the container | `ECONNREFUSED` from other containers; works with `docker exec curl localhost` | Bind `0.0.0.0` |
| `-p 5432:5432` for a database on a laptop or server | Database reachable from the network | `-p 127.0.0.1:5432:5432`, or do not publish |
| Believing `EXPOSE` publishes a port | Nothing reachable from the host | `-p` |
| Testing with `localhost` | Another process answers | Use `127.0.0.1`; check `curl -v` |
