FROM node:24-alpine

WORKDIR /app

ENV NODE_ENV=production \
    DATA_DIR=/data

COPY package.json package-lock.json ./
RUN npm ci --omit=dev && npm cache clean --force

COPY server.js ./

# The data directory is created in the image, owned by the runtime user, and seeded with a file.
# Exercise 1 shows what happens to that file when an empty named volume is mounted here,
# and exercise 4 shows what happens when the directory is NOT prepared like this.
RUN mkdir -p /data \
 && echo "This file was baked into the image at build time." > /data/IMAGE_SEED.txt \
 && chown -R node:node /data

# Non-root is properly a Week 07 topic. It is here now because it is what makes
# this week's permission errors realistic.
USER node

EXPOSE 3000

CMD ["node", "server.js"]
