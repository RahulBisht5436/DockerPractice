'use strict';

// Exercise 2: try to start N child processes and report how many the PID limit allowed.
//   docker run --rm --pids-limit 32 week07-jobs:1.0 node src/spawn-many.js 100
// A controlled stand-in for a fork bomb or a runaway process pool. Children are killed on exit.
const { spawn } = require('node:child_process');
const fs = require('node:fs');

const wanted = Math.min(Math.max(Number(process.argv[2]) || 100, 1), 1000);
const read = (file) => {
  try { return fs.readFileSync(`/sys/fs/cgroup/${file}`, 'utf8').trim(); } catch { return 'n/a'; }
};

const before = read('pids.current');
const children = [];
let started = 0;
let failed = 0;
let firstError = null;
let pending = wanted;

function finish() {
  process.stdout.write(`node alone: ${before} tasks; started ${started} of ${wanted} children; ${failed} failed (${firstError || 'no error'}); pids.current=${read('pids.current')} pids.max=${read('pids.max')}\n`);
  for (const child of children) child.kill('SIGKILL');
  process.exit(0);
}

for (let i = 0; i < wanted; i++) {
  const child = spawn('sleep', ['60'], { stdio: 'ignore' });
  children.push(child);
  child.on('spawn', () => { started++; if (--pending === 0) finish(); });
  child.on('error', (err) => { failed++; firstError = firstError || err.code; if (--pending === 0) finish(); });
}
