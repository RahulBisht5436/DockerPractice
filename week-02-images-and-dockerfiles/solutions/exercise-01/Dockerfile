# Exercise 1 solution: correctly ordered Dockerfile.
# Copy this to exercises/app/Dockerfile to compare against Dockerfile.naive.

FROM node:20-alpine

WORKDIR /app

# Step 1: copy ONLY the dependency manifests.
# This layer's cache key depends on these two files and nothing else,
# so editing server.js does not invalidate it.
COPY package.json package-lock.json ./

# Step 2: the expensive step, now cached independently of application source.
# `ci` (not `install`) installs exactly the lockfile, deterministically.
# `--omit=dev` leaves out supertest, which the runtime does not need.
RUN npm ci --omit=dev

# Step 3: the source, which changes constantly but is cheap to copy.
COPY server.js ./

EXPOSE 3000

CMD ["node", "server.js"]
