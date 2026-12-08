# Week 04 - Networking

> "It works from inside the container, so why can't the other container reach it?" From guessing at
> ports to diagnosing any connectivity failure from its phase, error code and latency.

## Who this week is for

Anyone who can build and run images (Weeks 01 and 02) and has persisted data (Week 03), and whose
mental model of Docker networking is "add `-p` until it works". This week replaces that with a precise
model of names, routes, ports and bind addresses, which is the foundation Compose (Week 05) builds on
and hides.

## Learning outcomes

By the end of this week you should be able to:

1. Explain network namespaces, the bridge and veth pairs, and trace a packet from the host into a
   container.
2. Explain why containers resolve each other by name on a user-defined network but not on the default
   bridge, and what the embedded DNS server at `127.0.0.11` does.
3. Explain why DNS round-robin does not balance requests for clients with persistent connections.
4. Distinguish the container port, the bind address and the published port, and reproduce the failure
   each one causes.
5. Publish ports with least exposure, and explain the `localhost`-to-`::1` trap.
6. Reach a service on the host from a container on Docker Desktop and on Linux.
7. Segment an application into network tiers, including an `--internal` network, and verify the
   isolation with tests that must fail.
8. Diagnose a connectivity failure from its phase, error code and latency, then prove the cause from
   inside the target's network namespace.

## Time budget

Roughly 7 to 9 hours.

- Reading `01-concepts.md`: 2 hours
- Videos from `02-resources.md`: 1 hour
- Exercises 1 to 5: 4 to 5 hours
- Solutions and interview questions: 1.5 hours

## Prerequisites

- Weeks 01 to 03 completed.
- About 400 MB of free disk: `node:24-alpine` for the starter and `nicolaka/netshoot:v0.14` for
  debugging.
- Internet access for parts of exercises 4 and 5, which test egress.
- **Windows users**: the solution scripts are bash; run them from Git Bash or WSL. Interactive commands
  work from PowerShell; use `curl.exe` (not the `curl` alias) and `ConvertFrom-Json` to read responses.
  Exercise 5's lab has both `setup.sh` and `setup.ps1`.

## Files in this folder

| File | What it is for |
| --- | --- |
| [01-concepts.md](01-concepts.md) | Namespaces, bridges, DNS, ports, the host, segmentation, failure taxonomy |
| [02-resources.md](02-resources.md) | Videos and the official networking documentation |
| [03-cheatsheet.md](03-cheatsheet.md) | Every networking command and flag, with the gotchas |
| [interview-questions.md](interview-questions.md) | Level 1, 2 and 3 questions on container networking |
| [exercises/](exercises/) | Five exercises, ending with a five-scenario troubleshooting lab |
| [solutions/](solutions/) | Worked solutions with real measured output |

## Suggested order

1. Read `01-concepts.md` sections 1 to 7 (namespaces, bridges, DNS, round-robin).
2. Do exercise 1.
3. Read sections 8 to 10 (ports, publishing, the host), then do exercises 2 and 3.
4. Read sections 11 to 14 (segmentation, special modes, failure taxonomy, timeouts), then do exercise 4.
5. Do exercise 5 **without** reading its solution, then compare.
6. Read sections 15 and 16, then work through the interview questions.

## Completion checklist

- [ ] I reproduced the default-bridge name failure and can say which resolver the container was using.
- [ ] I can explain what `127.0.0.11` is and which names it answers for.
- [ ] I saw keep-alive pin a client to one replica, and I can explain why DNS round-robin caused it.
- [ ] I produced `ECONNREFUSED` two different ways and told them apart with `ss -lnt`.
- [ ] I can explain the difference between `-p 8080:8080` and `-p 127.0.0.1:8080:8080` and who can reach each.
- [ ] I reached a host service from a container, and I know which flag Linux needs.
- [ ] I built a front, back and internal topology and proved every isolation rule with output.
- [ ] I diagnosed all five lab scenarios with evidence before fixing them.

## Common traps this week

- Running multi-container apps on the default bridge, then hardcoding IPs to make it work.
- Calling another container on its published port.
- An app inside a container binding `127.0.0.1` or `localhost`.
- `localhost` from inside a container to reach the host or another container.
- `-p 5432:5432` for a database, which publishes it on every interface.
- Testing with `localhost` on the host and reaching a different process on `::1`.
- Expecting DNS round-robin to spread requests across replicas.
- No client timeouts, so one unreachable dependency hangs every request for minutes.
- "Fixing" networking with `--network host`.

---

Previous: [Week 03 - Data and Storage](../week-03-data-and-storage/README.md) |
Next: Week 05 - Docker Compose (planned, see [COURSE-PLAN.md](../COURSE-PLAN.md#week-05---docker-compose))
