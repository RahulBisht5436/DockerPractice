'use strict';

const express = require('express');
const pino = require('pino');
const pinoHttp = require('pino-http');
const os = require('node:os');

const logger = pino({ level: process.env.LOG_LEVEL || 'info' });

const PORT = Number(process.env.PORT || 3000);
const BIND_HOST = process.env.BIND_HOST || '0.0.0.0';

// Populated from build arguments via ENV in the Dockerfile (exercise 4).
const APP_VERSION = process.env.APP_VERSION || 'unset';
const GIT_SHA = process.env.GIT_SHA || 'unset';

const app = express();
app.use(pinoHttp({ logger }));
app.use(express.json());

app.get('/', (req, res) => {
  res.json({ message: 'week02 api', version: APP_VERSION });
});

app.get('/health', (req, res) => {
  res.json({ status: 'ok' });
});

app.get('/info', (req, res) => {
  res.json({
    hostname: os.hostname(),
    nodeVersion: process.version,
    arch: process.arch,
    appVersion: APP_VERSION,
    gitSha: GIT_SHA,
    environment: process.env.NODE_ENV || 'development',
    uptimeSeconds: Math.round(process.uptime())
  });
});

app.post('/echo', (req, res) => {
  res.status(201).json({ received: req.body ?? null });
});

app.use((req, res) => {
  res.status(404).json({ error: 'not found', path: req.originalUrl });
});

function start() {
  const server = app.listen(PORT, BIND_HOST, () => {
    logger.info({ port: PORT, host: BIND_HOST, appVersion: APP_VERSION }, 'listening');
  });

  for (const signal of ['SIGTERM', 'SIGINT']) {
    process.on(signal, () => {
      logger.info(`${signal} received, closing server`);
      server.close(() => {
        logger.info('server closed, exiting');
        process.exit(0);
      });
      // Safety net: do not hang forever if connections refuse to close.
      setTimeout(() => process.exit(1), 8000).unref();
    });
  }
}

// Tests import the app without opening a port.
if (require.main === module) {
  start();
}

module.exports = { app };
