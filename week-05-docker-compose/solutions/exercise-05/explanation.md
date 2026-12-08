# Exercise 5 - Explanation

## Task 1: scaling workers

```
workers=1: 30 jobs (200 ms each) posted and drained in 6851 ms
workers=3: 30 jobs (200 ms each) posted and drained in 2539 ms
   709a36bf315e|10
   74e166a208f4|10
   eb34c2f2b627|10
```

Close to the theoretical 6 s and 2 s, and an exact 10/10/10 split. Workers scale this cleanly because
they pull work from a shared queue: whichever is free takes the next job. A **pull** model balances
itself; nothing needs to know how many workers exist. `docker compose up -d --scale worker=3` is the whole
operation.

## Task 2: scaling the API behind nginx

```
starter proxy, api=3, 30 requests:        b7d534bd06a9=30
starter proxy after restart, 30 requests: 46ea569fed2c=3 b7d534bd06a9=4 bae1780e37ae=23
```

Two separate problems:

1. **All 30 requests went to the original replica.** nginx resolves `server api:3000` **once, when it
   loads its configuration**. The two new replicas did not exist then, so nginx never learned of them. A
   proxy restart (or `nginx -s reload`) picks them up, which is why the second tally includes all three.
2. **After the restart, the split was 23/4/3, not 10/10/10.** nginx ran 20 worker processes
   (`worker_processes auto` on a 20-CPU machine), each with its own round-robin position, and each starting
   at the first server. With few requests per worker, the first server gets most of them. Under heavy load
   it evens out; in a test or at low traffic it looks broken.

## Task 3: the fix

```nginx
resolver 127.0.0.11 valid=5s ipv6=off;

upstream api {
    zone api 64k;
    server api:3000 resolve;
}
```

```
fixed proxy, api=3, all replicas in rotation after: 0 s      (1 s in a second run)
fixed proxy, api=3, 90 requests:         26398e7a89a5=30 67781deca3e1=30 c9909a7dd5e3=30
fixed proxy, back to api=1, status codes: 200 200 200 200 200 200 200 200 200 200
```

- **`resolver 127.0.0.11 valid=5s`** points nginx at Docker's embedded DNS (Week 04) and re-asks every
  5 seconds.
- **`resolve`** on the server line re-resolves `api` at run time and updates the upstream's address list.
  This has been available in open-source nginx since 1.27.3; on older versions the workaround is a
  variable in `proxy_pass`, which forces a lookup per request but loses the upstream block's features.
- **`zone api 64k`** is required by `resolve`, and it also moves the upstream's state into shared memory,
  so all worker processes share **one** round-robin rotation: an exact 30/30/30 split.
- Scaling back down produced no errors, because removed replicas left DNS and nginx stopped using them.

One run showed the limits of this fix. When the proxy was recreated **at the same moment** that replicas
were being removed, nginx's first lookup failed (`api could not be resolved (2: Server failure)` in its
log), and the new replicas only appeared in rotation 28 seconds later, much longer than `valid=5s`.
Recreated on its own and then scaled, the same configuration picked up new replicas immediately. Do not
change the proxy and the backends in the same operation, and watch the proxy's error log after deploys.

## Task 4: `--scale proxy=2`

```
Bind for 127.0.0.1:18500 failed
```

Two containers cannot both listen on the same host port. Any service with a fixed published port can
only have one replica. That is the structural reason to put exactly one thing on the host port (the
proxy) and scale what is behind it. In this stack the API publishes no port at all, which is what makes
`--scale api=3` possible.

## Tasks 5 and 6: logs, exec, one-off tasks

```
exec as uid 1000
"jobs":60,"msg":"migration complete"
one-off containers left behind: 0
```

- `docker compose logs --tail N service` and `--since 30s` are the two filters you will use daily;
  `--no-log-prefix` gives raw lines for `jq`.
- `exec` runs inside the **existing** container, as its user (UID 1000 here). `run` creates a **new**
  container from the service definition, with its networks, volumes and environment, which is what you
  want for migrations and admin tasks.
- `run --rm` removes the one-off container afterwards; without `--rm`, one-off containers accumulate.
- The migration is safe to run twice because it is written to be idempotent (`CREATE TABLE IF NOT
  EXISTS`). Any migration a deploy can trigger must be idempotent, because deploys get retried.

## Task 7: stop times

```
stop worker: 1578 ms
   /week05-ops-worker-2 exit=0 last log: worker stopped cleanly
stop api: 1150 ms
   /week05-ops-api-4 exit=0 last log: SIGTERM received, shutting down
```

Both handle `SIGTERM`: the API closes its server and pools, and the worker finishes its current job and
exits within one 2-second `BLPOP` timeout. Four further stop-and-start cycles of the worker on a settled
stack took 1.3 to 1.5 seconds each, all with exit code 0. In one of the three full script runs, the
worker had just been recreated by the failed `--scale proxy=2` step and reported 137 when stopped. The
script now prints every container's name, exit code and last log line, so a result like that is visible
instead of being hidden behind `head -1`. A process that ignored `SIGTERM` would take the full
`stop_grace_period` (10 seconds by default) and then be killed with `SIGKILL`, mid-job. Exit code 0 is the
proof of a clean stop; 137 means it was killed.

## Task 8: `down` versus `down -v`

```
after down:    week05-ops_pgdata week05-ops_redisdata
jobs still there after down + up: 60
after down -v: []
```

`down` removes containers and networks and keeps named volumes. `down -v` also deletes every named volume
the project declares, which here means the database.

**A rule worth writing down**: never put `down -v` in a script that can run against an environment whose
data matters, and never make it the documented "reset" step without the word *destroys* next to it. Use a
separate, clearly named reset target, and keep backups (Week 03) for every volume that holds real data.

## Common mistakes

| Mistake | Symptom | Fix |
| --- | --- | --- |
| Proxy upstream resolved once at startup | New replicas get no traffic | `resolve` + `zone`, or reload the proxy after scaling |
| Testing load balance with a handful of requests | Looks skewed | Use a shared zone, or enough requests |
| Publishing a port on a service you want to scale | `Bind ... failed` | Publish only on the proxy |
| `run` without `--rm` | Exited containers pile up | `run --rm` |
| Non-idempotent migrations | Second deploy fails | `IF NOT EXISTS`, a migrations table |
| `down -v` as a habit | Lost database | `down`; reset only deliberately |
