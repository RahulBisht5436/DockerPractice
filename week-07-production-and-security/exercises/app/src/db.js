'use strict';

const { Pool } = require('pg');
const { config, logger } = require('./config');

const pool = new Pool({
  password: config.pgPassword,
  max: 5,
  connectionTimeoutMillis: 3000,
  idleTimeoutMillis: 30000,
  statement_timeout: 5000
});

// An idle client that loses its connection (for example when Postgres restarts) emits 'error' on
// the pool. Without this handler the process would crash; with it, the next query reconnects.
pool.on('error', (err) => logger.warn({ err: err.message }, 'idle database client error'));

const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

async function connectWithRetry() {
  for (let attempt = 1; attempt <= config.dbConnectAttempts; attempt++) {
    try {
      await pool.query('SELECT 1');
      logger.info({ attempt }, 'database reachable');
      return;
    } catch (err) {
      const last = attempt === config.dbConnectAttempts;
      logger[last ? 'error' : 'warn'](
        { attempt, of: config.dbConnectAttempts, code: err.code, err: err.message },
        last ? 'database unreachable, giving up' : 'database not ready, retrying'
      );
      if (last) throw err;
      await sleep(config.dbConnectDelayMs);
    }
  }
}

module.exports = { pool, connectWithRetry };
