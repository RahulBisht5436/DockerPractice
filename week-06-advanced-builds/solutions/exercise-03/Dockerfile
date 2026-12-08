# syntax=docker/dockerfile:1
# Exercise 3 solution: one Dockerfile, three targets.
# Build from week-06-advanced-builds/exercises:
#   docker build --target dev  -t week06-node:dev  -f ../solutions/exercise-03/Dockerfile node-app
#   docker build --target test -t week06-node:test -f ../solutions/exercise-03/Dockerfile node-app
#   docker build               -t week06-node:prod -f ../solutions/exercise-03/Dockerfile node-app
ARG NODE_IMAGE=node:24-alpine@sha256:c20202e30389495313c0525dea9595a486ff2b09dda6bdf40bf95706e2498a54

FROM ${NODE_IMAGE} AS base
WORKDIR /app
COPY package.json package-lock.json ./

FROM base AS deps-dev
RUN --mount=type=cache,target=/root/.npm,sharing=locked \
    npm ci --no-audit --no-fund --prefer-offline

FROM base AS deps-prod
RUN --mount=type=cache,target=/root/.npm,sharing=locked \
    npm ci --omit=dev --no-audit --no-fund --prefer-offline

# Development: everything installed, source baked in as a starting point; Compose's develop.watch
# (Week 05) syncs edits over it and node --watch reloads.
FROM deps-dev AS dev
ENV NODE_ENV=development
COPY --chown=node:node . .
USER node
EXPOSE 3000
CMD ["node", "--watch", "server.js"]

# Test: RUN, not CMD, so a failing test fails the build and nothing downstream is produced.
FROM deps-dev AS test
ENV NODE_ENV=test
COPY . .
RUN npm test

# Production: last stage, so it is the default target. Built from deps-prod, never from deps-dev,
# so test tooling cannot leak in.
FROM ${NODE_IMAGE} AS prod
ARG APP_VERSION=0.0.0-dev
ARG GIT_SHA=unknown
ENV NODE_ENV=production \
    APP_VERSION=${APP_VERSION} \
    GIT_SHA=${GIT_SHA}
WORKDIR /app
COPY --from=deps-prod /app/node_modules ./node_modules
COPY package.json server.js ./
USER node
EXPOSE 3000
CMD ["node", "server.js"]
