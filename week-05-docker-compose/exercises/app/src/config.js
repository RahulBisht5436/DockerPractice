'use strict';

const os = require('node:os');
const pino = require('pino');

const SERVICE = process.env.SERVICE_NAME || 'api';

const logger = pino({
  level: process.env.LOG_LEVEL || 'info',
  base: { service: SERVICE, hostname: os.hostname() }
});

// Postgres settings come from the standard PG* variables (PGHOST, PGUSER, PGPASSWORD, PGDATABASE),
// which the `pg` library reads itself. Only the presence of the password is ever reported.
const config = {
  service: SERVICE,
  port: Number(process.env.PORT || 3000),
  bindHost: process.env.BIND_HOST || '0.0.0.0',
  appEnv: process.env.APP_ENV || 'development',
  logLevel: process.env.LOG_LEVEL || 'info',
  greeting: process.env.GREETING || 'hello',
  redisUrl: process.env.REDIS_URL || 'redis://redis:6379',
  queueName: process.env.QUEUE_NAME || 'jobs',
  // How many times to try the first database connection before giving up. The default of 1 is
  // "fail fast and let the platform restart me"; exercise 2 is about what that costs.
  dbConnectAttempts: Math.max(1, Number(process.env.DB_CONNECT_ATTEMPTS || 1)),
  dbConnectDelayMs: Number(process.env.DB_CONNECT_DELAY_MS || 1000),
  workMs: Number(process.env.WORK_MS || 200)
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
    pgPasswordSet: Boolean(process.env.PGPASSWORD),
    dbConnectAttempts: config.dbConnectAttempts
  };
}

module.exports = { config, logger, describeConfig };
