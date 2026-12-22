import test from 'node:test';
import assert from 'node:assert/strict';
import { createRemoteDiagnostics } from '../src/feedback.js';

test('diagnostics redacts secrets and clipboard values', () => {
  const d = createRemoteDiagnostics({ deviceId: 'abc', version: '1.1.13-rc2', token: 'secret' });
  d.record('state', { token: 'do-not-keep', nested: { password: 'x', ok: 1 }, clipboard_text: 'hello' });
  const snapshot = d.snapshot();
  assert.equal(snapshot.device_id, 'abc');
  assert.equal(snapshot.events[0].data.token, undefined);
  assert.equal(snapshot.events[0].data.nested.password, undefined);
  assert.equal(snapshot.events[0].data.clipboard_text, undefined);
});

test('diagnostics upload sends bearer and marks duplicate', async () => {
  const calls = [];
  const d = createRemoteDiagnostics({ deviceId: 'abc', fetchImpl: async (url, options) => {
    calls.push({ url, options });
    return { ok: true, status: 201, text: async () => JSON.stringify({ feedback_id: 7 }) };
  }, token: 'bearer' });
  const first = await d.upload('/api/feedback', 'note');
  const second = await d.upload('/api/feedback', 'note');
  assert.equal(first.feedback_id, 7);
  assert.deepEqual(second, { duplicate: true });
  assert.equal(calls.length, 1);
  assert.equal(calls[0].options.headers.Authorization, 'Bearer bearer');
  const body = JSON.parse(calls[0].options.body);
  assert.equal(body.payload.events.length, 0);
  assert.equal(body.note, 'note');
});

test('automatic failure upload is de-duplicated', async () => {
  let count = 0;
  const d = createRemoteDiagnostics({ fetchImpl: async () => { count += 1; return { ok: true, status: 201, text: async () => '{}' }; } });
  await Promise.all([d.autoUploadFailure(Error('x')), d.autoUploadFailure(Error('y'))]);
  assert.equal(count, 1);
  assert.equal(d.snapshot().events.length, 2);
});
