'use strict';

// Prints the configuration this container would run with, without connecting to anything. Exercise 4
// uses it to show where the database password came from (env or file) without ever printing it:
//   docker compose run --rm --no-deps api node src/print-config.js
const { describeConfig } = require('./config');

process.stdout.write(`${JSON.stringify({ ...describeConfig(), nodeEnv: process.env.NODE_ENV || null })}\n`);
