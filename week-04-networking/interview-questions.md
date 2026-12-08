# Week 04 Interview Questions - Networking

---

## Level 1 - Junior and mid-level

### Q1. Two containers are running. One cannot reach the other by name. What is the most likely cause?

**Short answer**: They are on the default `bridge` network, which has no name resolution, or they are on
two different networks.

**Deeper explanation**: Container names resolve through Docker's embedded DNS server (`127.0.0.11`), which
only exists on user-defined networks and only answers for containers on networks the caller shares. On
the default bridge, `/etc/resolv.conf` points at the host's resolver, which has never heard of the
container. Fix: `docker network create app-net`, and run or `docker network connect` both containers on
it.

**Follow-ups**: "Why does it work by IP?" (The route exists; only the name is missing.) "Why not just
use the IP?" (It changes on every recreate.)

---

### Q2. What does `-p 8080:3000` mean, and what does it not do?

**Short answer**: Traffic arriving at the **host** on port 8080, on every interface, is forwarded to port
3000 in the container.

**Deeper explanation**: It does not affect container-to-container traffic: other containers on the same
network connect to port 3000 directly. It publishes on all interfaces, IPv4 and IPv6, so anyone who can
reach the host can reach the service; `-p 127.0.0.1:8080:3000` restricts it to the local machine. It does
not make the app listen on anything: if the app binds `127.0.0.1` inside the container, the forwarded
traffic still finds nothing.

---

### Q3. What does `EXPOSE` do in a Dockerfile?

**Short answer**: It records which port the image's application listens on. It publishes nothing.

**Deeper explanation**: It is documentation, and the list that `docker run -P` uses to publish every
exposed port on random host ports. It is not required for containers to talk to each other, and it does
not open a firewall.

---

### Q4. Your application connects to `localhost:5432` for Postgres. It worked on your laptop; inside a container it fails. Why?

**Short answer**: Every container has its own network namespace, so `localhost` inside the container is
the container itself, and Postgres is not in it.

**Deeper explanation**: If Postgres runs in another container, connect to its name on a shared network
(`db:5432`). If it runs on the host, use `host.docker.internal` (Docker Desktop, or Linux with
`--add-host=host.docker.internal:host-gateway`). The error is `ECONNREFUSED`, in milliseconds, because
the packet reached the container's own loopback and nothing listens there.

---

### Q5. A service works with `docker exec api curl localhost:3000`, but other containers get "connection refused". What do you check?

**Short answer**: The bind address. The app is listening on `127.0.0.1` inside its container.

**Deeper explanation**: Prove it with `ss -lnt` in the container's namespace
(`docker run --rm --network container:api nicolaka/netshoot ss -lnt`): `127.0.0.1:3000` instead of
`0.0.0.0:3000`. Many dev servers and framework defaults bind loopback. Configure the app to bind
`0.0.0.0` in containers, and control exposure with networks and `-p`.

---

### Q6. What is the difference between `--network host` and the default bridge?

**Short answer**: With `host`, the container has no network namespace of its own; it uses the host's
interfaces and ports directly. With bridge, it has its own namespace connected to a virtual switch.

**Deeper explanation**: `host` removes the NAT hop and `-p` is ignored. It also removes network
isolation entirely: the container can bind any host port and see host-local services. It behaves
differently on Docker Desktop, where it is supported only in recent versions as an opt-in. Use it for
specific performance or discovery needs on Linux, never to make a name or port mistake go away.

---

## Level 2 - Senior

### Q7. Explain what happens, step by step, when container `web` calls `http://api:8080`.

**Answer**:

1. The HTTP client asks the resolver for `api`. `/etc/resolv.conf` points at `127.0.0.11`, Docker's
   embedded DNS, inside `web`'s namespace.
2. The embedded DNS finds a container or alias `api` on a network `web` is attached to, and returns its
   IP. Unknown names are forwarded to the configured upstream servers.
3. `web`'s routing table sends the packet out of the `eth0` attached to that network's subnet.
4. `eth0` is one end of a veth pair; the other end is plugged into the network's Linux bridge on the
   host (inside the VM on Docker Desktop).
5. The bridge forwards the frame to `api`'s veth, and it arrives on `api`'s `eth0`.
6. The kernel in `api`'s namespace delivers it to whatever listens on port 8080 on that interface's
   address, or on `0.0.0.0`. No published port and no NAT is involved.

**Follow-ups**: "Where would each common mistake break this chain?" (Step 2: default bridge or no shared
network. Step 3: an IP on another network, packets dropped. Step 6: wrong port or loopback bind.)

---

### Q8. You scale a service to three replicas behind a network alias. One replica gets almost all the traffic. Why?

**Answer**: DNS round-robin distributes **connections**, not requests. The embedded DNS returns all three
IPs in rotating order, but clients with persistent connections (HTTP keep-alive, connection pools, gRPC
channels) resolve once and reuse that connection indefinitely. In this course's measurements, 20 of 20
requests went to one replica with keep-alive on, and 9/11 with it off.

It gets worse after a rolling restart: clients fail over to the surviving replicas and **never come
back**, because nothing tells a healthy connection to rebalance.

**Fixes**: a reverse proxy or load balancer that balances per request (Nginx, Envoy, Traefik, or the
orchestrator's service proxy); a client-side balancer that resolves periodically; or a maximum
connection lifetime so clients reconnect regularly.

---

### Q9. A call fails with `ETIMEDOUT`. Is the network broken or is the service slow?

**Answer**: It depends on the **phase**, which the error code alone does not tell you.

- **Timed out while connecting**: no SYN-ACK came back. Packets are being dropped: an IP on a network the
  caller is not attached to, a stale IP, a firewall. The service may be perfectly healthy.
- **Timed out after connecting**: the TCP handshake succeeded, so routing and the port are fine, and the
  application did not respond in time. That is an application or dependency problem.

Contrast with `ECONNREFUSED`, which comes back in milliseconds: the host was reached and actively said
nothing listens there. A client that logs the phase and latency alongside the error code makes this
distinction instant; most do not, which is why "network issue" is the most over-diagnosed cause in
incidents.

---

### Q10. Why is publishing a database port with `-p 5432:5432` risky, even behind a host firewall?

**Answer**: Three reasons:

1. **All interfaces.** Without an address, the port is published on every host interface, IPv4 and IPv6.
2. **Firewall bypass on Linux.** Docker writes its own `iptables` rules for published ports, and they are
   evaluated before rules managed by tools such as `ufw`. `ufw status` can say the port is blocked while
   it is reachable. Filtering belongs in the `DOCKER-USER` chain.
3. **Unnecessary.** Application containers reach the database over a shared network. Nothing needs the
   host port except, sometimes, a developer.

Better: do not publish; or publish on `127.0.0.1` for local tools; or on a specific private interface
with tested filtering. Then scan from outside (`nmap`) to verify, because firewall configuration is a
claim until a test proves it.

---

### Q11. How do you reach a service on the host from a container, portably across Docker Desktop and Linux?

**Answer**: Use the name `host.docker.internal`, and always add
`--add-host=host.docker.internal:host-gateway` (in Compose: `extra_hosts`). Docker Desktop provides the
name via DNS; Linux Engine does not, and `host-gateway` resolves to the host's address on the default
bridge.

On Linux, the host service must also listen on an address the bridge can reach. A service bound to
`127.0.0.1` on the host is unreachable from containers even with the right name. And the host firewall
must allow traffic from the Docker subnets.

The better question is often "why is that service on the host?". Running it as a container on the same
network removes the special case.

---

### Q12. How would you debug connectivity to a container whose image has no shell or tools?

**Answer**: Share its network namespace with a tools container:

```bash
docker run --rm -it --network container:api nicolaka/netshoot
```

Inside, `localhost` is `api`'s loopback, `ss -lnt` shows `api`'s listening sockets, and `tcpdump -i eth0`
sees `api`'s traffic, without changing or restarting `api`. For the client's point of view, run netshoot
**on the same network** instead (`--network app-net`) and use `dig` and `curl`.

Work bottom up: name, route, port, application. Stop at the first layer that fails, and collect the
evidence before changing anything.

---

## Level 3 - Architect and staff

### Q13. Design the network topology for a three-tier application on a single Docker host.

**Answer**:

- **Networks per trust zone**: `edge` (reverse proxy and web), `app` (web and API), and `data` (API and
  databases) created with `--internal`, so the data tier has no egress and cannot be published.
- **Only the proxy publishes**, on 80 and 443, or on `127.0.0.1` if a host-level load balancer fronts it.
  Nothing else has `-p`.
- **Multi-homed only where a tier boundary is crossed**: the API sits on `app` and `data`; the web tier
  never touches `data`.
- **Names everywhere**, never IPs. Fixed `--subnet` ranges chosen to avoid VPN and office LAN clashes.
- **Verify isolation with tests that must fail**: web to db by name and by IP, db to the internet. Run them
  in CI against the composed stack, so a future change that collapses networks is caught.
- **Know the limits**: segmentation restricts who can reach the data tier, not what a compromised
  multi-homed API can do. Egress control for the API (an egress proxy, or allow-listing at a firewall) and
  container hardening (Week 07) cover that.

---

### Q14. An incident report says "intermittent network issues between services". How do you turn that into a diagnosis?

**Answer**: Replace "network issues" with data.

1. **Classify the failures** by phase, error code and latency from client logs or traces. "Intermittent"
   usually resolves into one dominant pattern.
2. **Map each pattern to a layer**:
   - DNS timeouts: resolver overload, `ndots` and search-domain amplification, or an upstream resolver
     issue;
   - `ECONNREFUSED` bursts: deploys and restarts, with clients connecting before readiness;
   - `ECONNRESET` on idle connections: a keep-alive timeout mismatch, where the server or a proxy closes
     idle connections sooner than the client's pool expects;
   - connect timeouts: conntrack table exhaustion, port exhaustion on NAT, or a dropped route.
3. **Correlate with events**: deploys, scaling, host maintenance, certificate rotation.
4. **Fix the system, not the symptom**: timeouts and bounded retries with backoff for idempotent calls,
   readiness gating before traffic, client idle timeouts shorter than server and proxy idle timeouts, and
   dashboards that show error rates by phase.

**The staff-level signal**: refusing to accept "network issues" as a root cause, and building the
observability that makes the next incident a five-minute diagnosis.

---

### Q15. When would you move from single-host Docker networking to an orchestrator's networking model, and what changes?

**Answer**: When services span hosts, when you need per-request load balancing and health-aware routing
as a platform feature, or when policy (who may talk to whom) must be declared and enforced centrally.

What changes:

- **Addressing**: an overlay or a routed pod network gives every workload an IP reachable across hosts;
  single-host bridges do not.
- **Service discovery**: stable virtual IPs or DNS names that front a changing set of replicas, with
  health-aware endpoint lists, replace the embedded DNS returning container IPs.
- **Load balancing**: per-connection balancing by the service proxy, and per-request with a service mesh
  or ingress.
- **Policy**: declarative network policies (default deny, allow by label) replace "which networks did I
  attach this container to".
- **What stays the same**: namespaces, veth pairs, the phase-based failure taxonomy, the importance of
  binding `0.0.0.0`, timeouts, and the fact that persistent connections pin to one backend.

The architect-level point is that the concepts from this week transfer directly, and that the move should
be driven by a concrete need (multi-host, policy, rollout safety) rather than by fashion.

---

### Q16. A security review finds that every container on a host can reach the internet. Should you block it, and how?

**Answer**: Usually yes, for anything that does not need it, because unrestricted egress turns any
compromise into a data-exfiltration and command-and-control channel.

- **Inventory first**: which services genuinely need egress, and to where (payment API, object storage,
  package registries at build time only).
- **Default deny by topology**: put data stores and internal services on `--internal` networks.
- **Controlled egress for the rest**: route through an egress proxy with an allow-list of destinations,
  or enforce allow-lists at the host firewall (`DOCKER-USER` chain) or cloud network layer.
- **Do not forget DNS**: an open resolver path is an exfiltration channel too; restrict which resolvers
  are reachable.
- **Builds versus runtime**: dependency downloads happen at build time in CI, not at container start, so
  runtime egress can be much tighter.
- **Measure and alert** on denied egress, which is often the first visible sign of a compromise.

The trade-off to state: tighter egress costs operational effort (every new dependency needs an allow-list
change), so apply it in proportion to the data's sensitivity.
