'use strict';

const os = require('node:os');
const { createClient } = require('redis');
const { config, logger } = require('./config');
const { pool, connectWithRetry } = require('./db');

// A blocking pop holds its connection, so the worker uses a dedicated client for it.
const redis = createClient({ url: config.redisUrl, socket: { connectTimeout: 3000 } });
redis.on('error', (err) => logger.warn({ err: err.message }, 'redis client error'));

let stopping = false;
const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

async function processJob(id) {
  const { rows } = await pool.query(
    "UPDATE jobs SET status = 'processing', updated_at = now() WHERE id = $1 AND status = 'queued' RETURNING text", [id]
  );
  if (!rows.length) {
    logger.warn({ id }, 'job not found or already taken, skipping');
    return;
  }
  await sleep(config.workMs);
  const text = rows[0].text;
  const result = { words: text.split(/\s+/).filter(Boolean).length, upper: text.toUpperCase() };
  await pool.query(
    "UPDATE jobs SET status = 'done', result = $2, processed_by = $3, updated_at = now() WHERE id = $1",
    [id, result, os.hostname()]
  );
  logger.info({ id, words: result.words }, 'job done');
}

async function loop() {
  while (!stopping) {
    let item;
    try {
      // Time out every 2 s so a stop request is noticed promptly even when the queue is empty.
      item = await redis.blPop(config.queueName, 2);
    } catch (err) {
      if (stopping) break;
      logger.warn({ err: err.message }, 'queue read failed, retrying');
      await sleep(1000);
      continue;
    }
    if (!item) continue;
    try {
      await processJob(item.element);
    } catch (err) {
      // At-most-once: the id has left the queue, so a failure here leaves the row in 'processing'.
      // A production queue would use BLMOVE to a processing list, or a database-backed queue.
      logger.error({ id: item.element, code: err.code, err: err.message }, 'job failed');
      await pool.query("UPDATE jobs SET status = 'failed', updated_at = now() WHERE id = $1", [item.element]).catch(() => {});
    }
  }
}

async function main() {
  await connectWithRetry();
  await redis.connect();
  logger.info({ queue: config.queueName, workMs: config.workMs }, 'worker started');
  await loop();
  await Promise.allSettled([pool.end(), redis.close()]);
  logger.info('worker stopped cleanly');
  process.exit(0);
}

for (const signal of ['SIGTERM', 'SIGINT']) {
  process.on(signal, () => {
    logger.info(`${signal} received, finishing current job`);
    stopping = true;
    setTimeout(() => process.exit(1), config.shutdownTimeoutMs).unref();
  });
}

main().catch((err) => {
  logger.error({ code: err.code, err: err.message }, 'worker failed');
  process.exit(1);
});
