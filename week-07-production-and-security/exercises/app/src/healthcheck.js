'use strict';

// A healthcheck that needs no curl, wget or shell, so it also works on distroless images:
//   HEALTHCHECK CMD ["node", "src/healthcheck.js"]
// Exit 0 if GET /health answers 200 within the timeout, else 1. The timeout must be shorter than the
// healthcheck's own timeout, so that a hung server is reported as unhealthy rather than as a timeout.
const http = require('node:http');

const port = Number(process.env.PORT || 3000);
const path = process.argv[2] || '/health';
const timeoutMs = Number(process.env.HEALTHCHECK_TIMEOUT_MS || 2000);

const req = http.get({ host: '127.0.0.1', port, path, timeout: timeoutMs }, (res) => {
  res.resume();
  process.exit(res.statusCode === 200 ? 0 : 1);
});
req.on('timeout', () => { req.destroy(); process.stderr.write(`no response from ${path} in ${timeoutMs} ms\n`); process.exit(1); });
req.on('error', (err) => { process.stderr.write(`${err.code || err.message}\n`); process.exit(1); });
