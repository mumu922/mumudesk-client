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

test('missing production gateway is reported as an explicit deployment error', async () => {
  const fetchImpl = async () => ({
    ok: false,
    status: 404,
    text: async () => JSON.stringify({ error: '接口不存在' }),
  });
  await assert.rejects(
    () => jsonFetch('/api/web/sessions', { peer_id: '123' }, { fetchImpl }),
    /生产 Web 远控网关未配置/,
  );
});

test('gateway 404 preserves actionable account errors', async () => {
  const fetchImpl = async () => ({
    ok: false,
    status: 404,
    text: async () => JSON.stringify({ error: '设备不属于当前账号' }),
  });
  await assert.rejects(
    () => jsonFetch('/api/relay/authorize', { peer_id: '123' }, { fetchImpl }),
    error => error.message === '设备不属于当前账号',
  );
});

test('keeps compatibility with an isolated legacy ticket response', async () => {
  const fetchImpl = async () => ({ ok: true, status: 200, text: async () => JSON.stringify({ ticket: 'old', ws_url: 'wss://desk.example/ws' }) });
  const result = await jsonFetch('/legacy', { peer_id: 'x' }, { fetchImpl });
  assert.deepEqual({ ticket: result.ticket, signal_ticket: result.signal_ticket, signal_url: result.signal_url }, { ticket: 'old', signal_ticket: 'old', signal_url: 'wss://desk.example/ws' });
});

test('only accepts same-origin WSS without credentials, queries or fragments', () => {
  assert.equal(wsUrl('wss://desk.521015.xyz/ws'), 'wss://desk.521015.xyz/ws');
  assert.equal(wsUrl('/api/web/sessions/s1/signal'), 'wss://desk.521015.xyz/api/web/sessions/s1/signal');
  for (const url of ['ws://desk.521015.xyz/ws', 'wss://other.example/ws', '//other.example/ws',
    'wss://desk.521015.xyz:444/ws', 'wss://user:pass@desk.521015.xyz/ws', '/signal?ticket=secret',
    '/relay#secret', '/relay?', '/relay#']) {
    assert.throws(() => wsUrl(url), error => /同源 WSS/.test(error.message) && !error.message.includes('secret'));
  }
});

test('session requires a protobuf codec or peer protocol', () => {
  assert.throws(() => new WebRemoteSession({ deviceId: 'x' }), /protobuf/);
});

const response = (data, status = 200) => new Response(data ? JSON.stringify(data) : null, { status });

function gateway({ auth = { allowed: true }, ticket = {}, relay = {}, direct = true } = {}) {
  const requests = [], sockets = [], notices = [], stats = [], opens = [], raw = [];
  const context = { requests, sockets, notices, stats, opens, raw };
  class Socket {
    constructor(url) { this.url = url; this.readyState = 1; this.sent = []; sockets.push(this); }
    send(value) { this.sent.push(typeof value === 'string' ? JSON.parse(value) : value); }
    receive(data) { return this.onmessage({ data: data instanceof Uint8Array ? data : JSON.stringify(data) }); }
    close() { this.readyState = 3; this.onclose?.(); }
  }
  const fetchImpl = async (path, options) => {
    requests.push({ path, ...options, body: options.body ? JSON.parse(options.body) : null });
    if (options.method === 'DELETE') return response(null, 204);
    if (path === '/api/relay/authorize') return response(auth);
    if (path === '/api/web/sessions') return response({ session_id: 's1', signal_ticket: 'once', ...ticket }, 201);
    if (path.endsWith('/relay')) return response({ relay_id: 'example-node', relay_ticket: 'relay-once', ...relay });
    if (path.endsWith('/usage')) return response({ status: 'anomaly' });
    if (path === '/api/account/usage-heartbeat') return response({});
    return response({ error: 'unexpected request' }, 404);
  };
  const rtcFactory = async callbacks => {
    context.rtc = callbacks;
    if (!direct) throw Error('no route');
    callbacks.onCandidate('candidate-1');
    return {
      offer: 'webrtc://offer', sessionKey: 'sha-256 AA',
      send: value => raw.push(value), setAnswer() {}, close() {},
    };
  };
  const peerProtocol = {
    open: options => opens.push(options),
    send: value => opens.at(-1).sendRaw(Uint8Array.of(value, 8)),
    receive: value => value[0] === 9 ? { video_frame: { frame_id: 4 } } : null,
    close: () => { context.closed = true; },
  };
  const options = {
    deviceId: 'peer-1', token: 'access', fetchImpl, WebSocketImpl: Socket,
    peerProtocol, rtcFactory, externalMedia: true,
    onNotice: value => notices.push(value), onStats: value => stats.push(value),
  };
  context.options = options;
  context.start = async (session, payload = {}) => {
    await session.start({ surface: {}, keyboard: {} });
    const socket = sockets.at(-1);
    socket.onopen();
    await socket.receive({ type: 'ready', transport: 'signal', session_id: 's1', ...payload });
    return socket;
  };
  return context;
}

test('Gateway signal ticket is the first WSS frame and WebRTC opens the peer with the signed identity', async t => {
  let now = 0;
  t.mock.method(performance, 'now', () => now);
  const h = gateway();
  let media = 0;
  const session = new WebRemoteSession({
    ...h.options, videoFactory: () => { media++; }, inputFactory: () => { media++; },
  });
  const messages = [], frames = [];
  session.addMessageListener(value => messages.push(value));
  const remove = session.onFrame(value => frames.push(value));
  const signal = await h.start(session);
  assert.deepEqual(h.requests.map(r => r.path), ['/api/relay/authorize', '/api/web/sessions']);
  assert.deepEqual(h.requests[0].body, { peer_id: 'peer-1', requested_route: 'auto' });
  assert.deepEqual(h.requests[1].body, { peer_id: 'peer-1', login_method: 'request-approval', requested_caps: [], client_codecs: [] });
  assert.deepEqual(signal.sent[0], { type: 'open', seq: 1, payload: { signal_ticket: 'once' } });
  assert.equal(signal.sent.at(-1).type, 'offer');
  assert.equal(signal.sent.at(-1).payload.session_key, 'sha-256 AA');
  assert.equal(media, 0, 'the page owns its video and input');
  await signal.receive({ type: 'answer', payload: { signed_id_pk: 'signed', sdp: 'answer' } });
  h.rtc.onOpen({ remoteFingerprint: 'sha-256 BB' });
  assert.equal(h.opens[0].ticket.signed_id_pk, 'signed');
  assert.equal(h.opens[0].remoteFingerprint, 'sha-256 BB');
  assert.equal(h.opens[0].transport, 'webrtc');
  h.rtc.onRoute('direct');
  await signal.receive({ type: 'route', route: 'relay' });
  assert.equal(session.route, 'direct', 'an unobserved route hint cannot change billing');
  h.rtc.onFrame(Uint8Array.of(0));
  assert.equal(messages.length, 0);
  h.rtc.onFrame(Uint8Array.of(9));
  remove();
  h.rtc.onFrame(Uint8Array.of(9));
  assert.deepEqual(frames, [{ frame_id: 4 }]);
  assert.equal(messages.length, 2);
  assert.equal(session.state, 'transport-open', 'an encoded frame does not prove presentation');
  now = 5000;
  session.markPresented();
  assert.equal(session.state, 'connected');
  now = 7000;
  session.markPresented();
  now = 7500;
  await session.close();
  assert.ok(h.closed);
  assert.equal(h.requests.find(r => r.path.endsWith('/usage-heartbeat')).body.active_seconds, 2);
  assert.ok(!h.requests.some(r => r.path.endsWith('/usage')));
});

test('built-in video requires paint and subsecond sessions do not earn a whole second', async t => {
  let paint;
  t.mock.method(performance, 'now', () => 0);
  const h = gateway();
  const session = new WebRemoteSession({
    ...h.options, externalMedia: false, peerProtocol: undefined,
    encodeMessage: () => Uint8Array.of(1), decodeMessage: () => ({ video_frame: { frame_id: 3 } }),
    videoFactory: options => { paint = options.paint; return { push() {}, close() {} }; },
    inputFactory: () => ({ dispose() {} }),
  });
  await h.start(session);
  h.rtc.onOpen();
  h.rtc.onFrame(Uint8Array.of(9));
  assert.equal(session.state, 'transport-open');
  paint({ presented: 1 });
  assert.equal(session.state, 'connected');
  await session.close();
  assert.ok(!h.requests.some(r => r.path.endsWith('/usage-heartbeat')));
});

test('only authorized encrypted WSS is opened once and only successful binary writes count towards usage', async t => {
  const h = gateway({ direct: false, ticket: { directory_revision: 2 } });
  t.mock.method(globalThis, 'fetch', h.options.fetchImpl);
  const session = new WebRemoteSession({ ...h.options, fetchImpl: undefined });
  const signal = await h.start(session, { payload: { signed_id_pk: 'signed' } });
  assert.equal(h.requests.at(-1).path, '/api/web/sessions/s1/relay');
  assert.deepEqual(h.requests.at(-1).body, {});
  assert.deepEqual(signal.sent.at(-1), { type: 'relay_required', seq: 2, payload: {} });
  await signal.receive({ type: 'relay_required' });
  assert.equal(h.sockets.length, 2);
  const relay = h.sockets[1];
  relay.onopen();
  assert.deepEqual(relay.sent, [{ type: 'open', seq: 1, payload: { relay_ticket: 'relay-once' } }]);
  assert.equal(session.state, 'signaling');
  await relay.receive({ type: 'ready', transport: 'relay', session_id: 's1' });
  await relay.receive({ type: 'ready' });
  assert.equal(h.opens.length, 1);
  assert.equal(h.opens[0].transport, 'relay');
  assert.equal(h.opens[0].ticket.signed_id_pk, 'signed');
  assert.equal(h.stats.at(-1).relay, 'example-node');
  assert.equal(session.route, 'relay');
  assert.equal(session.state, 'transport-open');
  session.sendMessage(7);
  assert.deepEqual(relay.sent[1], Uint8Array.of(7, 8));
  await relay.receive(Uint8Array.of(9, 3, 4));
  assert.equal(session.state, 'transport-open');
  relay.send = () => { throw Error('send failed'); };
  assert.throws(() => session.sendMessage(5), /send failed/);
  await session.close();
  await session.close();
  assert.deepEqual(h.requests.slice(3).map(r => [r.method, r.path]), [
    ['POST', '/api/relay/sessions/s1/usage'], ['DELETE', '/api/web/sessions/s1'],
  ]);
  assert.ok(h.requests.every(r => r.headers.Authorization === 'Bearer access'));
  assert.ok(h.requests.slice(3).every(r => r.keepalive && r.mode === 'same-origin'));
  const { observed_at, ...payload } = h.requests[3].body;
  assert.ok(Number.isInteger(observed_at));
  assert.deepEqual(payload, {
    role: 'consumer', seq: 1, tx_bytes: 2, rx_bytes: 3,
    route: 'official', node_id: 'example-node',
  });
  assert.match(h.notices.at(-1), /对账异常/);
});

test('direct-only, rejected, unapproved and unencrypted sessions never request relay tickets', async () => {
  for (const auth of [{ direct_only: true }, { allowed: false }, { allowed: true, route: 'direct_only' },
    { allowed: true, degrade: 'direct_only' }, {}]) {
    const h = gateway({ auth, direct: false, ticket: { ice_servers: [{ urls: 'turn:x' }, { urls: 'stun:y' }] } });
    const session = new WebRemoteSession({ ...h.options, maxHandshakeRetries: 0 });
    await h.start(session);
    assert.deepEqual(h.rtc.iceServers, [{ urls: 'stun:y' }]);
    assert.equal(session.state, 'failed');
    assert.ok(h.notices.some(text => text.includes('仅允许打洞直连')));
    assert.ok(!h.requests.some(r => r.path.endsWith('/relay') || r.path.endsWith('/usage')));
  }
  for (const blocked of ['allowed_transports', 'no encryption']) {
    const h = gateway({ direct: false, ticket: blocked === 'allowed_transports' ? { allowed_transports: ['webrtc-direct'] } : {} });
    if (blocked === 'no encryption') Object.assign(h.options, { peerProtocol: undefined, encodeMessage() {}, decodeMessage() {} });
    const session = new WebRemoteSession({ ...h.options, maxHandshakeRetries: 0 });
    await h.start(session);
    assert.equal(session.state, 'failed');
    assert.match(h.notices.at(-1), blocked === 'allowed_transports' ? /未允许/ : /端到端认证/);
    assert.ok(!h.requests.some(r => r.path.endsWith('/relay')));
  }
});

test('identity failure or post-open WebRTC loss terminates without a silent downgrade', async () => {
  for (const invalid of [true, false]) {
    const h = gateway();
    if (invalid) h.options.peerProtocol.open = () => { throw Error('identity rejected'); };
    const session = new WebRemoteSession(h.options);
    await h.start(session);
    h.rtc.onOpen();
    if (!invalid) session.markPresented();
    h.rtc.onFallback('closed');
    assert.equal(session.state, 'failed');
    assert.ok(!h.requests.some(r => r.path.endsWith('/relay')));
    assert.equal(h.sockets[0].readyState, 3);
  }
});

test('relay and signal timeouts release the session, retries ignore stale callbacks and reset usage', async t => {
  t.mock.timers.enable({ apis: ['setTimeout'] });
  const h = gateway({ direct: false, ticket: { role: 'contributor' } });
  const session = new WebRemoteSession({ ...h.options, maxHandshakeRetries: 0 });
  await session.start();
  t.mock.timers.tick(30001);
  assert.equal(session.state, 'failed');
  assert.match(h.notices.at(-1), /信令连接超时/);
  await h.start(session);
  t.mock.timers.tick(30001);
  assert.equal(session.state, 'failed');
  assert.match(h.notices.at(-1), /中继连接超时/);
  for (const bytes of [1, 2]) {
    await h.start(session);
    const relay = h.sockets.at(-1);
    await relay.receive({ type: 'ready' });
    h.sockets[0].onerror();
    await h.sockets[2].receive(Uint8Array.of(9));
    assert.equal(session.state, 'transport-open');
    await relay.receive(new Uint8Array(bytes));
    await session.close();
  }
  assert.deepEqual(h.requests.filter(r => r.path.endsWith('/usage')).map(r => [r.body.role, r.body.seq, r.body.rx_bytes]),
    [['contributor', 1, 1], ['contributor', 1, 2]]);
  assert.equal(h.requests.filter(r => r.method === 'DELETE').length, 4);
});

test('a WebRTC gather with no ICE candidates switches to the authorized WSS relay early', async t => {
  t.mock.timers.enable({ apis: ['setTimeout'] });
  const h = gateway({ direct: true, ticket: { allowed_transports: ['webrtc', 'websocket-relay'] } });
  h.options.rtcFactory = async () => ({
    offer: 'webrtc://offer', sessionKey: 'sha-256 AA', send() {}, setAnswer() {}, close() {},
  });
  const session = new WebRemoteSession({ ...h.options, maxHandshakeRetries: 0 });
  await h.start(session);
  t.mock.timers.tick(5001);
  await new Promise(resolve => setImmediate(resolve));
  assert.equal(h.requests.filter(r => r.path.endsWith('/relay')).length, 1);
  assert.equal(h.sockets.length, 2);
  assert.ok(h.notices.some(text => text.includes('未收到 ICE 候选')));
  await session.close();
});

test('a direct WebRTC candidate-pair timeout falls back to the authorized WSS relay', async t => {
  t.mock.timers.enable({ apis: ['setTimeout'] });
  const h = gateway({ direct: true, ticket: { allowed_transports: ['webrtc', 'websocket-relay'] } });
  const session = new WebRemoteSession({ ...h.options, maxHandshakeRetries: 0 });
  await h.start(session);
  assert.equal(h.sockets.length, 1, 'only the signal socket exists before fallback');
  t.mock.timers.tick(30001);
  await new Promise(resolve => setImmediate(resolve));
  assert.equal(h.requests.filter(r => r.path.endsWith('/relay')).length, 1);
  assert.equal(h.sockets.length, 2, 'fallback opened the relay socket');
  assert.equal(session.state, 'signaling');
  await session.close();
});

test('cancellation while a ticket is pending never opens a socket or leaves a late session alive', async () => {
  const h = gateway();
  let release;
  const pending = new Promise(resolve => { release = resolve; });
  const session = new WebRemoteSession({
    ...h.options,
    fetchImpl: async (path, options) => {
      if (path === '/api/web/sessions') {
        session.close();
        assert.ok(options.signal.aborted);
        return pending;
      }
      return h.options.fetchImpl(path, options);
    },
  });
  const starting = session.start();
  release(response({ session_id: 'late', signal_ticket: 'unused' }));
  await starting;
  assert.equal(session.state, 'closed');
  assert.equal(h.sockets.length, 0);
  assert.equal(h.requests.at(-1).path, '/api/web/sessions/late');
});

test('bad gateway endpoints and missing relay tickets are rejected before the socket opens', async () => {
  const h = gateway({ ticket: { signal_url: 'wss://other.example/signal?ticket=secret' } });
  const session = new WebRemoteSession(h.options);
  await assert.rejects(session.start(), /同源 WSS/);
  assert.equal(h.sockets.length, 0);
  assert.equal(h.requests.at(-1).method, 'DELETE');
  for (const relay of [{ relay_url: '/ws?ticket=secret' }, { relay_ticket: '' }]) {
    const blocked = gateway({ direct: false, relay });
    const blockedSession = new WebRemoteSession(blocked.options);
    await blocked.start(blockedSession);
    assert.equal(blocked.sockets.length, 1);
    assert.ok(!blocked.sockets[0].sent.some(f => f.type === 'relay_required'));
    await blockedSession.close();
  }
});

