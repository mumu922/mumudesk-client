import test from 'node:test';
import assert from 'node:assert/strict';
import { createWebGatewayConnect } from '../src/gateway.js';

class FakeSession {
  static instances = [];
  constructor(options) {
    this.options = options;
    this.route = 'unknown';
    this.ticket = null;
    this.transport = null;
    this.sent = [];
    FakeSession.instances.push(this);
  }
  start(ui) { this.ui = ui; return Promise.resolve(this); }
  sendMessage(message) { this.sent.push(message); }
  onFrame() { return () => {}; }
  addMessageListener() { return () => {}; }
  close() { this.closed = true; }
  fail(error) { this.failure = error; }
}

test('built-in gateway adapter defers start until the page has listeners', async () => {
  FakeSession.instances = [];
  const connect = createWebGatewayConnect({
    token: 'access',
    codec: { encode: value => value, decode: value => value },
    WebRemoteSessionImpl: FakeSession,
  });
  const adapter = await connect('peer-1');
  assert.equal(adapter.deferredStart, true);
  assert.equal(FakeSession.instances.length, 1);
  await adapter.start({ canvas: 'canvas' });
  assert.deepEqual(FakeSession.instances[0].ui, { canvas: 'canvas' });
});

test('device password is only passed to the deployment-owned authenticator after transport opens', async () => {
  FakeSession.instances = [];
  const auth = [];
  const connect = createWebGatewayConnect({
    codec: {
      encode: value => value,
      decode: value => value,
      authenticate: async value => { auth.push(value); value.send({ type: 'password-proof' }); },
    },
    WebRemoteSessionImpl: FakeSession,
  });
  const adapter = await connect('peer-2', { password: 'one-time-secret' });
  const core = FakeSession.instances[0];
  core.options.onState({ state: 'transport-open' });
  await new Promise(resolve => setImmediate(resolve));
  assert.equal(auth.length, 1);
  assert.equal(auth[0].deviceId, 'peer-2');
  assert.equal(auth[0].password, 'one-time-secret');
  assert.deepEqual(core.sent, [{ type: 'password-proof' }]);
  assert.equal(adapter.route, 'unknown');
});

test('password use fails closed when the codec has no end-to-end authenticator', async () => {
  const connect = createWebGatewayConnect({
    codec: { encode: value => value, decode: value => value },
    WebRemoteSessionImpl: FakeSession,
  });
  await assert.rejects(() => connect('peer-3', { password: 'secret' }), /端到端设备认证/);
});

