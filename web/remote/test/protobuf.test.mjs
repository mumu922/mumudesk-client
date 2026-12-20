import test from 'node:test';
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { protobuf, decodeIdPk } from '../src/protobuf.js';
import { messageSha256, rendezvousSha256 } from '../src/protobuf-schema.js';

const bytes = hex => new Uint8Array(Buffer.from(hex, 'hex'));
const hex = data => Buffer.from(data).toString('hex');

test('browser descriptors track the checked-in native schemas', () => {
  for (const [file, expected] of [['base/protos/message.proto', messageSha256],
    ['hbb_common/protos/rendezvous.proto', rendezvousSha256]]) {
    const schema = readFileSync(new URL('../../../libs/' + file, import.meta.url), 'utf8').replaceAll('\r\n', '\n');
    assert.equal(createHash('sha256').update(schema).digest('hex'), expected, 'Regenerate with web/remote/tools/protobuf.mjs');
  }
});

// Binary fixtures emitted by the native rust-protobuf 3.7.2 Message::write_to_bytes.
test('native wire fixtures match web input, login, display, clipboard, video and file messages', () => {
  const vectors = [
    ['3a270a047765623122087765622d7465737432085204100120025814480150ffffffffffffffffff01', {
      login_request: { username: 'web1', my_id: 'web-test', video_ack_required: true,
        session_id: '18446744073709551615', option: { custom_fps: 20, supported_decoding: { ability_h264: 1, prefer: 2 } } },
    }],
    ['4a110a0473616c7412096368616c6c656e6765', { hash: { salt: 'salt', challenge: 'challenge' } }],
    ['422512231204686f73741a0757696e646f7773221208ff1318800a20d00549000000000000f43f', {
      login_response: { peer_info: { hostname: 'host', platform: 'Windows',
        displays: [{ x: -1280, width: 1280, height: 720, scale: 1.25 }] } },
    }],
    ['42080a0644656e696564', { login_response: { error: 'Denied' } }],
    ['520a08021009182222020104', { union: { $case: 'mouse_event', mouse_event: { mask: 2, x: -5, y: 17, modifiers: [1, 4] } } }],
    ['7a083206e6b290e69ca8', { key_event: { seq: '沐木' } }],
    ['7a0408011864', { key_event: { down: true, control_key: 100 } }],
    ['82010b120968656c6c6f20e6b290', { clipboard: { content: new TextEncoder().encode('hello 沐'), format: 0 } }],
    ['3210520e0a0c0a050000000165100118e807', { video_frame: { h264s: { frames: [{ data: bytes('0000000165'), key: true, pts: 1000 }] } } }],
    ['9a01026001', { misc: { union: { $case: 'video_received', video_received: true } } }],
    ['8a01064a0408012000', { file_action: { send_confirm: { id: 1, union: { $case: 'offset_blk', offset_blk: 0 } } } }],
    ['92010c120a08071a04010203042802', { file_response: { block: { id: 7, data: bytes('01020304'), blk_id: 2 } } }],
    ['220a0a020102120203041801', { public_key: { asymmetric_value: bytes('0102'), symmetric_value: bytes('0304'), kx_version: 1 } }],
    ['70ffffffffffffffffff01', { cursor_id: '18446744073709551615' }],
    ['9a010432021001', { misc: { permission_info: { enabled: true } } }],
    ['9a0105ca02023801', { misc: { game_request: { action: { $case: 'grayscale_display', grayscale_display: -1 } } } }],
  ];
  for (const [wire, input] of vectors) {
    assert.equal(hex(protobuf.encode(input)), wire);
    const decoded = protobuf.decode(bytes(wire).buffer);
    assert.equal(decoded.union.$case, input.union?.$case ?? Object.keys(input)[0]);
    assert.equal(hex(protobuf.encode(decoded)), wire);
  }
  assert.equal(protobuf.decode(bytes(vectors[2][0])).union.login_response.union.peer_info.displays[0].x, -1280);
  assert.equal(protobuf.decode(bytes(vectors[8][0])).union.video_frame.union.h264s.frames[0].pts, 1000);
  assert.equal(protobuf.decode(bytes(vectors[10][0])).union.file_action.union.send_confirm.union.offset_blk, 0);
  assert.equal(protobuf.decode(bytes(vectors[14][0])).union.misc.union.permission_info.permission, 0);
});

test('IdPk retains the native DTLS binding, invalid bytes and ambiguous oneofs fail', () => {
  const key = '0102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f20';
  assert.deepEqual(decodeIdPk(bytes('0a04746573741220' + key + '1a0d7368612d3235362030313a30322001')), {
    id: 'test', pk: bytes(key), dtls_fingerprint: 'sha-256 01:02', kx_version: 1,
  });
  assert.throws(() => protobuf.decode(bytes('3210520e0a0c0a0500')));
  assert.throws(() => protobuf.encode({ login_request: { password: 'plaintext' } }));
  assert.throws(() => protobuf.encode({ key_event: { chr: 65, seq: 'a' } }));
  assert.throws(() => protobuf.encode({ login_request: { session_id: 2 ** 60 } }));
});
