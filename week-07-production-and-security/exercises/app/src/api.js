'use strict';

const http = require('node:http');
const os = require('node:os');
const { createClient } = require('redis');
const { config, logger, describeConfig } = require('./config');
const { pool, connectWithRetry } = require('./db');
const { message } = require('./message');

const MAX_BODY_BYTES = 4096;
const MAX_SLOW_MS = 10000;
const startedAt = Date.now();

let shuttingDown = false;
// Exercise 3 fault: SIGUSR2 makes the process stop answering requests while staying alive, the way a
// deadlock or an exhausted connection pool does. The process is "running"; nothing is being served.
let wedged = false;
let inFlight = 0;

const redis = createClient({ url: config.redisUrl, socket: { connectTimeout: 3000 } });
redis.on('error', (err) => logger.warn({ err: err.message }, 'redis client error'));

const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

function sendJson(res, status, body) {
  const payload = JSON.stringify(body);
  res.writeHead(status, { 'content-type': 'application/json; charset=utf-8', 'content-length': Buffer.byteLength(payload) });
  res.end(payload);
}

function readJsonBody(req) {
  return new Promise((resolve, reject) => {
    let size = 0;
    const chunks = [];
    req.on('data', (chunk) => {
      size += chunk.length;
      if (size > MAX_BODY_BYTES) {
        reject(Object.assign(new Error('body too large'), { status: 413 }));
        req.destroy();
        return;
      }
      chunks.push(chunk);
    });
    req.on('end', () => {
      try {
        resolve(JSON.parse(Buffer.concat(chunks).toString('utf8') || '{}'));
      } catch {
        reject(Object.assign(new Error('invalid JSON'), { status: 400 }));
      }
    });
    req.on('error', reject);
  });
}

// Readiness checks both dependencies with a short timeout, and fails while draining so that a load
// balancer stops sending new work. Liveness (/health) checks nothing external: a database outage
// makes the API "not ready" without making the platform kill it.
async function readiness() {
  if (shuttingDown) return { ready: false, checks: { shutdown: 'draining' } };
  const withTimeout = (promise, ms) => Promise.race([
    promise,
    new Promise((_, reject) => setTimeout(() => reject(new Error(`timed out after ${ms} ms`)), ms))
  ]);
  const checks = {};
  await Promise.all([
    withTimeout(pool.query('SELECT 1'), 1500).then(() => { checks.postgres = 'ok'; }, (err) => { checks.postgres = err.code || err.message; }),
    withTimeout(redis.ping(), 1500).then(() => { checks.redis = 'ok'; }, (err) => { checks.redis = err.message; })
  ]);
  return { ready: checks.postgres === 'ok' && checks.redis === 'ok', checks };
}

async function handle(req, res) {
  const url = new URL(req.url, 'http://localhost');
  const path = url.pathname;

  if (req.method === 'GET' && path === '/') {
    return sendJson(res, 200, { message, greeting: config.greeting, servedBy: os.hostname() });
  }
  if (req.method === 'GET' && path === '/health') {
    return sendJson(res, 200, { status: 'ok' });
  }
  if (req.method === 'GET' && path === '/ready') {
    const result = await readiness();
    return sendJson(res, result.ready ? 200 : 503, result);
  }
  if (req.method === 'GET' && path === '/info') {
    return sendJson(res, 200, {
      ...describeConfig(),
      hostname: os.hostname(),
      nodeVersion: process.version,
      uptimeSeconds: Math.round((Date.now() - startedAt) / 1000),
      memory: process.memoryUsage()
    });
  }
  if (req.method === 'GET' && path === '/slow') {
    // A request that takes a known time, so a shutdown can be tested with work in flight.
    const ms = Math.min(Math.max(Number(url.searchParams.get('ms')) || 1000, 1), MAX_SLOW_MS);
    await sleep(ms);
    return sendJson(res, 200, { sleptMs: ms, servedBy: os.hostname() });
  }
  if (req.method === 'POST' && path === '/jobs') {
    const body = await readJsonBody(req);
    const text = typeof body.text === 'string' ? body.text.trim() : '';
    if (text.length < 1 || text.length > 500) {
      return sendJson(res, 400, { error: 'text must be a string of 1 to 500 characters' });
    }
    const { rows } = await pool.query('INSERT INTO jobs (text) VALUES ($1) RETURNING id, status, created_at', [text]);
    const job = rows[0];
    // If the push fails the row stays 'queued' and is visible as stuck, rather than silently lost.
    await redis.rPush(config.queueName, String(job.id));
    return sendJson(res, 202, { ...job, acceptedBy: os.hostname() });
  }
  if (req.method === 'GET' && path === '/jobs') {
    const limit = Math.min(Math.max(Number(url.searchParams.get('limit')) || 20, 1), 100);
    const { rows } = await pool.query(
      'SELECT id, text, status, result, processed_by, created_at, updated_at FROM jobs ORDER BY id DESC LIMIT $1', [limit]
    );
    const { rows: counts } = await pool.query('SELECT status, count(*)::int AS n FROM jobs GROUP BY status');
    return sendJson(res, 200, { counts: Object.fromEntries(counts.map((c) => [c.status, c.n])), jobs: rows });
  }
  const match = path.match(/^\/jobs\/(\d{1,18})$/);
  if (req.method === 'GET' && match) {
    const { rows } = await pool.query(
      'SELECT id, text, status, result, processed_by, created_at, updated_at FROM jobs WHERE id = $1', [match[1]]
    );
    return rows.length ? sendJson(res, 200, rows[0]) : sendJson(res, 404, { error: 'job not found' });
  }
  return sendJson(res, 404, { error: 'not found', path });
}

const server = http.createServer((req, res) => {
  if (wedged) return; // never answers; the socket stays open until the client gives up
  inFlight++;
  res.on('close', () => { inFlight--; });
  if (shuttingDown) res.setHeader('connection', 'close');
  handle(req, res).catch((err) => {
    const status = err.status || 500;
    if (status >= 500) logger.error({ code: err.code, err: err.message, path: req.url }, 'request failed');
    // Internal error details stay in the log; the client gets a stable, non-revealing message.
    sendJson(res, status, { error: status >= 500 ? 'internal error' : err.message });
  });
});

async function main() {
  await connectWithRetry();
  await redis.connect();
  server.listen(config.port, config.bindHost, () => {
    logger.info({ port: config.port, config: describeConfig() }, 'api listening');
  });
}

function shutdown(signal) {
  if (shuttingDown) return;
  shuttingDown = true;
  const started = Date.now();
  logger.info({ signal, inFlight }, 'shutdown started: no new connections, draining in-flight requests');
  // Stop accepting connections; requests already received run to completion. close() also drops
  // idle keep-alive connections, so clients reconnect elsewhere instead of to a closing process.
  server.close(async () => {
    await Promise.allSettled([pool.end(), redis.close()]);
    logger.info({ drainedInMs: Date.now() - started }, 'shutdown complete');
    process.exit(0);
  });
  server.closeIdleConnections();
  // Must be shorter than the stop grace period (Docker's default is 10 s), or SIGKILL arrives first
  // and nothing is logged.
  setTimeout(() => {
    logger.error({ inFlight, timeoutMs: config.shutdownTimeoutMs }, 'shutdown timed out, exiting with requests in flight');
    process.exit(1);
  }, config.shutdownTimeoutMs).unref();
}

process.on('SIGTERM', () => shutdown('SIGTERM'));
process.on('SIGINT', () => shutdown('SIGINT'));
process.on('SIGUSR2', () => {
  wedged = true;
  logger.warn('SIGUSR2 received: wedged, no further requests will be answered');
});

main().catch((err) => {
  logger.error({ code: err.code, err: err.message }, 'startup failed');
  process.exit(1);
});
