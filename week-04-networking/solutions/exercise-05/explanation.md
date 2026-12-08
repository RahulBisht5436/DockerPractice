# Exercise 5 - Explanation

Do not read this before you have written your own five records.

## The method

Every lab is solved the same way, in this order:

1. **Phase and latency first.** They narrow the search before you open any configuration.

   | Phase, latency | Look at |
   | --- | --- |
   | `dns`, seconds | Which networks the two containers share |
   | `connect`, `ECONNREFUSED`, milliseconds | The target's port and bind address (`ss -lnt` in its namespace) |
   | `connect`, `ETIMEDOUT`, the full timeout | Routes and networks: the target is not reachable from here |
   | Nothing from the host at all | Port publishing (`docker port`, the `PORTS` column) |

2. **Evidence before change.** A command whose output proves the cause. If you cannot produce one, you
   have a guess, not a diagnosis.
3. **Fix configuration, not the image**, and verify with the same call that showed the symptom.

## lab1: the default bridge

```
symptom:  ok:false phase:dns errorCode:EAI_AGAIN latencyMs:5005
evidence: web on [bridge ] api on [bridge ]; UPSTREAM_URL=http://lab1-api:8080/whoami
          nameserver 192.168.65.7
fixed:    ok:true resolvedAddress:172.27.0.2 latencyMs:10
```

- **Cause**: both containers are on the default bridge, which has no name resolution; `resolv.conf` points
  at the host's resolver.
- **Fix**: `docker network create lab1-net`, then `docker network connect lab1-net` for both containers.
  No restart was needed: connecting `lab1-web` to a user-defined network switched its resolver to
  `127.0.0.11` on the spot.

## lab2: the published port

```
symptom:  ok:false phase:connect errorCode:ECONNREFUSED resolvedAddress:172.22.0.2 latencyMs:6
evidence: UPSTREAM_URL=http://lab2-api:18212/whoami; 8080/tcp -> 127.0.0.1:18212
          LISTEN 0  511  0.0.0.0:8080  0.0.0.0:*
```

- **Cause**: the client calls the host-published port 18212; inside the network the API listens on 8080.
- **Fix**: `UPSTREAM_URL=http://lab2-api:8080/whoami`. The solution also recreated `lab2-api`
  **without** `-p`, because nothing on the host needs to call it. A port that does not need publishing
  should not be published.

## lab3: the loopback bind

```
symptom:  ok:false phase:connect errorCode:ECONNREFUSED resolvedAddress:172.23.0.2 latencyMs:6
evidence: UPSTREAM_URL=http://lab3-api:8080/whoami; api env: BIND_HOST=127.0.0.1
          LISTEN 0  511  127.0.0.1:8080  0.0.0.0:*
```

- **Cause**: same symptom as lab2, different cause. The URL and port are correct, and the API listens
  only on its own loopback interface.
- **Fix**: recreate the API without `BIND_HOST`, so it binds `0.0.0.0`.

This pair is the reason step 2 of the method exists. An engineer who saw lab2 first and "knows" that
`ECONNREFUSED` means a wrong port will waste time on lab3's URL, which is correct.

## lab4: an IP on another network

```
symptom:  ok:false phase:connect errorCode:ETIMEDOUT resolvedAddress:172.25.0.2 latencyMs:3008
evidence: web on [lab4-front ] api on [lab4-back ]; UPSTREAM_URL=http://172.25.0.2:8080/whoami
fixed:    ok:true resolvedAddress:172.24.0.3 latencyMs:10
```

- **Cause**: two faults stacked. The client uses a hardcoded IP, and that IP is on a network the client
  is not attached to, so the packets are dropped and the call times out.
- **Fix**: connect the API to `lab4-front` and point the client at the **name** `lab4-api`. Note that
  the fixed call resolved to `172.24.0.3`, the API's address on the front network; the old IP would still
  have failed. Fixing only the network and keeping the IP does not work, and fixing only the name (without
  a shared network) produces a DNS failure instead.

## lab5: the `--internal` network

```
symptom from host: curl exit 7                        <- connection refused
evidence: docker port []; internal=true
symptom inside: ok:false phase:dns errorCode:EAI_AGAIN latencyMs:5004
fixed:    ok:true resolvedAddress:104.20.23.154 latencyMs:22
```

- **Cause**: `lab5-web` is only on an `--internal` network. That removes its route to the internet (the
  DNS failure inside) **and** disables its port publishing (nothing on 18205, even though it was started
  with `-p`).
- **Evidence technique**: when a container cannot be called from the host, call it from **inside its own
  namespace**: `docker run --rm --network container:lab5-web nicolaka/netshoot:v0.14 curl -s localhost:8080/upstream`.
- **Fix**: connect `lab5-web` to a second, normal network. Both problems disappeared without a restart:
  the published port became active, and the call went out through the new network.

This lab needs internet access to pass once fixed. If your machine is offline, the fixed call fails
again, now with a different cause, which is the third hint.

## A runbook rule worth keeping

> When a call between containers fails, first record the **phase** and **latency**, then prove the cause
> from inside the target's network namespace before changing anything. Never fix by switching to an IP
> address, `--network host`, or a published port.

## Common mistakes

| Mistake | Why it is wrong |
| --- | --- |
| Fixing lab1 by hardcoding the API's IP | Works until the next recreate, then becomes lab4 |
| Fixing lab3 by publishing the API's port | Publishing affects the host, not other containers |
| Fixing lab4 with `--network host` | Removes isolation for that container entirely, and behaves differently on Docker Desktop |
| Fixing lab5 by removing `--internal` from the network | Exposes everything else on that network to the internet too; connect only the service that needs egress |
| Fixing without recording evidence first | The next person cannot tell a fix from a coincidence |
