#!/usr/bin/env bash
# Exercise 3 - Containerize the starter application
set -euo pipefail

# Copy this solution's Dockerfile next to the app, or write your own there.
#   cp solutions/exercise-03/Dockerfile exercises/app/Dockerfile
cd ../../exercises/app

# 2. Build. The trailing "." is the build context, not an option.
docker build -t week01-app:1.0 .
docker images week01-app

# 3. Run it
docker run -d --name app1 -p 3000:3000 week01-app:1.0

# 4. Verify every endpoint
curl -s http://localhost:3000/
curl -s http://localhost:3000/health
curl -s http://localhost:3000/info
curl -s -o /dev/null -w "%{http_code}\n" http://localhost:3000/nope   # expect 404

# 5. A second container from the SAME image, different host port
docker run -d --name app2 -p 3001:3000 week01-app:1.0
curl -s http://localhost:3000/info    # hostname = container id of app1
curl -s http://localhost:3001/info    # hostname = container id of app2  (different!)

# 6. Configuration through the environment
docker run -d --name app3 -p 3002:3000 \
  -e APP_GREETING="Configured without rebuilding the image" \
  -e NODE_ENV=production \
  week01-app:1.0
curl -s http://localhost:3002/
curl -s http://localhost:3002/info

# Cleanup (keep the image, Week 02 builds on it)
docker rm -f app1 app2 app3
