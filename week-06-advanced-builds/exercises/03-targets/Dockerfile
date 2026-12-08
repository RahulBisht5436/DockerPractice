# syntax=docker/dockerfile:1
# Exercise 3 starter: one Dockerfile, three targets. Fill in each stage.
# Build from the exercises folder:
#   docker build --target dev  -t week06-node:dev  -f 03-targets/Dockerfile node-app
#   docker build --target test -t week06-node:test -f 03-targets/Dockerfile node-app
#   docker build               -t week06-node:prod -f 03-targets/Dockerfile node-app
ARG NODE_IMAGE=node:24-alpine

FROM ${NODE_IMAGE} AS base
WORKDIR /app
COPY package.json package-lock.json ./

# TODO: a stage with ALL dependencies installed (devDependencies included).
FROM base AS deps-dev

# TODO: a stage with ONLY production dependencies installed.
FROM base AS deps-prod

# TODO: dev - all dependencies, the source, and `node --watch` as the command.
FROM deps-dev AS dev

# TODO: test - all dependencies, the source and tests; the BUILD must fail if a test fails.
FROM deps-dev AS test

# TODO: prod - production dependencies and server.js only, non-root. Keep it the LAST stage,
#       so a plain `docker build` with no --target produces it.
FROM ${NODE_IMAGE} AS prod
