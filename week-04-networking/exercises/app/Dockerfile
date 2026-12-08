FROM node:24-alpine

WORKDIR /app

ENV NODE_ENV=production

COPY server.js ./

USER node

# Deliberately not 3000: a container port that differs from the host ports used in the
# exercises makes "which port did you mean?" visible instead of accidental.
EXPOSE 8080

CMD ["node", "server.js"]
