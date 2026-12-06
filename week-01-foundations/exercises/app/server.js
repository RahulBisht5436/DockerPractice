'use strict';

const http = require('node:http');
const os = require('node:os');

const PORT = Number(process.env.PORT || 3000);
// Deliberately configurable so exercise 5 can reproduce the "binds to localhost" failure.
const BIND_HOST = process.env.BIND_HOST || '0.0.0.0';
const GREETING = process.env.APP_GREETING || 'Hello from inside a container';

const server = http.createServer((req, res) => {
  const routes = {
    '/': () => ({ message: GREETING }),
    '/health': () => ({ status: 'ok' }),
    '/info': () => ({
      hostname: os.hostname(),
      platform: process.platform,
      arch: process.arch,
      nodeVersion: process.version,
      pid: process.pid,
      uptimeSeconds: Math.round(process.uptime()),
      environment: process.env.NODE_ENV || 'development'
    })
  };

  const handler = routes[req.url];
  const status = handler ? 200 : 404;
  const body = handler ? handler() : { error: 'not found', path: req.url };

  res.writeHead(status, { 'content-type': 'application/json' });
  res.end(JSON.stringify(body));

  console.log(`${req.method} ${req.url} -> ${status}`);
});

server.listen(PORT, BIND_HOST, () => {
  console.log(`listening on http://${BIND_HOST}:${PORT} (pid ${process.pid})`);
});

// Graceful shutdown. Without this, `docker stop` waits the full grace period
// and then SIGKILLs the process. Week 01 concepts section 6 explains why.
for (const signal of ['SIGTERM', 'SIGINT']) {
  process.on(signal, () => {
    console.log(`${signal} received, closing server`);
    server.close(() => {
      console.log('server closed, exiting');
      process.exit(0);
    });
  });
}
