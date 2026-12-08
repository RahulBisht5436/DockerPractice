'use strict';

// Prints the configuration this container would run with, without connecting to anything.
// Exercise 3 uses it to test Compose's precedence rules: docker compose run --rm --no-deps api node src/print-config.js
const { describeConfig } = require('./config');

process.stdout.write(`${JSON.stringify({ ...describeConfig(), nodeEnv: process.env.NODE_ENV || null })}\n`);
