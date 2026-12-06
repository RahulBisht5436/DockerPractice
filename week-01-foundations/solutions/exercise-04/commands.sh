#!/usr/bin/env bash
# Exercise 4 - Container lifecycle and signals
set -euo pipefail

# 1. create then start, as two separate steps
docker create --name staged alpine sleep 60
docker ps -a --filter name=staged --format '{{.Names}}\t{{.Status}}'   # Created
docker start staged
docker ps -a --filter name=staged --format '{{.Names}}\t{{.Status}}'   # Up
docker rm -f staged

# 2. stop vs kill, and how long each takes
docker run -d --name sleeper alpine sleep 300
time docker stop sleeper          # ~10s: `sleep` ignores SIGTERM, so the grace period elapses
docker rm sleeper

docker run -d --name sleeper alpine sleep 300
time docker kill sleeper          # immediate: SIGKILL cannot be ignored
docker rm sleeper

# Compare with an app that HANDLES SIGTERM (the Week 01 starter app)
docker run -d --name graceful week01-app:1.0
time docker stop graceful         # fast: the handler closes the server and exits
docker logs graceful | tail -3    # "SIGTERM received, closing server"
docker rm graceful

# 3. custom exit code
docker run --name exiter alpine sh -c 'exit 42'
docker inspect -f '{{.State.ExitCode}}' exiter    # 42
docker rm exiter

# 4. OOM kill
docker run --name hog -m 32m alpine sh -c 'tail /dev/zero'
docker inspect -f 'exit={{.State.ExitCode}} oom={{.State.OOMKilled}}' hog   # exit=137 oom=true
docker rm hog

# 5. restart policy
docker run -d --name resilient --restart unless-stopped -p 3000:3000 week01-app:1.0
docker exec resilient kill 1
sleep 3
docker ps --filter name=resilient --format '{{.Names}}\t{{.Status}}'   # "Up X seconds" again
docker inspect -f '{{.RestartCount}}' resilient                        # 1
docker rm -f resilient

# 6. list and remove all stopped containers
docker ps -a --filter "status=exited" --format '{{.Names}}'
docker container prune -f
