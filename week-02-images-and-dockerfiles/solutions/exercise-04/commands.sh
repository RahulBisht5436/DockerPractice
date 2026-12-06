#!/usr/bin/env bash
# Exercise 4 - ARG, ENV, labels and tags
set -euo pipefail
cd ../../exercises/app

# 1. Parameterised base image version
docker build -t week02-app:node20 .
docker build --build-arg NODE_VERSION=22 -t week02-app:node22 .
docker run --rm week02-app:node20 node --version     # v20.x
docker run --rm week02-app:node22 node --version     # v22.x

# 2 + 3. Build metadata promoted to ENV, and OCI labels
GIT_SHA=$(git rev-parse --short HEAD)
docker build \
  --build-arg APP_VERSION=1.2.0 \
  --build-arg GIT_SHA="${GIT_SHA}" \
  -t week02-app:1.2.0 .

docker run --rm -d --name w2 -p 3000:3000 week02-app:1.2.0
curl -s http://localhost:3000/info          # appVersion 1.2.0, gitSha <sha>
docker rm -f w2

docker inspect -f '{{json .Config.Labels}}' week02-app:1.2.0
docker inspect -f '{{index .Config.Labels "org.opencontainers.image.revision"}}' week02-app:1.2.0

# 4. The ARG scope rule. Build this to see NODE_VERSION empty after FROM
#    when it is not re-declared:
#      ARG NODE_VERSION=20
#      FROM node:${NODE_VERSION}-alpine
#      RUN echo "version is [${NODE_VERSION}]"     # prints: version is []
#    Adding `ARG NODE_VERSION` after FROM fixes it.

# 5. THE LEAK DEMONSTRATION - this is the important part of the exercise
docker build --build-arg FAKE_TOKEN=sk-test-leak-me -t week02-app:leaky .
docker history --no-trunc week02-app:leaky | grep -o 'sk-test-leak-me' | head -1
#   -> the build argument is recoverable from the published image, forever.
#   The correct mechanism is a BuildKit secret mount:
#      RUN --mount=type=secret,id=npmrc,target=/root/.npmrc npm ci
#      docker build --secret id=npmrc,src=$HOME/.npmrc .

# 6. Four tags, one image
docker tag week02-app:1.2.0 week02-app:1.2
docker tag week02-app:1.2.0 "week02-app:sha-${GIT_SHA}"
docker tag week02-app:1.2.0 week02-app:latest
docker images week02-app --format '{{.Tag}}\t{{.ID}}\t{{.Size}}'
#   -> identical IDs: a tag is a mutable pointer, not a copy.
