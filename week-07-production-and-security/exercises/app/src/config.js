'use strict';

const fs = require('node:fs');
const os = require('node:os');
const pino = require('pino');

const SERVICE = process.env.SERVICE_NAME || 'api';

const logger = pino({
  level: process.env.LOG_LEVEL || 'info',
  base: { service: SERVICE, hostname: os.hostname() }
});

// A secret can arrive as NAME (an environment variable) or NAME_FILE (a path to a file, which is how
// Compose and Swarm secrets, Kubernetes secret volumes and the official Postgres image deliver them).
// Setting both is a configuration error, not a silent precedence rule.
function readSecret(name) {
  const direct = process.env[name];
  const file = process.env[`${name}_FILE`];
  if (direct !== undefined && file !== undefined) {
    throw new Error(`both ${name} and ${name}_FILE are set; set only one`);
  }
  if (file === undefined) {
    return { value: direct, source: direct === undefined ? 'unset' : 'env' };
  }
  let content;
  try {
    content = fs.readFileSync(file, 'utf8');
  } catch (err) {
    // The path is not secret; the content is never logged.
    throw new Error(`cannot read ${name}_FILE (${file}): ${err.code || err.message}`);
  }
  // `echo pass > file` adds a newline. The Postgres image strips trailing newlines from its _FILE
  // variables, so the client must do the same or authentication fails with a "wrong" password.
  return { value: content.replace(/\r?\n$/, ''), source: 'file' };
}

const pgPassword = readSecret('PGPASSWORD');

// Postgres host, user and database come from the standard PG* variables, which the `pg` library
// reads itself. The password is passed explicitly so that it can come from a file.
const config = {
  service: SERVICE,
  port: Number(process.env.PORT || 3000),
  bindHost: process.env.BIND_HOST || '0.0.0.0',
  appEnv: process.env.APP_ENV || 'development',
  logLevel: process.env.LOG_LEVEL || 'info',
  greeting: process.env.GREETING || 'hello',
  redisUrl: process.env.REDIS_URL || 'redis://redis:6379',
  queueName: process.env.QUEUE_NAME || 'jobs',
  pgPassword: pgPassword.value,
  pgPasswordSource: pgPassword.source,
  // How many times to try the first database connection before giving up. The default of 1 is
  // "fail fast and let the platform restart me"; Week 05 exercise 2 measured what that costs.
  dbConnectAttempts: Math.max(1, Number(process.env.DB_CONNECT_ATTEMPTS || 1)),
  dbConnectDelayMs: Number(process.env.DB_CONNECT_DELAY_MS || 1000),
  workMs: Number(process.env.WORK_MS || 200),
  shutdownTimeoutMs: Number(process.env.SHUTDOWN_TIMEOUT_MS || 8000)
};

function describeConfig() {
  return {
    service: config.service,
    appEnv: config.appEnv,
    logLevel: config.logLevel,
    greeting: config.greeting,
    queueName: config.queueName,
    pgHost: process.env.PGHOST || null,
    pgDatabase: process.env.PGDATABASE || null,
    pgPasswordSet: Boolean(config.pgPassword),
    pgPasswordSource: config.pgPasswordSource,
    dbConnectAttempts: config.dbConnectAttempts,
    uid: process.getuid(),
    gid: process.getgid()
  };
}

module.exports = { config, logger, describeConfig };
