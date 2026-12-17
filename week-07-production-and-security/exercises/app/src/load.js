'use strict';

// A dependency-free load generator for exercises 2 and 3. Run it from a container on the same network
// as the target so that host port forwarding is not part of the measurement:
//   node src/load.js --url http://api:3000/ --concurrency 20 --duration 10
// Prints one JSON summary: requests by status, errors by code, latency percentiles and requests/second.
const http = require('node:http');

function parseArgs(argv) {
  const args = { url: 'http://api:3000/', concurrency: 10, duration: 10, timeout: 5000, method: 'GET', body: null };
  for (let i = 0; i < argv.length; i += 2) {
    const key = argv[i].replace(/^--/, '');
    if (!(key in args)) throw new Error(`unknown option --${key}`);
    args[key] = ['concurrency', 'duration', 'timeout'].includes(key) ? Number(argv[i + 1]) : argv[i + 1];
  }
  if (!(args.concurrency >= 1 && args.concurrency <= 500)) throw new Error('--concurrency must be 1 to 500');
  if (!(args.duration > 0 && args.duration <= 600)) throw new Error('--duration must be 1 to 600 seconds');
  return args;
}

function percentile(sorted, p) {
  if (!sorted.length) return null;
  return sorted[Math.min(sorted.length - 1, Math.floor((p / 100) * sorted.length))];
}

async function main() {
  const args = parseArgs(process.argv.slice(2));
  const agent = new http.Agent({ keepAlive: true, maxSockets: args.concurrency });
  const statuses = {};
  const errors = {};
  const latencies = [];
  const perSecond = [];
  const started = Date.now();
  const deadline = started + args.duration * 1000;

  const record = (bucket) => {
    const second = Math.floor((Date.now() - started) / 1000);
    perSecond[second] = perSecond[second] || { ok: 0, fail: 0 };
    perSecond[second][bucket]++;
  };

  const once = () => new Promise((resolve) => {
    const t0 = process.hrtime.bigint();
    const req = http.request(args.url, { method: args.method, agent, timeout: args.timeout, headers: args.body ? { 'content-type': 'application/json' } : {} }, (res) => {
      res.resume();
      res.on('end', () => {
        latencies.push(Number(process.hrtime.bigint() - t0) / 1e6);
        statuses[res.statusCode] = (statuses[res.statusCode] || 0) + 1;
        record(res.statusCode < 500 ? 'ok' : 'fail');
        resolve();
      });
    });
    req.on('timeout', () => req.destroy(Object.assign(new Error('timeout'), { code: 'TIMEOUT' })));
    req.on('error', (err) => {
      errors[err.code || err.message] = (errors[err.code || err.message] || 0) + 1;
      record('fail');
      resolve();
    });
    if (args.body) req.write(args.body);
    req.end();
  });

  const workers = Array.from({ length: args.concurrency }, async () => {
    while (Date.now() < deadline) await once();
  });
  await Promise.all(workers);
  agent.destroy();

  latencies.sort((a, b) => a - b);
  const elapsed = (Date.now() - started) / 1000;
  const round = (n) => (n === null ? null : Math.round(n * 10) / 10);
  process.stdout.write(`${JSON.stringify({
    url: args.url,
    concurrency: args.concurrency,
    seconds: round(elapsed),
    requests: latencies.length + Object.values(errors).reduce((a, b) => a + b, 0),
    rps: round(latencies.length / elapsed),
    statuses,
    errors,
    latencyMs: { p50: round(percentile(latencies, 50)), p95: round(percentile(latencies, 95)), p99: round(percentile(latencies, 99)), max: round(latencies[latencies.length - 1] ?? null) },
    perSecond: perSecond.map((s) => s || { ok: 0, fail: 0 })
  })}\n`);
}

main().catch((err) => {
  process.stderr.write(`${err.message}\n`);
  process.exit(2);
});
