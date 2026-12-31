import test from 'node:test';
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { createPeerProtocol } from '../src/peer.js';
import { protobuf } from '../src/protobuf.js';
import { rendezvous } from '../src/protobuf-schema.js';
import { create, fileDesc, toBinary } from '../src/vendor/protobuf-es-2.17.0/protobuf.js';
import { nacl } from '../src/vendor/peer-crypto/index.js';

const IdPk = fileDesc(rendezvous).messages.find(m => m.name === 'IdPk');
const base64 = b => Buffer.from(b).toString('base64');
const fingerprint = 'sha-256 01:02';
const hash = { salt: 'device-test-salt', challenge: 'fresh-challenge' };
const approved = protobuf.encode({ login_response: { peer_info: { platform: 'Windows' } } });

function fixture(t, options = {}) {
  const root = nacl.sign.keyPair(), device = nacl.sign.keyPair(), box = nacl.box.keyPair();
  const sign = (fields, signer) => nacl.sign(toBinary(IdPk, create(IdPk, fields)), signer.secretKey);
  const channel = {
    transport: 'webrtc', remoteFingerprint: fingerprint,
    ticket: { signed_id_pk: base64(sign({ id: 'test', pk: device.publicKey }, root)) },
    sendRaw: bytes => sent.push(bytes),
    fail: reason => assert.fail(reason),
  };
  const sent = [], states = [];
  const peer = createPeerProtocol({ deviceId: 'test', onState: e => states.push(e.state), ...options }, base64(root.publicKey));
  t.after(() => peer.close());
  const signed = fields => protobuf.encode({ signed_id: {
    id: sign({ id: 'test', pk: box.publicKey, dtlsFingerprint: fingerprint, ...fields }, device),
  } });
  return { channel, peer, sent, states, signed };
}

test('a wrong identity, missing proof, changed DTLS fingerprint or legacy relay stops before login', t => {
  const { channel, peer, signed, sent } = fixture(t, { password: 'test' });
  assert.throws(() => peer.open({ ...channel, ticket: {} }), /身份证明/);
  assert.throws(() => peer.open(fixture(t).channel), /签名校验/);
  const wrong = fixture(t, { deviceId: 'wrong' });
  assert.throws(() => wrong.peer.open(wrong.channel), /不匹配/);
  peer.open(channel);
  assert.throws(() => peer.receive(signed({ dtlsFingerprint: 'sha-256 03:04' })), /证书/);
  assert.throws(() => peer.receive(signed({ id: 'wrong' })), /不匹配/);
  assert.throws(() => peer.receive(fixture(t).signed()), /签名校验/);
  const relay = fixture(t);
  relay.peer.open({ ...relay.channel, transport: 'relay' });
  assert.throws(() => relay.peer.receive(relay.signed({ dtlsFingerprint: '' })), /双向/);
  assert.deepEqual([sent.length, relay.sent.length], [0, 0]);
});

test('the WebRTC login answers the device challenge, then waits for native authorization', t => {
  const password = 'browser-本地-test';
  const { channel, peer, sent, signed, states } = fixture(t, { password });
  peer.open(channel);
  peer.receive(signed());
  assert.equal(protobuf.decode(sent.shift()).union.public_key.kx_version, 0);
  peer.receive(protobuf.encode({ hash }));
  const login = protobuf.decode(sent.shift()).union.login_request;
  const salted = createHash('sha256').update(password).update(hash.salt).digest();
  assert.deepEqual(Buffer.from(login.password), createHash('sha256').update(salted).update(hash.challenge).digest());
  assert.equal(login.username, 'test');
  assert.equal(login.version, '1.5.1');
  assert.equal(login.option.custom_fps, 20);
  const key = { key_event: { seq: '中文' } };
  assert.throws(() => peer.send(key), /等待/);
  assert.equal(sent.length, 0);
  peer.receive(approved);
  assert.deepEqual(states, ['approval', 'authorized']);
  peer.send(key);
  assert.equal(protobuf.decode(sent.shift()).union.key_event.union.seq, '中文');
});

test('file login without password requires a separate ordinary approval', t => {
  const { channel, peer, sent, signed, states } = fixture(t, { fileTransfer: true });
  peer.open(channel);
  peer.receive(signed());
  peer.receive(protobuf.encode({ hash }));
  const request = protobuf.decode(sent[1]).union.login_request;
  assert.equal(request.password.length, 0);
  assert.equal(request.union.$case, 'file_transfer');
  peer.receive(protobuf.encode({ login_response: { error: 'No Password Access' } }));
  assert.throws(() => peer.send({ file_action: { read_dir: { path: '' } } }), /等待/);
  peer.receive(approved);
  assert.deepEqual(states, ['approval', 'approval', 'authorized']);
});
