const { test } = require('node:test');
const assert = require('node:assert/strict');
const { acquireIfCurrent } = require('../public/capture-start.js');

test('stops a microphone stream that resolves after recording was cancelled', async () => {
  let resolveAcquire;
  let stopped = 0;
  let current = true;
  const pending = acquireIfCurrent(
    () => new Promise(resolve => { resolveAcquire = resolve; }),
    () => current,
  );
  current = false;
  resolveAcquire({ getTracks: () => [{ stop: () => stopped++ }] });
  assert.equal(await pending, null);
  assert.equal(stopped, 1);
});

test('returns the stream when the recording request remains current', async () => {
  const stream = { getTracks: () => [] };
  assert.equal(await acquireIfCurrent(async () => stream, () => true), stream);
});
