#!/usr/bin/env bash
# Exercise 1 - Run your first containers
set -euo pipefail

# 1. hello-world: pulls a tiny image, runs it, it prints and exits.
docker run --rm hello-world

# 2. Nginx in the background, named, with a published port.
docker run -d --name web -p 8080:80 nginx:1.27-alpine
docker ps --format '{{.Names}}\t{{.Image}}\t{{.Status}}\t{{.Ports}}'
curl -s -o /dev/null -w "HTTP %{http_code}\n" http://localhost:8080

# 3. Interactive shell in Alpine. Typing `exit` ends PID 1, so the container stops.
docker run --rm -it alpine sh -c 'ls / && echo "---" && ps aux && echo "---" && hostname'
# Interactively, this is: docker run --rm -it alpine sh

# 4. One-shot container that cleans itself up.
docker run --rm alpine date

# 5. Port conflict. This FAILS on purpose.
docker run -d --name web2 -p 8080:80 nginx:1.27-alpine || true
# Error: "Bind for 0.0.0.0:8080 failed: port is already allocated"
docker rm -f web2 2>/dev/null || true

# Stretch: bind to the loopback interface only.
docker run -d --name web-local -p 127.0.0.1:8081:80 nginx:1.27-alpine
curl -s -o /dev/null -w "HTTP %{http_code}\n" http://127.0.0.1:8081

# Cleanup
docker rm -f web web-local
