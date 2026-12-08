FROM node:24-alpine

WORKDIR /app
ENV NODE_ENV=production

COPY package.json package-lock.json ./
RUN npm ci --omit=dev && npm cache clean --force

COPY src ./src

USER node
EXPOSE 3000

# One image, three roles: the API by default; Compose overrides `command` for the worker and migrate.
CMD ["node", "src/api.js"]
