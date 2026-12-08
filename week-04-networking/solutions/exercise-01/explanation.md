# Exercise 1 - Explanation

## Part A: the default bridge has no names

```
default bridge, by name: ok:false phase:dns errorCode:EAI_AGAIN latencyMs:5005
nameserver 192.168.65.7
default bridge, by IP 172.17.0.2: ok:true latencyMs:13 service:backend
```

**Root cause in one sentence**: on the default `bridge` network, a container's `/etc/resolv.conf` points
at the host's resolver (`192.168.65.7` is Docker Desktop's), which knows nothing about container names,
so `be` cannot be resolved, while the network path itself is fine, which is why the IP works.

Three things to take from the output:

1. **The phase tells you where to look.** `dns` means the packets never left; there is nothing to fix in
   ports, binds or firewalls yet.
2. **The latency is a clue.** Five seconds is a resolver timing out, not a "no such name" answer. On
   Docker Desktop the unknown name is forwarded to the host's DNS proxy, which does not answer in time,
   so Node reports `EAI_AGAIN` ("try again"). In other runs, and on other hosts, the same mistake comes
   back as `ENOTFOUND` after a few seconds. Treat both as "this name does not resolve here".
3. **Working by IP is not a fix.** The default bridge hands out addresses from a pool, and the next `run`
   can give `be` a different one. Legacy `--link` papered over this; it is deprecated. The fix is a
   user-defined network.

## Part B: the embedded DNS server

```
w4net, by name:          ok:true latencyMs:15 service:backend
nameserver 127.0.0.11
options ndots:0
# ExtServers: [host(192.168.65.7)]
```

On a user-defined network, Docker writes `nameserver 127.0.0.11` into the container. That address is
Docker's **embedded DNS server**, reached inside the container's own network namespace. It answers for:

- container names and network aliases on the networks this container is attached to;
- everything else, by forwarding to the "ExtServers" listed in the generated comment, here the host's
  resolver.

`ndots:0` means every name, even a bare `be`, is tried as-is first rather than having search domains
appended, which keeps service-name lookups to a single query.

The `dig` from the default bridge shows the other side of the same coin:

```
;; communications error to 192.168.65.7#53: timed out
```

That container asked the host's resolver about `be`, and got nothing back.

**Scope rule**: a name resolves only for containers that share a network with it. Containers on two
different user-defined networks cannot resolve each other either; exercise 4 shows that.

## Part C: aliases and round-robin

```
dig +short api   ->  172.21.0.5
                     172.21.0.4
keep-alive on,  20 calls:  20 api-2
keep-alive off, 20 calls:   9 api-1   11 api-2
```

`--network-alias api` puts both containers behind one DNS name, and the embedded server returns both
A records in rotating order. That is **DNS round-robin**, and the two tallies show what it is and is not:

- **With keep-alive (the default for most HTTP clients, and for this app)**, the client resolves once,
  opens one TCP connection and reuses it. Every request goes to the same backend: 20 of 20, in every run
  of this exercise. DNS never gets asked again while the connection lives.
- **Without keep-alive**, each request resolves and connects anew, and gets roughly an even split. Not
  exactly even: the client takes the first answer, and the rotation is not a strict alternation.

So DNS round-robin distributes **connections**, not requests, and only when clients reconnect. For real
load balancing, put a proxy in front (Week 05 uses Compose with a reverse proxy, and Week 08 discusses
orchestrators), or use a client that does its own balancing.

### Failover, and the lack of fail-back

```
pinned to api-1; stopping it
after stop,    8 calls:  8 api-2
after restart, 8 calls:  8 api-2
```

Stopping the pinned backend caused **no failed calls**, which is the good half:

- `docker stop` sends `SIGTERM`, and the app closes its server, which closes idle keep-alive connections.
- Docker removes the stopped container's record from the embedded DNS immediately.
- The client's next call opens a new connection and resolves a name that now has only one answer.

The bad half: after `api-1` came back, the client stayed pinned to `api-2`. Nothing tells a client with a
healthy persistent connection to rebalance. In production this is how one replica ends up with all the
traffic after a rolling restart. The usual mitigations are a maximum connection lifetime or a request
count after which the client reconnects, or a proxy that balances per request.

The graceful part is not guaranteed either. A backend that is **killed** (`docker kill`, or an
out-of-memory kill) does not close its connections cleanly, and the client's next request on the dead
connection fails with `ECONNRESET` or a timeout. That is one reason clients need timeouts and a retry
policy for idempotent requests.

## Common mistakes

| Mistake | Symptom | Fix |
| --- | --- | --- |
| Using the default bridge for multi-container apps | `ENOTFOUND` / `EAI_AGAIN` by name, works by IP | User-defined network |
| Hardcoding a container IP | Works until the next recreate | Use the container name or an alias |
| Expecting DNS round-robin to balance requests | One replica takes everything | Proxy, or reconnect periodically |
| Reading `EAI_AGAIN` as "DNS is down" | Debugging the host's DNS | Check which networks the two containers share |
| Using `--link` | Deprecated, one-directional | User-defined network |
