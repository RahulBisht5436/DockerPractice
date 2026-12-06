# Exercise 4 solution: ARG, ENV, labels and tags done correctly.

# ARG before FROM: usable in FROM, but NOT inside the build stage
# unless re-declared after it. This is the scope rule people trip on.
ARG NODE_VERSION=20

FROM node:${NODE_VERSION}-alpine

# Re-declared so it is visible inside this stage. Without this line,
# ${NODE_VERSION} below would expand to an empty string.
ARG NODE_VERSION

# Build-time inputs supplied by CI. No defaults for GIT_SHA on purpose:
# an empty value in /info is a visible signal that CI did not pass it.
ARG APP_VERSION=0.0.0-dev
ARG GIT_SHA=unknown

WORKDIR /app

COPY package.json package-lock.json ./
RUN npm ci --omit=dev

COPY server.js ./

# Promote build-time values into the RUNTIME environment so the application
# can report its own version. ARG alone would not survive into the container.
ENV APP_VERSION=${APP_VERSION} \
    GIT_SHA=${GIT_SHA} \
    NODE_ENV=production

EXPOSE 3000

# Labels go LAST. They are cheap, but they are still instructions: a label
# containing a git SHA placed near the top invalidates every layer below it
# on every single commit.
LABEL org.opencontainers.image.title="week02-app" \
      org.opencontainers.image.description="Express API used in the Week 02 exercises" \
      org.opencontainers.image.source="https://github.com/RahulBisht5436/DockerPractice" \
      org.opencontainers.image.version="${APP_VERSION}" \
      org.opencontainers.image.revision="${GIT_SHA}" \
      org.opencontainers.image.base.name="docker.io/library/node:${NODE_VERSION}-alpine" \
      org.opencontainers.image.licenses="MIT"

CMD ["node", "server.js"]
