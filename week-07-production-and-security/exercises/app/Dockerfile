# syntax=docker/dockerfile:1
# Week 06 standard: multi-stage, base pinned by digest, no package manager at runtime, non-root.
# Week 07 does not change how the image is built; it changes how the container is run.
ARG NODE_IMAGE=node:24-alpine@sha256:deb5d6677935319519001805859a80efb24b45a7e9e291f574809f3b938eba6f

FROM ${NODE_IMAGE} AS deps
WORKDIR /app
COPY package.json package-lock.json ./
RUN --mount=type=cache,target=/root/.npm,sharing=locked npm ci --omit=dev

FROM ${NODE_IMAGE} AS runtime
RUN rm -rf /usr/local/lib/node_modules /usr/local/bin/npm /usr/local/bin/npx \
           /usr/local/bin/corepack /usr/local/bin/yarn /usr/local/bin/yarnpkg /opt/yarn-*
ENV NODE_ENV=production
WORKDIR /app
COPY --from=deps /app/node_modules ./node_modules
# Explicit modes, because COPY otherwise preserves the build context's permission bits, and a context
# on a Windows drive reports every file as 0777. Read-only, root-owned application code is the result
# we want on every host: the process that runs it cannot rewrite it.
COPY --chmod=0444 package.json ./
COPY --chmod=0555 src ./src
USER node
EXPOSE 3000

# One image, several roles: the API by default; Compose overrides `command` for the worker and migrate.
CMD ["node", "src/api.js"]
