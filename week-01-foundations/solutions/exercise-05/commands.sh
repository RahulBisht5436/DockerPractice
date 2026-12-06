#!/usr/bin/env bash
# Exercise 5 - Debug three broken containers
set -uo pipefail   # not -e: several commands here fail on purpose

echo "=== Scenario A: container exits immediately ==="
docker run --name broken-a -d node:20-alpine
docker ps -a --filter name=broken-a --format '{{.Names}}\t{{.Status}}'
docker logs broken-a                                   # empty
docker inspect -f 'exit={{.State.ExitCode}}' broken-a   # 0
docker inspect -f 'entrypoint={{.Config.Entrypoint}} cmd={{.Config.Cmd}}' node:20-alpine
# Root cause: the image's default CMD is `node`, the REPL. With no TTY it reads EOF and exits 0.
# Fix 1, keep it interactive:
docker run --rm -it node:20-alpine            # a working REPL
# Fix 2, give it an actual long-running program (what you really want):
docker run --rm -d --name fixed-a week01-app:1.0
docker ps --filter name=fixed-a --format '{{.Names}}\t{{.Status}}'
docker rm -f broken-a fixed-a

echo "=== Scenario B: port not reachable ==="
# B1 - works, as a control
docker run -d --name ok-b -p 3002:3000 week01-app:1.0
curl -s -o /dev/null -w "control: HTTP %{http_code}\n" http://localhost:3002
docker rm -f ok-b

# B2 - no -p at all: the app runs, but nothing is published
docker run -d --name broken-b1 week01-app:1.0
docker port broken-b1                                   # prints nothing
curl -s -m 3 -o /dev/null -w "no -p: %{http_code}\n" http://localhost:3000 || echo "no -p: refused"
docker rm -f broken-b1

# B3 - reversed mapping
docker run -d --name broken-b2 -p 3000:3003 week01-app:1.0
docker port broken-b2                                   # 3003/tcp -> 0.0.0.0:3000 : nothing listens on 3003
curl -s -m 3 -o /dev/null -w "reversed: %{http_code}\n" http://localhost:3000 || echo "reversed: no response"
docker rm -f broken-b2

# B4 - app binds to 127.0.0.1 inside the container
docker run -d --name broken-b3 -p 3004:3000 -e BIND_HOST=127.0.0.1 week01-app:1.0
docker logs broken-b3                                   # "listening on http://127.0.0.1:3000" - the app IS up
docker exec broken-b3 wget -qO- http://127.0.0.1:3000/health   # works FROM INSIDE
curl -s -m 3 -o /dev/null -w "bind-localhost: %{http_code}\n" http://localhost:3004 || echo "bind-localhost: no response"
docker rm -f broken-b3

echo "=== Scenario C: command not found ==="
docker run --name broken-c alpine bash
docker inspect -f 'exit={{.State.ExitCode}}' broken-c    # 127
docker rm -f broken-c
# Fix 1: use the shell that exists in Alpine
docker run --rm alpine sh -c 'echo "sh works"'
# Fix 2: use an image that ships bash
docker run --rm debian:12-slim bash -c 'echo "bash works"'
# Fix 3 (not recommended for a one-off): install it
docker run --rm alpine sh -c 'apk add --no-cache bash >/dev/null && bash -c "echo installed bash"'
