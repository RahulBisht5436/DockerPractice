'use strict';

process.env.LOG_LEVEL = 'silent';

const { test } = require('node:test');
const assert = require('node:assert/strict');
const request = require('supertest');
const { app } = require('../server');

test('GET /health reports ok', async () => {
  const res = await request(app).get('/health').expect(200);
  assert.deepEqual(res.body, { status: 'ok' });
});

test('GET / returns the message and version', async () => {
  const res = await request(app).get('/').expect(200);
  assert.equal(res.body.message, 'week02 api');
  assert.ok('version' in res.body);
});

test('POST /echo returns the body', async () => {
  const res = await request(app).post('/echo').send({ a: 1 }).expect(201);
  assert.deepEqual(res.body, { received: { a: 1 } });
});

test('unknown paths return 404 with the path', async () => {
  const res = await request(app).get('/nope').expect(404);
  assert.equal(res.body.path, '/nope');
});
