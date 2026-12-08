'use strict';

const http = require('node:http');
const fs = require('node:fs');
const fsp = require('node:fs/promises');
const path = require('node:path');
const os = require('node:os');
const crypto = require('node:crypto');
const pino = require('pino');

const logger = pino({ level: process.env.LOG_LEVEL || 'info' });

const PORT = Number(process.env.PORT || 3000);
const BIND_HOST = process.env.BIND_HOST || '0.0.0.0';
const DATA_DIR = process.env.DATA_DIR || '/data';
const NOTES_FILE = path.join(DATA_DIR, 'notes.jsonl');
const SEED_FILE = path.join(DATA_DIR, 'IMAGE_SEED.txt');
const APP_VERSION = process.env.APP_VERSION || 'dev';

const MAX_BODY_BYTES = 4 * 1024;
const MAX_NOTE_LENGTH = 500;

// Appends are serialised so concurrent requests can never interleave partial lines.
let writeQueue = Promise.resolve();

async function probeWritable() {
  const probe = path.join(DATA_DIR, `.write-probe-${process.pid}-${Date.now()}`);
  try {
    await fsp.writeFile(probe, 'ok');
    await fsp.unlink(probe);
    return { writable: true };
  } catch (err) {
    return { writable: false, code: err.code, message: err.message };
  }
}

async function readNotes() {
  let raw;
  try {
    raw = await fsp.readFile(NOTES_FILE, 'utf8');
  } catch (err) {
    if (err.code === 'ENOENT') return { notes: [], skipped: 0 };
    throw err;
  }

  const notes = [];
  let skipped = 0;
  for (const line of raw.split('\n')) {
    if (!line.trim()) continue;
    try {
      notes.push(JSON.parse(line));
    } catch {
      // A torn final line is what a crash mid-write looks like; keep serving the rest.
      skipped += 1;
    }
  }
  if (skipped > 0) logger.warn({ skipped }, 'skipped unparseable lines in notes file');
  return { notes, skipped };
}

function appendNote(note) {
  const task = writeQueue.then(() => fsp.appendFile(NOTES_FILE, `${JSON.stringify(note)}\n`));
  writeQueue = task.catch(() => {});
  return task;
}

function sendJson(res, status, body) {
  const payload = JSON.stringify(body);
  res.writeHead(status, {
    'content-type': 'application/json; charset=utf-8',
    'content-length': Buffer.byteLength(payload)
  });
  res.end(payload);
}

function readJsonBody(req) {
  return new Promise((resolve, reject) => {
    let size = 0;
    const chunks = [];
    req.on('data', (chunk) => {
      size += chunk.length;
      if (size > MAX_BODY_BYTES) {
        reject(Object.assign(new Error('request body too large'), { status: 413 }));
        req.destroy();
        return;
      }
      chunks.push(chunk);
    });
    req.on('end', () => {
      try {
        resolve(JSON.parse(Buffer.concat(chunks).toString('utf8') || '{}'));
      } catch {
        reject(Object.assign(new Error('body is not valid JSON'), { status: 400 }));
      }
    });
    req.on('error', reject);
  });
}

async function handle(req, res) {
  const { pathname } = new URL(req.url, 'http://localhost');

  if (req.method === 'GET' && pathname === '/health') {
    const probe = await probeWritable();
    if (!probe.writable) {
      return sendJson(res, 503, { status: 'degraded', dataDir: DATA_DIR, ...probe });
    }
    return sendJson(res, 200, { status: 'ok' });
  }

  if (req.method === 'GET' && pathname === '/info') {
    const probe = await probeWritable();
    return sendJson(res, 200, {
      hostname: os.hostname(),
      appVersion: APP_VERSION,
      nodeVersion: process.version,
      uid: process.getuid(),
      gid: process.getgid(),
      dataDir: DATA_DIR,
      dataDirWritable: probe.writable,
      dataDirError: probe.code ?? null,
      seedFilePresent: fs.existsSync(SEED_FILE),
      uptimeSeconds: Math.round(process.uptime())
    });
  }

  if (req.method === 'GET' && pathname === '/notes') {
    const { notes, skipped } = await readNotes();
    return sendJson(res, 200, { count: notes.length, skippedLines: skipped, notes });
  }

  if (req.method === 'POST' && pathname === '/notes') {
    const body = await readJsonBody(req);
    const text = typeof body.text === 'string' ? body.text.trim() : '';
    if (!text || text.length > MAX_NOTE_LENGTH) {
      return sendJson(res, 400, { error: `text must be a non-empty string of at most ${MAX_NOTE_LENGTH} characters` });
    }
    const note = {
      id: crypto.randomUUID(),
      text,
      createdAt: new Date().toISOString(),
      writtenBy: os.hostname()
    };
    await appendNote(note);
    return sendJson(res, 201, note);
  }

  return sendJson(res, 404, { error: 'not found', path: pathname });
}

const server = http.createServer((req, res) => {
  const started = process.hrtime.bigint();
  res.on('finish', () => {
    const ms = Number(process.hrtime.bigint() - started) / 1e6;
    logger.info({ method: req.method, url: req.url, status: res.statusCode, ms: Math.round(ms) }, 'request');
  });

  handle(req, res).catch((err) => {
    const status = err.status || 500;
    if (status >= 500) logger.error({ err }, 'request failed');
    // Filesystem error codes (EACCES, EROFS, ENOSPC) are the diagnosis this week, so they are returned.
    sendJson(res, status, { error: err.message, code: err.code ?? null });
  });
});

server.listen(PORT, BIND_HOST, async () => {
  const probe = await probeWritable();
  const context = { port: PORT, host: BIND_HOST, dataDir: DATA_DIR, uid: process.getuid() };
  if (probe.writable) {
    logger.info(context, 'listening; data directory is writable');
  } else {
    logger.error({ ...context, code: probe.code, reason: probe.message }, 'listening; DATA DIRECTORY IS NOT WRITABLE');
  }
});

for (const signal of ['SIGTERM', 'SIGINT']) {
  process.on(signal, () => {
    logger.info(`${signal} received, closing server`);
    server.close(() => {
      writeQueue.finally(() => process.exit(0));
    });
    setTimeout(() => process.exit(1), 8000).unref();
  });
}
