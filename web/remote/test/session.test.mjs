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
  assert.equal(wsUrl('/api/web/sessions/s1/signal'), 'wss://desk.521015.xyz/api/web/sessions/s1/signal');
  assert.throws(() => wsUrl('ws://desk.example/ws'), /WSS/);
});

test('session requires deployment-owned codec', () => {
  assert.throws(() => new WebRemoteSession({ deviceId: 'x' }), /protobuf/);
});

test('uses the Lux session contract and envelopes WSS signaling', async () => {
  let path;
  let request;
  const frames = [];
  let socket;
  class FakeWebSocket {
    constructor(url) { this.url = url; this.readyState = 1; socket = this; }
    send(value) { frames.push(JSON.parse(value)); }
    close() { this.readyState = 3; }
  }
  const fetchImpl = async (value, options) => {
    path = value;
    request = JSON.parse(options.body);
    return { ok: true, status: 201, text: async () => JSON.stringify({
      session_id: 's1', signal_ticket: 'once', ice_servers: [{ urls: 'stun:test' }],
    }) };
  };
  const rtcFactory = async ({ onCandidate }) => {
    onCandidate('{"candidate":"c1"}');
    return { offer: 'webrtc://offer', sessionKey: 'sha-256 AA', send() {}, close() {}, buffered() { return 0; } };
  };
  const session = new WebRemoteSession({
    deviceId: 'peer-1', token: 'access', fetchImpl, WebSocketImpl: FakeWebSocket,
    rtcFactory, videoFactory: async () => ({ close() {} }),
    encodeMessage: () => new Uint8Array(), decodeMessage: () => ({}),
  });
  await session.start({});
  socket.onopen();
  assert.equal(path, '/api/web/sessions');
  assert.deepEqual(request, { peer_id: 'peer-1', login_method: 'request-approval', requested_caps: [], client_codecs: [] });
  assert.deepEqual(frames[0], { type: 'open', seq: 1, payload: { signal_ticket: 'once' } });
  await socket.onmessage({ data: JSON.stringify({ type: 'ready', seq: 2, payload: {} }) });
  assert.equal(frames.at(-1).type, 'offer');
  assert.equal(frames.at(-1).payload.session_key, 'sha-256 AA');
  session.close();
});

