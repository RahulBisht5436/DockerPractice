'use strict';

// Idempotent schema migration. Run it as a one-off task (`docker compose run --rm migrate`) or as a
// service that the API waits for with `condition: service_completed_successfully`.
const { pool, connectWithRetry } = require('./db');
const { logger } = require('./config');

const MIGRATION = `
CREATE TABLE IF NOT EXISTS jobs (
  id           BIGSERIAL PRIMARY KEY,
  text         TEXT        NOT NULL CHECK (char_length(text) BETWEEN 1 AND 500),
  status       TEXT        NOT NULL DEFAULT 'queued' CHECK (status IN ('queued', 'processing', 'done', 'failed')),
  result       JSONB,
  processed_by TEXT,
  created_at   TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at   TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS jobs_status_idx ON jobs (status);
`;

async function main() {
  await connectWithRetry();
  await pool.query(MIGRATION);
  const { rows } = await pool.query('SELECT count(*)::int AS jobs FROM jobs');
  logger.info({ jobs: rows[0].jobs }, 'migration complete');
  await pool.end();
}

main().catch((err) => {
  logger.error({ code: err.code, err: err.message }, 'migration failed');
  process.exit(1);
});
