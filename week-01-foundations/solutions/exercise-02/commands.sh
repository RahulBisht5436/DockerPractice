#!/usr/bin/env bash
# Exercise 2 - Inspect and debug a running container
set -euo pipefail

docker run -d --name web -p 8080:80 nginx:1.27-alpine

# 1. Logs
curl -s -o /dev/null http://localhost:8080
curl -s -o /dev/null http://localhost:8080
docker logs web
docker logs -f --tail 20 web &   # follow in the background; Ctrl-C when run interactively
sleep 1; kill %1 2>/dev/null || true

# 2. Shell inside, find the config and the document root, then change the page.
docker exec -it web sh -c 'ls /etc/nginx/conf.d/ && cat /etc/nginx/conf.d/default.conf | head -20'
docker exec web sh -c 'echo "<h1>Edited from inside the container</h1>" > /usr/share/nginx/html/index.html'
curl -s http://localhost:8080

# 3. Internal IP via a Go template, not the full JSON blob.
docker inspect -f '{{.NetworkSettings.IPAddress}}' web
# On a user-defined network the IP lives elsewhere:
docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}} {{end}}' web

# 4. Processes inside the container
docker top web
docker exec web ps aux

# 5. Live resource usage
docker stats --no-stream web

# 6. What changed in the writable layer
docker diff web
# C = Changed, A = Added, D = Deleted (relative to the image's layers)

# 7. Recreate and observe that the edit is gone
docker rm -f web
docker run -d --name web -p 8080:80 nginx:1.27-alpine
curl -s http://localhost:8080 | head -5    # back to the stock welcome page

docker rm -f web
