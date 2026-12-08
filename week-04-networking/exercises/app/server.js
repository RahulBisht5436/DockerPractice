'use strict';

const http = require('node:http');
const dns = require('node:dns').promises;
const fs = require('node:fs');
const os = require('node:os');

const PORT = Number(process.env.PORT || 8080);
const BIND_HOST = process.env.BIND_HOST || '0.0.0.0';
const SERVICE_NAME = process.env.SERVICE_NAME || os.hostname();
const UPSTREAM_TIMEOUT_MS = Number(process.env.UPSTREAM_TIMEOUT_MS || 3000);
// Node reuses keep-alive connections by default, which pins a client to one backend
// even when DNS returns several. Exercise 1 turns this off to show the difference.
const UPSTREAM_KEEPALIVE = process.env.UPSTREAM_KEEPALIVE !== 'false';
const keepAliveAgent = new http.Agent({ keepAlive: true });

// The upstream is fixed at startup from configuration and is never taken from the request,
// so this service cannot be used to probe arbitrary addresses (no SSRF).
let UPSTREAM = null;
if (process.env.UPSTREAM_URL) {
  try {
    UPSTREAM = new URL(process.env.UPSTREAM_URL);
    if (UPSTREAM.protocol !== 'http:') throw new Error('only http:// upstreams are supported');
  } catch (err) {
    log('error', 'invalid UPSTREAM_URL; /upstream will be disabled', { value: process.env.UPSTREAM_URL, reason: err.message });
    UPSTREAM = null;
  }
}

// What each low-level error usually means in a container network. This mapping is the lesson.
const HINTS = {
  ENOTFOUND: 'The name did not resolve. Container names only resolve on a user-defined network that both containers share; the default bridge has no name resolution. Check spelling, the network, and aliases.',
  EAI_AGAIN: 'DNS lookup could not complete. Either the name is unknown and the upstream resolver timed out (common on the default bridge), or an --internal network has no route to an external resolver.',
  ECONNREFUSED: 'The address was reached but nothing is listening on that port. Use the CONTAINER port, not the host-published port, and check the target binds 0.0.0.0 rather than 127.0.0.1.',
  ETIMEDOUT: 'No reply to the connection attempt: packets are being dropped. Typical of an IP on a network you are not attached to, or a firewall.',
  EHOSTUNREACH: 'No route to that host from any network this container is attached to.',
  ENETUNREACH: 'No route to that network from this container. An --internal network has no default route out.',
  ECONNRESET: 'The connection was accepted and then reset by the other side or by something in between.'
};

function log(level, msg, extra = {}) {
  process.stdout.write(`${JSON.stringify({ level, time: new Date().toISOString(), service: SERVICE_NAME, msg, ...extra })}\n`);
}

function sendJson(res, status, body) {
  const payload = JSON.stringify(body, null, 2);
  res.writeHead(status, { 'content-type': 'application/json; charset=utf-8', 'content-length': Buffer.byteLength(payload) });
  res.end(payload);
}

function ipv4Addresses() {
  const result = {};
  for (const [name, addrs] of Object.entries(os.networkInterfaces())) {
    const v4 = (addrs || []).filter((a) => a.family === 'IPv4').map((a) => a.cidr);
    if (v4.length) result[name] = v4;
  }
  return result;
}

function resolvConf() {
  try {
    return fs.readFileSync('/etc/resolv.conf', 'utf8').split('\n').filter((l) => l.trim() && !l.startsWith('#'));
  } catch {
    return [];
  }
}

function failure(phase, err, started, resolvedAddress = null) {
  const code = err.code || 'UNKNOWN';
  let hint = HINTS[code] || 'Unrecognised error; inspect from inside with netshoot.';
  if (code === 'ETIMEDOUT' && phase === 'response') {
    hint = 'The TCP connection succeeded but no HTTP response arrived in time: the network is fine, the upstream application is slow or hung.';
  }
  return { ok: false, phase, errorCode: code, message: err.message, hint, resolvedAddress, latencyMs: Date.now() - started };
}

// The two phases are timed separately because they fail for different reasons:
// "dns" is about names and networks, "connect"/"response" is about ports, binds and routes.
async function callUpstream() {
  const started = Date.now();
  let address;
  try {
    ({ address } = await dns.lookup(UPSTREAM.hostname, { family: 4 }));
  } catch (err) {
    return failure('dns', err, started);
  }
  const dnsMs = Date.now() - started;

  return new Promise((resolve) => {
    let phase = 'connect';
    const req = http.get(UPSTREAM, {
      agent: UPSTREAM_KEEPALIVE ? keepAliveAgent : false,
      timeout: UPSTREAM_TIMEOUT_MS,
      headers: { 'x-calling-service': SERVICE_NAME },
      lookup: (_host, opts, cb) => (opts && opts.all ? cb(null, [{ address, family: 4 }]) : cb(null, address, 4))
    }, (res) => {
      let body = '';
      res.setEncoding('utf8');
      res.on('data', (chunk) => {
        if (body.length < 2048) body += chunk;
      });
      res.on('end', () => {
        let parsed = body;
        try { parsed = JSON.parse(body); } catch { /* keep text */ }
        resolve({ ok: true, status: res.statusCode, resolvedAddress: address, dnsMs, latencyMs: Date.now() - started, body: parsed });
      });
    });
    req.on('socket', (socket) => {
      // A fresh socket has not started connecting yet (lookup is pending), so `connecting`
      // is false for it too; only a reused keep-alive socket already has a remote address.
      if (socket.remoteAddress) phase = 'response';
      else socket.once('connect', () => { phase = 'response'; });
    });
    req.on('timeout', () => req.destroy(Object.assign(new Error(`no ${phase === 'connect' ? 'connection' : 'response'} within ${UPSTREAM_TIMEOUT_MS} ms`), { code: 'ETIMEDOUT' })));
    req.on('error', (err) => resolve(failure(phase, err, started, address)));
  });
}

async function handle(req, res) {
  const { pathname } = new URL(req.url, 'http://localhost');

  if (req.method !== 'GET') return sendJson(res, 405, { error: 'method not allowed' });

  if (pathname === '/health') return sendJson(res, 200, { status: 'ok', service: SERVICE_NAME });

  if (pathname === '/whoami') {
    return sendJson(res, 200, {
      service: SERVICE_NAME,
      hostname: os.hostname(),
      listening: `${BIND_HOST}:${PORT}`,
      interfaces: ipv4Addresses(),
      resolvConf: resolvConf(),
      calledBy: req.socket.remoteAddress,
      callingService: req.headers['x-calling-service'] || null
    });
  }

  if (pathname === '/upstream') {
    if (!UPSTREAM) return sendJson(res, 404, { error: 'no UPSTREAM_URL configured for this service' });
    const result = await callUpstream();
    const status = result.ok ? 200 : result.errorCode === 'ETIMEDOUT' ? 504 : 502;
    log(result.ok ? 'info' : 'warn', 'upstream call', { target: UPSTREAM.href, ok: result.ok, errorCode: result.errorCode, latencyMs: result.latencyMs });
    return sendJson(res, status, { from: SERVICE_NAME, target: UPSTREAM.href, ...result });
  }

  if (pathname === '/dns') {
    if (!UPSTREAM) return sendJson(res, 404, { error: 'no UPSTREAM_URL configured for this service' });
    try {
      const addresses = await dns.lookup(UPSTREAM.hostname, { all: true, family: 4 });
      return sendJson(res, 200, { name: UPSTREAM.hostname, addresses: addresses.map((a) => a.address), resolvConf: resolvConf() });
    } catch (err) {
      return sendJson(res, 502, { name: UPSTREAM.hostname, errorCode: err.code, hint: HINTS[err.code] || null, resolvConf: resolvConf() });
    }
  }

  return sendJson(res, 404, { error: 'not found', path: pathname });
}

const server = http.createServer((req, res) => {
  handle(req, res).catch((err) => {
    log('error', 'request failed', { reason: err.message });
    sendJson(res, 500, { error: 'internal error' });
  });
});

server.listen(PORT, BIND_HOST, () => {
  log('info', 'listening', { address: `${BIND_HOST}:${PORT}`, upstream: UPSTREAM ? UPSTREAM.href : null });
});

for (const signal of ['SIGTERM', 'SIGINT']) {
  process.on(signal, () => {
    log('info', `${signal} received, closing server`);
    server.close(() => process.exit(0));
    setTimeout(() => process.exit(1), 5000).unref();
  });
}
