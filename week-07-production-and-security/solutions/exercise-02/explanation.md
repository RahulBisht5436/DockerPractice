# Exercise 2 - Explanation

## The full run

```
== A. measured usage, hardened stack, no limits ==
level                           api-MiB  api-CPU%   worker-MiB worker-CPU%      rps   p99-ms   errors
idle                               46.6         0         46.5        0.03
GET / c=10                         28.4     84.09         22.6        0.01  14783.2      2.7     none
GET / c=50                         30.0     60.26         22.6        0.01  14011.1     12.2     none
GET /jobs c=20                     41.4    108.07         22.7        0.04   5700.5      9.6     none
POST /jobs c=20                    55.8     44.41         24.7        2.02    879.1     31.1     none
  other services, after the load:
week07-db-1: 51.49MiB / 15.47GiB, 15 processes
week07-proxy-1: 9.812MiB / 15.47GiB, 13 processes
week07-redis-1: 5.742MiB / 15.47GiB, 6 processes

== B. four ways to run out of memory ==
== 1. Buffers (off-heap), --memory 128m
   first:     mode=buffer step=16MB v8-heap-limit=259MB
   last line: step=14 allocated~224MB rss=167MB heapUsed=4MB external=226MB
   result:    exit=137 OOMKilled=true, survived 3.8 s
== 2. Buffers (off-heap), --memory 128m --memory-swap 128m
   last line: step=7 allocated~112MB rss=163MB heapUsed=4MB external=114MB
   result:    exit=137 OOMKilled=true, survived 2.3 s
== 3. JS heap, --memory 128m --memory-swap 128m
   first:     mode=heap step=8MB v8-heap-limit=259MB
   last line: step=32 allocated~256MB rss=170MB heapUsed=110MB external=2MB
   result:    exit=137 OOMKilled=true, survived 7.3 s
== 4. JS heap, --max-old-space-size=64 under the same limit
   first:     mode=heap step=8MB v8-heap-limit=67MB
   last line: step=17 allocated~136MB rss=120MB heapUsed=62MB external=2MB
   stderr:    FATAL ERROR: Reached heap limit Allocation failed - JavaScript heap out of memory
   result:    exit=139 OOMKilled=false, survived 20.6 s

== C. Node's default heap ceiling versus the container limit ==
  limit 64m    -> V8 heap ceiling 259 MB
  limit 128m   -> V8 heap ceiling 259 MB
  limit 256m   -> V8 heap ceiling 259 MB
  limit 512m   -> V8 heap ceiling 259 MB
  limit 1g     -> V8 heap ceiling 560 MB
  limit 2g     -> V8 heap ceiling 1120 MB

== D. an OOM kill of a process that is not PID 1 ==
  memhog (inside the api container) exited with 137
  api container: status=running OOMKilled=true restarts=0
  API still serving: {"status":"ok"}
  kernel's record:   low 0 high 0 max 19 oom 1 oom_kill 1 oom_group_kill 0

== E. PID limit ==
  --pids-limit 32: node alone: 7 tasks; started 25 of 100 children; 75 failed (EAGAIN); pids.current=32 pids.max=32
  no limit:        node alone: 7 tasks; started 100 of 100 children; 0 failed (no error); pids.current=107 pids.max=max

== F. log retention ==
daemon default log driver: json-file
  json-file, no options (the default)          kept   20.0 MB, oldest line kept: 0
  json-file, max-size=1m, max-file=3           kept    1.8 MB, oldest line kept: 182495
  local, no options                            kept   20.0 MB, oldest line kept: 0
  local, max-size=1m, max-file=3               kept    1.9 MB, oldest line kept: 181125
  none                                         kept nothing readable: configured logging driver does not support reading

== G. the limits override applied ==
  proxy: memory=67108864 swap=67108864 nanocpus=500000000 pids=32 log=local map[max-file:3 max-size:10m]
  api: memory=134217728 swap=134217728 nanocpus=2000000000 pids=64 log=local map[max-file:3 max-size:10m]
  worker: memory=100663296 swap=100663296 nanocpus=500000000 pids=64 log=local map[max-file:3 max-size:10m]
  db: memory=536870912 swap=536870912 nanocpus=2000000000 pids=128 log=local map[max-file:3 max-size:10m]
  redis: memory=167772160 swap=167772160 nanocpus=500000000 pids=32 log=local map[max-file:3 max-size:10m]
  api heap ceiling: 67 MB
  redis maxmemory:  100663296 bytes, policy noeviction
  proxy processes:  3 (worker_processes pinned, not auto)
  measured again, with limits:
level                           api-MiB  api-CPU%   worker-MiB worker-CPU%      rps   p99-ms   errors
idle                               33.1      2.43         34.1        0.02
GET / c=10                         24.4     90.79         20.2        0.01  16225.2      2.3     none
GET / c=50                         25.7     64.86         20.3        0.04  13559.4     11.5     none
GET /jobs c=20                     34.8    105.66         20.3        0.06   5333.5     10.5     none
POST /jobs c=20                    33.5     43.63         22.3        1.60      844      31.9     none

== H. does a CPU limit cost throughput? ==
  as sized (api cpus=2.0, db cpus=2.0):
  load: rps=839.5 p99=39.5 ms
    api  throttled in     0 of   104 periods (  0%),    0.0 s of throttling
    db   throttled in     0 of   127 periods (  0%),    0.0 s of throttling
  both lowered to cpus=1.0 with docker update, same data:
  load: rps=569.3 p99=71.7 ms
    api  throttled in    26 of   104 periods ( 25%),    0.1 s of throttling
    db   throttled in    99 of   123 periods ( 80%),   10.0 s of throttling
  jobs in the table: 8461

== I. is the GET / drop between A and G a real cost of the limits? ==
  1. the sized quota (cpus=2.0):        rps=17250.7  api throttled 0 of 104, db 0 of 116
  2. quota removed (--cpus 0):          rps=17546.6  api throttled 0 of 104, db 0 of 113
  3. quota put back:                    rps=17352.9  api throttled 0 of 104, db 0 of 110
  4. 64 MB heap ceiling removed too:    rps=17258.5  api throttled 0 of 104, db 0 of 106
```

## Part A - what the services actually use

| Service | Peak memory under load | Peak CPU | Processes |
| --- | --- | --- | --- |
| api | 56 MiB (POST /jobs, c=20) | 108 % | 7 |
| worker | 25 MiB | 2 % | 7 |
| db | 51 MiB | - | 15 |
| redis | 6 MiB | - | 6 |
| proxy | 10 MiB | - | **13** |

Two of those need explaining before any limit is written.

**The API peaked at 108 %, not 100 %.** Node is single-threaded in the sense that your JavaScript
runs on one thread. The *process* is not: V8 runs concurrent and parallel garbage collection on its
own threads, and libuv keeps a thread pool for file and DNS work. Sizing a Node container at
`cpus: 1.0` because "Node is single-threaded" is a measurable mistake, and part H measures it.

**The proxy had 13 processes on a 12-CPU machine.** nginx's `worker_processes auto` counts the
*host's* CPUs. It cannot see the container's CPU limit, so the same image starts 65 workers on a
64-core server - all of them sharing the half CPU the limits file grants, and all of them counting
against `pids_limit`. A PID limit tuned on a laptop then refuses to start nginx in production. The
solution pins `worker_processes 2` in a mounted `nginx.conf`, which brings the container to three
processes; `nginx.conf` records why it cannot be done with `nginx -g` or the image's autotune
variable.

**Idle memory (47 MiB) was higher than loaded memory (24 MiB).** That is not a measurement error:
part A's idle sample runs immediately after startup, before V8 has collected the garbage from module
loading and the first database connection. If you size a limit from the first number you see at
startup you will over-provision; if you size it from a 10-second window you may under-provision.
Measure under the load you actually expect, for longer than one garbage collection cycle.

## Part B - four ways to run out of memory

| Case | Exit | `OOMKilled` | What killed it | Got to | Survived |
| --- | --- | --- | --- | --- | --- |
| 1. Buffers, `--memory 128m` | 137 | true | Kernel OOM killer | ~224 MB | 3.8 s |
| 2. Buffers, `--memory 128m --memory-swap 128m` | 137 | true | Kernel OOM killer | ~112 MB | 2.3 s |
| 3. JS heap, no swap | 137 | true | Kernel OOM killer | ~256 MB allocated, 110 MB live | 7.3 s |
| 4. JS heap, `--max-old-space-size=64` | **139** | **false** | **V8** | ~136 MB allocated, 62 MB live | 20.6 s |

**Why case 1 got twice as far as case 2 on the same `--memory`.** `--memory` on its own does not mean
"this much memory". `--memory-swap` defaults to **twice** `--memory`, and it is the limit on memory
*plus* swap, so `--memory 128m` alone grants 128 MB of RAM and another 128 MB of swap. Case 1 reached
224 MB because half of it was on disk. That is also why it was slower per step. Setting
`memswap_limit` equal to `mem_limit` is what makes the number in your Compose file mean what a reader
thinks it means, and it converts a container that thrashes into one that dies quickly and visibly.

**Why case 4 is the one you want.** Cases 1 to 3 were killed by the kernel: no stack trace, no log
line, no application involvement, just `exit 137` and a container that vanished. Case 4 hit V8's own
heap ceiling first, printed
`FATAL ERROR: Reached heap limit Allocation failed - JavaScript heap out of memory`, and died with
`OOMKilled=false`. The difference is not whether you ran out of memory - it is whether the failure
left evidence. It also survived five times longer, because V8 responds to approaching its ceiling
with increasingly aggressive garbage collection instead of walking into a wall.

The exit code differs too: 137 is `128 + 9` (SIGKILL, from the kernel) and 139 is `128 + 11`, from
V8's abort path. **The code to key your alerts on is not 137; it is `OOMKilled` plus the log.**

## Part C - Node ignores small container limits

```
limit 64m -> 259 MB   limit 512m -> 259 MB   limit 1g -> 560 MB   limit 2g -> 1120 MB
```

V8's default old-space ceiling is a floor of about 259 MB, and only above roughly 512 MB does it
start scaling with available memory (about 55 %). **Every container limit at or below 512 MB is
therefore smaller than the heap Node believes it may use.** A 256 MB Node container under memory
pressure does not get a JavaScript error; it gets `exit 137`, because V8 is still relaxed when the
cgroup limit is already gone.

This is why every Node service in `compose.limits.yaml` sets `--max-old-space-size` to roughly half
its `mem_limit`. Half, not all of it, because the heap is not the whole process: the RSS column in
part B shows 120 to 170 MB of resident memory for 62 to 110 MB of live heap, the rest being the
binary, native buffers, stacks and the off-heap `external` memory that `Buffer` allocations use.

## Part D - the diagnostic rule

An OOM kill of a process that was **not** PID 1 (a `memhog` started with `docker compose exec`) left:

```
api container: status=running OOMKilled=true restarts=0
API still serving: {"status":"ok"}
memory.events: ... oom 1 oom_kill 1 ...
```

So the flag was set, the container never stopped, the restart count stayed at zero, and the service
kept answering. Anyone reading `OOMKilled: true` as "the container was killed by the OOM killer" has
the wrong model. Write the rule down:

| Signal | What it actually means | What it does *not* mean |
| --- | --- | --- |
| `exit 137` | The main process was killed by SIGKILL | Not necessarily OOM - a `docker stop` whose grace period expired looks identical (exercise 3 part D produces one) |
| `OOMKilled: true` | The cgroup's OOM killer fired at least once, on *some* process in the container | Not that the container died, nor that PID 1 was the victim |
| `RestartCount: 0` | Docker never restarted it | Not that nothing went wrong inside |
| `memory.events: oom_kill N` | The kernel's own counter, per cgroup | The authoritative source; `docker inspect` only latches a boolean |

Practical consequence: a container that quietly loses a background worker to the OOM killer every few
hours will look completely healthy in `docker ps`, and the only evidence is `memory.events` and a gap
in your own logs. Alert on `oom_kill` increasing, not on container restarts.

## Part E - PIDs

With `--pids-limit 32`: Node itself used 7 tasks, 25 of 100 children started, and the remaining 75
failed with `EAGAIN`. Without a limit all 100 started and `pids.current` reached 107 against
`pids.max=max`.

A PID limit is the cheapest protection against a fork bomb, a runaway `child_process` loop, or a
thread leak, and it costs nothing when sized from a measurement. The thing to know is the symptom:
the application sees `EAGAIN` from `fork`, which libraries report as "resource temporarily
unavailable" or "cannot allocate memory" - an error that sends people looking at memory. If you set
PID limits, write the number in the runbook next to that error message.

## Part F - logs fill the disk by default

| Configuration | Kept, of a 20 MB burst |
| --- | --- |
| `json-file`, no options (**the daemon default**) | 20.0 MB - everything, forever |
| `json-file`, `max-size=1m max-file=3` | 1.8 MB |
| `local`, no options | 20.0 MB (its defaults are 20 MB x 5, so 100 MB total) |
| `local`, `max-size=1m max-file=3` | 1.9 MB |
| `none` | Nothing, and `docker logs` stops working entirely |

The daemon default on this machine is `json-file` **with no rotation at all**. A chatty container
will fill the host's disk, and because the log file is part of the container's storage, the
first symptom is usually the whole engine failing to start containers, not one application
misbehaving. `local` is the better default: it rotates out of the box, compresses, and is cheaper to
write because it does not JSON-encode every line - at the cost of not being readable by log shippers
that tail the raw file. Set rotation explicitly anyway, as `compose.limits.yaml` does, so the policy
is in the repository rather than in a daemon configuration nobody has read.

`none` deserves one warning: it does not just hide the logs, it makes `docker logs` return
`configured logging driver does not support reading`. Use it only when something else is already
collecting the output.

## Parts G to I - did the limits cost anything?

This is the part most people get wrong, so the exercise does it in three steps.

**Step 1: compare the before and after table.** `GET /` went from 14,783 to 16,225 rps and
`GET /jobs` from 5,700 to 5,333. One went up, one went down, both by about 10 %. On an earlier run of
exactly the same script the same comparison showed `GET /` dropping 25 %. **Request rates measured on
a developer laptop have a spread of that size between identical runs**, so neither number is evidence
of anything yet.

**Step 2: ask the kernel instead.** `cpu.stat` counts scheduling periods in which the cgroup was
throttled, and it is not noisy. At the sized quotas, both the API and the database were throttled in
**0 of about 104 periods**. There is no CPU cost to find, whatever the rps column says.

**Step 3: change one variable on a running container.** `docker update` changes a limit without
recreating anything, so the data in the table and the state of the cache stay identical and the quota
is the only difference:

- Lowering both to `cpus: 1.0` (part H): 840 -> 569 rps, p99 39.5 -> 71.7 ms, with the database
  throttled in **80 %** of periods and the API in 25 %. That is a real, reproducible 32 % cost.
- Removing the API's quota entirely (part I): 17,251 -> 17,547 rps, and back to 17,353 when it was
  restored. A 1.7 % spread across three runs, which is the measurement's own noise floor.
- Removing the 64 MB heap ceiling as well: 17,259 rps. No effect either.

**Conclusion: the limits as sized cost nothing measurable, and `cpus: 1.0` would have cost a third of
the throughput.** The exercise's real lesson is the method - a throughput number alone cannot tell
you whether a limit is binding, and `nr_throttled` can.

One caveat visible in the numbers: part H reports `GET /jobs` at 840 rps where part G reports 5,333
for the same URL. Nothing regressed between them. Part G runs on a table that was just emptied by
`down -v`; by part H it holds 8,461 rows, and the endpoint runs `count(*) ... GROUP BY status` on
every request. **The limit did not make that query slow; it made an existing inefficiency visible.**
That is the usual experience of adding limits to an application for the first time, and the right
response is to fix the query, not to raise the quota until the symptom goes away.

## Common mistakes

| Mistake | Symptom | Fix |
| --- | --- | --- |
| `mem_limit` without `memswap_limit` | The container uses twice the limit you wrote, slowly | Set both to the same value |
| Node container under 512 MB with no `--max-old-space-size` | `exit 137`, no log line, no stack trace | Heap ceiling at about half the container limit |
| Reading `exit 137` as "out of memory" | Hours lost to a memory leak that was a slow shutdown | Check `OOMKilled` and `memory.events`; see exercise 3 part D |
| Reading `OOMKilled: true` as "the container died" | Looking for a crash that never happened | Check `State.Status` and `RestartCount` too |
| Sizing a Node container at `cpus: 1.0` | Throttled in a quarter of all periods under load | Measure; GC and libuv need CPU beside the event loop |
| Tuning a limit by watching rps | Chasing 25 % swings that are measurement noise | `cpu.stat` `nr_throttled`, and `docker update` to change one variable |
| `worker_processes auto` behind a CPU limit | Works on a laptop, exceeds `pids_limit` on a big host | Pin the worker count; never let it read host CPUs |
| Redis with an eviction policy on a job queue | Queued jobs silently disappear under memory pressure | `maxmemory-policy noeviction`: writes fail loudly instead |
| Leaving the default log driver | The host's disk fills; the engine, not the app, is what breaks | `local` with `max-size` and `max-file`, in the Compose file |
