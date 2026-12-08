# Exercise 4 - Explanation

## The topology, verified

```
web -> api (name):          ok:true  resolvedAddress:172.22.0.2 latencyMs:11 service:api
api -> db  (name):          ok:true  resolvedAddress:172.23.0.2 latencyMs:16 service:db
web -> db  (name):          ok:false phase:dns     errorCode:EAI_AGAIN  latencyMs:5005
web -> db  (IP 172.23.0.2): ok:false phase:connect errorCode:ETIMEDOUT  latencyMs:3007
db  -> internet:            ok:false phase:dns     errorCode:EAI_AGAIN  latencyMs:5004
db published port?          []
```

Every rule holds, and each failure fails **in a different way**, which is worth knowing by heart:

| Attempt | Fails at | Why |
| --- | --- | --- |
| `web` to `db` by name | DNS | The embedded DNS only answers for containers on networks `web` is attached to. `db` is not on `w4-front`, so the name is forwarded to the host's resolver, which does not know it. |
| `web` to `db` by IP | Connect, after the full timeout | `web` has no interface on `w4-back`, so the SYN leaves through `web`'s default route and is **dropped** by Docker's isolation rules between bridge networks. A drop produces no reply at all, so the client waits. |
| `db` to the internet | DNS | `--internal` gives the network no route out, and the embedded DNS does not resolve external names for it (`nslookup example.com` returns `SERVFAIL`). By IP, the call fails in milliseconds with `ENETUNREACH`, because the container has no default route at all. |

Isolation between user-defined networks is the default. You did not write a firewall rule; Docker did.

## Task 4: multi-homed containers

```
eth0@if747   UP   172.22.0.2/16     <- w4-front
eth1@if748   UP   172.23.0.3/16     <- w4-back
```

`api` has one interface per network, and one embedded-DNS view covering both, which is what makes it the
only container that can reach both `web`'s and `db`'s networks. This is the normal shape of a tiered
service: the **API is the bridge**, and nothing else is.

## Task 5: what no timeout looks like

```
curl gave up after 134.516532s, exit=28
```

Without an application timeout, a connection attempt to a dropped address hangs until the kernel gives
up retrying the SYN, which took 134 seconds here. The app in this course has a 3-second timeout, so the
same mistake costs 3 seconds and comes with a diagnosis. In production, a missing timeout turns one
unreachable dependency into a pile-up: every request thread or connection waits two minutes, and the
caller runs out of capacity long before the dependency recovers.

**Every outbound call needs a connect timeout and a total timeout**, and they should be shorter than the
timeout of whoever is calling you.

## Task 6: live changes

```
after disconnect, api -> db: ok:false phase:dns errorCode:EAI_AGAIN latencyMs:5004
after reconnect,  api -> db: ok:true  resolvedAddress:172.23.0.2 latencyMs:3 service:db
```

`docker network connect` and `disconnect` act on a **running** container, with no restart: the interface
appears or disappears, and so do the names the container can resolve. That is useful for debugging (attach
a container to a network for a moment), and it is also why network membership belongs in configuration
(Compose, Week 05) rather than in hand-run commands that nobody remembers.

## Task 7: `--network none`

```
lo   UNKNOWN   127.0.0.1/8 ::1/128
```

Loopback only, no route anywhere. Use it for jobs that must not have network access at all: processing
untrusted files, running a build step that should be hermetic, or proving a test does not depend on the
network.

## What `--internal` does and does not do

It **does**:

- remove the route out of the network, so containers cannot reach the internet or the host;
- stop port publishing: `-p` on an internal-only container is accepted and silently has no effect, as
  `docker port db` printing nothing shows (exercise 5 uses this as a clue).

It **does not**:

- isolate containers **on** the internal network from each other, because they can all talk freely;
- protect a multi-homed container: `api` still has internet access through `w4-front`, so a compromised
  `api` can still exfiltrate data. Segmentation limits who can reach `db`, not what `api` can do.

## Common mistakes

| Mistake | Symptom | Fix |
| --- | --- | --- |
| Putting every service on one network | `web` can reach the database directly | Front and back networks; only the API on both |
| Expecting `-p` to work on an `--internal` network | Nothing on the host port, no error | Put the published service on a normal network |
| No client timeout | Requests hang for minutes | Connect and total timeouts on every outbound call |
| Reading `ETIMEDOUT` as "the service is slow" | Tuning the service | Check the `phase`: `connect` means unreachable |
| Assuming `--internal` contains a multi-homed container | Data exfiltration via the other network | Limit what that container can reach, too |
