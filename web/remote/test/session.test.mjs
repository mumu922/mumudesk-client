import test from 'node:test';
import assert from 'node:assert/strict';
import { jsonFetch, wsUrl, WebRemoteSession } from '../src/session.js';

test('ticket request sends only device id and proof', async () => {
  let request;
  const fetchImpl = async (_path, options) => {
    request = JSON.parse(options.body);
    return { ok: true, status: 200, text: async () => JSON.stringify({ session_id: 's1', signal_ticket: 't', signal_url: 'wss://desk.example/ws' }) };
  };
  const result = await jsonFetch('/ticket', { peer_id: '123', login_method: 'request-approval', requested_caps: [], client_codecs: [], password_proof: 'p' }, { fetchImpl });
  assert.equal(result.ticket, 't');
  assert.equal(result.session_id, 's1');
  assert.deepEqual(request, { peer_id: '123', login_method: 'request-approval', requested_caps: [], client_codecs: [], password_proof: 'p' });
  await assert.rejects(() => jsonFetch('/ticket', { peer_id: '123', password: 'plaintext' }, { fetchImpl }), /明文设备密码/);
});

test('keeps compatibility with an isolated legacy ticket response', async () => {
  const fetchImpl = async () => ({ ok: true, status: 200, text: async () => JSON.stringify({ ticket: 'old', ws_url: 'wss://desk.example/ws' }) });
  const result = await jsonFetch('/legacy', { peer_id: 'x' }, { fetchImpl });
  assert.deepEqual({ ticket: result.ticket, signal_ticket: result.signal_ticket, signal_url: result.signal_url }, { ticket: 'old', signal_ticket: 'old', signal_url: 'wss://desk.example/ws' });
});

test('signaling URL must be WSS', () => {
  assert.equal(wsUrl('wss://desk.example/ws'), 'wss://desk.example/ws');
  assert.throws(() => wsUrl('ws://desk.example/ws'), /WSS/);
});

test('session requires deployment-owned codec', () => {
  assert.throws(() => new WebRemoteSession({ deviceId: 'x' }), /protobuf/);
});

