# Week 01 solution: the simplest Dockerfile that correctly runs the starter app.
# This is intentionally NOT production-grade. Weeks 02, 06 and 07 fix that step by step.

FROM node:20-alpine

WORKDIR /app

COPY package.json ./
COPY server.js ./

# Documentation only. It does not publish the port; `docker run -p` does that.
EXPOSE 3000

# Exec form, not shell form. The process becomes PID 1 directly and therefore
# receives SIGTERM from `docker stop`. Shell form would make /bin/sh PID 1.
CMD ["node", "server.js"]
