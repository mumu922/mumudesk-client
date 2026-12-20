import test from 'node:test';
import assert from 'node:assert/strict';
import { jsonFetch, wsUrl, WebRemoteSession } from '../src/session.js';

test('ticket request rejects device passwords and reusable proofs', async () => {
  let request;
  const fetchImpl = async (_path, options) => {
    request = JSON.parse(options.body);
    return { ok: true, status: 200, text: async () => JSON.stringify({ session_id: 's1', signal_ticket: 't', signal_url: 'wss://desk.example/ws' }) };
  };
  const result = await jsonFetch('/ticket', { peer_id: '123', login_method: 'request-approval', requested_caps: [], client_codecs: [] }, { fetchImpl });
  assert.equal(result.ticket, 't');
  assert.equal(result.session_id, 's1');
  assert.deepEqual(request, { peer_id: '123', login_method: 'request-approval', requested_caps: [], client_codecs: [] });
  await assert.rejects(() => jsonFetch('/ticket', { peer_id: '123', password_proof: 'reusable' }, { fetchImpl }), /禁止向网关发送设备密码/);
  await assert.rejects(() => jsonFetch('/ticket', { peer_id: '123', password: 'plaintext' }, { fetchImpl }), /禁止向网关发送设备密码/);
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

test('exposes decoded video frames to the page adapter', () => {
  const seen = [];
  const session = new WebRemoteSession({
    deviceId: 'x',
    encodeMessage: () => new Uint8Array(),
    decodeMessage: () => ({ video_frame: { frame_id: 4 } }),
  });
  const remove = session.onFrame((frame) => seen.push(frame));
  session._message(Uint8Array.of(1));
  assert.deepEqual(seen, [{ frame_id: 4 }]);
  remove();
  session._message(Uint8Array.of(2));
  assert.deepEqual(seen, [{ frame_id: 4 }]);
  session.close();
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

test('requests a one-time WSS relay ticket when WebRTC setup fails', async () => {
  const requests = [];
  const sockets = [];
  const states = [];
  class FakeWebSocket {
    constructor(url) { this.url = url; this.readyState = 1; this.sent = []; sockets.push(this); }
    send(value) { this.sent.push(value); }
    close() { this.readyState = 3; }
  }
  const fetchImpl = async (path, options) => {
    requests.push({ path, body: JSON.parse(options.body) });
    const data = path === '/api/relay/authorize'
      ? { direct_only: false, authorization_id: 'auth-1' }
      : path.endsWith('/relay')
      ? { relay_id: 'qclaw-shanghai', relay_ticket: 'relay-once', ws_url: 'wss://desk.example/relay' }
      : { session_id: 's1', signal_ticket: 'signal-once', signal_url: 'wss://desk.example/signal' };
    return { ok: true, status: 201, text: async () => JSON.stringify(data) };
  };
  const session = new WebRemoteSession({
    deviceId: 'peer-1', fetchImpl, WebSocketImpl: FakeWebSocket,
    rtcFactory: async () => { throw new Error('no ICE route'); },
    videoFactory: async () => ({ close() {} }),
    encodeMessage: (message) => Uint8Array.of(message.value),
    decodeMessage: (value) => value[0] === 9 ? ({ video_frame: { frame_id: 1 } }) : ({}),
    onState: ({ state }) => states.push(state),
  });
  await session.start({});
  sockets[0].onopen();
  await sockets[0].onmessage({ data: JSON.stringify({ type: 'ready', payload: {} }) });
  const relayRequest = requests.find((request) => request.path.endsWith('/relay'));
  assert.equal(relayRequest.path, '/api/web/sessions/s1/relay');
  assert.deepEqual(relayRequest.body, {});
  assert.equal(sockets.length, 2);
  const firstRelayFrame = JSON.parse(sockets[1].sent[0]);
  assert.equal(firstRelayFrame.payload.relay_ticket, 'relay-once');
  assert.equal(session.state, 'signaling', 'relay is not connected before gateway acknowledgement');
  await sockets[1].onmessage({ data: JSON.stringify({ type: 'ready' }) });
  assert.equal(session.route, 'relay');
  assert.equal(session.state, 'transport-open');
  session.sendMessage({ value: 7 });
  assert.deepEqual([...sockets[1].sent[1]], [7]);
  assert.ok(states.includes('transport-open'));
  session._message(Uint8Array.of(9));
  assert.equal(session.state, 'connected');
  assert.ok(states.includes('connected'));
  session.close();
});

test('does not request a relay outside the gateway allow-list', async () => {
  let relayRequested = false;
  const sockets = [];
  class FakeWebSocket {
    constructor() { this.readyState = 1; sockets.push(this); }
    send() {}
    close() {}
  }
  const fetchImpl = async (path) => {
    if (path.endsWith('/relay')) relayRequested = true;
    return { ok: true, status: 201, text: async () => JSON.stringify({
      session_id: 's1', signal_ticket: 'once', signal_url: 'wss://desk.example/signal',
      allowed_transports: ['webrtc-direct'],
    }) };
  };
  const notices = [];
  const session = new WebRemoteSession({
    deviceId: 'peer-1', fetchImpl, WebSocketImpl: FakeWebSocket,
    rtcFactory: async () => { throw new Error('no ICE route'); },
    videoFactory: async () => ({ close() {} }),
    encodeMessage: () => new Uint8Array(), decodeMessage: () => ({}),
    onNotice: (value) => notices.push(value),
  });
  await session.start({});
  sockets[0].onopen();
  await sockets[0].onmessage({ data: JSON.stringify({ type: 'ready' }) });
  assert.equal(relayRequested, false);
  assert.equal(session.state, 'failed');
  assert.match(notices.at(-1), /WSS 中继启动失败/);
});

test('honors relay authorization direct_only and reports relay usage once', async () => {
  const requests = [];
  class FakeWebSocket {
    constructor() { this.readyState = 1; }
    send() {}
    close() {}
  }
  const fetchImpl = async (path, options) => {
    requests.push({ path, body: JSON.parse(options.body) });
    if (path === '/api/relay/authorize') {
      return { ok: true, status: 200, text: async () => JSON.stringify({ direct_only: true }) };
    }
    return { ok: true, status: 201, text: async () => JSON.stringify({ session_id: 's1', signal_ticket: 'once', signal_url: 'wss://desk.example/signal' }) };
  };
  const notices = [];
  const session = new WebRemoteSession({
    deviceId: 'peer-1', fetchImpl, WebSocketImpl: FakeWebSocket,
    rtcFactory: async () => ({ offer: 'webrtc://offer', sessionKey: 'sha-256 AA', send() {}, close() {}, buffered() { return 0; } }),
    videoFactory: async () => ({ close() {} }), encodeMessage: () => Uint8Array.of(1), decodeMessage: () => ({}),
    onNotice: (value) => notices.push(value),
  });
  await session.start({});
  assert.equal(requests[0].path, '/api/relay/authorize');
  assert.ok(notices.some((value) => /仅允许打洞直连/.test(value)));
  session.route = 'relay';
  session.close();
  await new Promise((resolve) => setTimeout(resolve, 0));
  const usage = requests.find((request) => request.path.endsWith('/usage'));
  assert.equal(usage.body.role, 'consumer');
  assert.equal(usage.body.seq, 1);
  assert.equal(usage.body.route, 'relay');
  assert.equal(usage.body.tx_bytes, 0);
  assert.equal(usage.body.rx_bytes, 0);
});

test('reports relay usage with the session authorization and contributor role', async () => {
  const requests = [];
  class FakeWebSocket {
    constructor() { this.readyState = 1; }
    send() {}
    close() {}
  }
  const fetchImpl = async (path, options) => {
    requests.push({ path, body: JSON.parse(options.body) });
    if (path === '/api/relay/authorize') {
      return { ok: true, status: 200, text: async () => JSON.stringify({ direct_only: false, authorization_id: 'auth-7' }) };
    }
    if (path.endsWith('/relay')) {
      return { ok: true, status: 201, text: async () => JSON.stringify({ relay_id: 'contrib-1', relay_ticket: 'relay-once', ws_url: 'wss://desk.example/relay' }) };
    }
    if (path.endsWith('/usage')) {
      return { ok: true, status: 200, text: async () => JSON.stringify({ accepted: true }) };
    }
    return { ok: true, status: 201, text: async () => JSON.stringify({ session_id: 's2', role: 'contributor', signal_ticket: 'once', signal_url: 'wss://desk.example/signal', allowed_transports: ['relay'] }) };
  };
  const session = new WebRemoteSession({
    deviceId: 'peer-2', fetchImpl, WebSocketImpl: FakeWebSocket,
    rtcFactory: async () => { throw new Error('no ICE route'); },
    videoFactory: async () => ({ close() {} }),
    encodeMessage: () => Uint8Array.of(1, 2),
    decodeMessage: () => ({}),
  });
  await session.start({});
  session.route = 'relay';
  session.ticket.session_id = 's2';
  session.transport = { send() {}, close() {} };
  session.sendMessage({ value: 1 });
  session._message(Uint8Array.of(3, 4, 5));
  session.close();
  await new Promise((resolve) => setTimeout(resolve, 0));
  const usage = requests.find((request) => request.path.endsWith('/usage'));
  assert.equal(usage.body.role, 'contributor');
  assert.equal(usage.body.seq, 1);
  assert.equal(usage.body.tx_bytes, 2);
  assert.equal(usage.body.rx_bytes, 3);
});

test('closes the Lux session with an idempotent DELETE after usage reporting', async () => {
  const requests = [];
  const fetchImpl = async (path, options) => {
    requests.push({ path, method: options.method, body: options.body ? JSON.parse(options.body) : null });
    if (options.method === 'DELETE') return { ok: true, status: 204, text: async () => '' };
    if (path === '/api/relay/authorize') return { ok: true, status: 200, text: async () => JSON.stringify({ direct_only: false }) };
    return { ok: true, status: 201, text: async () => JSON.stringify({ session_id: 'close-1', signal_ticket: 'once', signal_url: 'wss://desk.example/signal' }) };
  };
  const session = new WebRemoteSession({
    deviceId: 'peer-close', fetchImpl,
    encodeMessage: () => Uint8Array.of(1), decodeMessage: () => ({}),
  });
  await session.start({});
  session.close();
  await new Promise((resolve) => setTimeout(resolve, 0));
  const close = requests.find((request) => request.method === 'DELETE');
  assert.deepEqual(close, { path: '/api/web/sessions/close-1', method: 'DELETE', body: null });
});

test('reports real Web usage seconds only after a decoded first frame', async () => {
  const requests = [];
  const fetchImpl = async (path, options) => {
    requests.push({ path, method: options.method, body: options.body ? JSON.parse(options.body) : null });
    if (path === '/api/account/usage-heartbeat') return { ok: true, status: 200, text: async () => '{}' };
    if (options.method === 'DELETE') return { ok: true, status: 204, text: async () => '' };
    if (path === '/api/relay/authorize') return { ok: true, status: 200, text: async () => JSON.stringify({ direct_only: true }) };
    return { ok: true, status: 201, text: async () => JSON.stringify({ session_id: 'usage-1', signal_ticket: 'once', signal_url: 'wss://desk.example/signal' }) };
  };
  const session = new WebRemoteSession({
    deviceId: 'peer-usage', token: 'token', fetchImpl,
    encodeMessage: () => Uint8Array.of(1), decodeMessage: () => ({}),
  });
  await session.start({});
  session._startedAt = (performance.now?.() || Date.now()) - 2500;
  session._firstFrame = true;
  session.close();
  await new Promise((resolve) => setTimeout(resolve, 0));
  const usage = requests.find((request) => request.path === '/api/account/usage-heartbeat');
  assert.equal(usage.body.session_id, 'usage-1');
  assert.ok(usage.body.active_seconds >= 1);
});

