# Week 04 Solutions

Each folder holds a `commands.sh` that reproduces the exercise end to end, plus an `explanation.md` with
the reasoning, the real output, and the mistakes people usually make.

**All output in these solutions is real**, captured on Docker Desktop with the WSL 2 backend
(Docker Engine 29.4.3, Windows 11) using the `week04-relay` image in this repository. IP addresses,
latencies and some error codes are platform-dependent: on Linux Docker Engine, a lookup of an unknown
name often fails faster and as `ENOTFOUND`, and published-port traffic can keep the client's IP. The
*phases* and *reasons* are the result, not the exact numbers.

## Contents

| Folder | Exercise |
| --- | --- |
| [exercise-01/](exercise-01/) | Default bridge versus user-defined networks, aliases, round-robin, keep-alive |
| [exercise-02/](exercise-02/) | Container port, published port, bind address, `EXPOSE`, the `localhost` trap |
| [exercise-03/](exercise-03/) | `localhost` in a container, `host.docker.internal`, `host-gateway`, caller IPs |
| [exercise-04/](exercise-04/) | Segmentation with front, back and `--internal` networks |
| [exercise-05/](exercise-05/) | The five-lab troubleshooting exercise |

## Headline results, if you only read one thing

| Measurement | Result |
| --- | --- |
| Call by name on the default bridge (ex. 1) | `dns` `EAI_AGAIN` after 5,005 ms; by IP: OK in 13 ms |
| Call by name on a user-defined network (ex. 1) | OK in 15 ms via `127.0.0.11` |
| Two backends behind one alias, keep-alive on, 20 calls (ex. 1) | 20 to one backend, every run |
| Same, keep-alive off (ex. 1) | 9 / 11 |
| Calling another container on its **published** port (ex. 2) | `connect` `ECONNREFUSED` in 6 ms |
| Calling a container bound to `127.0.0.1` (ex. 2) | `connect` `ECONNREFUSED` in 6 ms: the same error, a different cause |
| `localhost:3000` with a container on `127.0.0.1:3000` and another app on `[::1]:3000` (ex. 2) | HTTP 200 from the **other app** |
| `localhost` from inside a container (ex. 3) | `ECONNREFUSED`: it is the container's own loopback |
| Caller IP seen through a published port (ex. 3) | The network gateway, for every caller |
| Calling a container's IP on a network you are not on (ex. 4) | `connect` `ETIMEDOUT` at the 3 s app timeout; 134 s with no timeout |
| Internet from an `--internal` network (ex. 4) | `dns` `EAI_AGAIN`; by IP, `ENETUNREACH` in 4 ms |

## Running the scripts

The scripts are bash. On Windows, run them from Git Bash or a WSL shell, from the folder that contains
them. Each script creates only labelled or explicitly named resources and removes them at the end
(exercises 1 to 3 keep `w4net` and `be` for the next exercise), so it is safe to run on a machine with
other Docker projects.

Exercise 2 only demonstrates the `localhost` trap if you pass a port where something on your host
listens on `::1`, for example `LP=3000 ./commands.sh`. Exercise 4 takes about three minutes, because
task 5 deliberately waits for a connection attempt with no timeout.
