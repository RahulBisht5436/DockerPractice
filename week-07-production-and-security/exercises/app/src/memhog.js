'use strict';

// Exercise 2: allocate memory in steps until something stops the process, printing usage as it goes.
//   node src/memhog.js buffer 16    16 MB per step, outside the JavaScript heap (Buffers)
//   node src/memhog.js heap 16      16 MB per step, inside the JavaScript heap (strings in an array)
// The two modes die in different ways under a container memory limit; finding out how is the exercise.
const v8 = require('node:v8');

const mode = process.argv[2] || 'buffer';
const stepMb = Number(process.argv[3] || 16);
if (!['buffer', 'heap'].includes(mode) || !(stepMb >= 1 && stepMb <= 256)) {
  process.stderr.write('usage: node src/memhog.js buffer|heap [step-mb 1..256]\n');
  process.exit(2);
}

const MB = 1024 * 1024;
const held = [];
const heapLimitMb = Math.round(v8.getHeapStatistics().heap_size_limit / MB);
process.stdout.write(`mode=${mode} step=${stepMb}MB v8-heap-limit=${heapLimitMb}MB\n`);

let step = 0;
const timer = setInterval(() => {
  step++;
  if (mode === 'buffer') {
    // Buffer.alloc zero-fills, so the pages are touched and count against the cgroup immediately.
    held.push(Buffer.alloc(stepMb * MB, 1));
  } else {
    // Many small unique strings: each step adds roughly stepMb of live JavaScript heap.
    const chunk = [];
    for (let i = 0; i < stepMb * 1024; i++) chunk.push(`${step}:${i}:`.padEnd(1000, 'x'));
    held.push(chunk);
  }
  const m = process.memoryUsage();
  process.stdout.write(`step=${step} allocated~${step * stepMb}MB rss=${Math.round(m.rss / MB)}MB heapUsed=${Math.round(m.heapUsed / MB)}MB external=${Math.round(m.external / MB)}MB\n`);
  if (step >= 200) clearInterval(timer);
}, 200);
