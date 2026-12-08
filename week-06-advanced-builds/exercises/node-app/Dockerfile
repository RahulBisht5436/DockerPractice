# Week 02's final Dockerfile (solutions/exercise-05/Dockerfile.fixed), with its comments trimmed.
# This is the "before" for exercise 1. Do not edit it; write your versions alongside it.
FROM node:20.18-alpine

ARG APP_VERSION=0.0.0-dev
ARG GIT_SHA=unknown

WORKDIR /app

COPY package.json package-lock.json ./
RUN npm ci --omit=dev && npm cache clean --force

COPY server.js ./

ENV APP_VERSION=${APP_VERSION} \
    GIT_SHA=${GIT_SHA} \
    NODE_ENV=production

EXPOSE 3000

LABEL org.opencontainers.image.title="week02-app" \
      org.opencontainers.image.source="https://github.com/RahulBisht5436/DockerPractice" \
      org.opencontainers.image.version="${APP_VERSION}" \
      org.opencontainers.image.revision="${GIT_SHA}"

CMD ["node", "server.js"]

# TODO Week 06: multi-stage build, so build tooling never reaches the runtime stage.
# TODO Week 07: USER node (non-root), HEALTHCHECK, read-only root filesystem,
#               dropped capabilities, and image scanning in CI.
