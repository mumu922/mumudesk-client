import test from 'node:test';
import assert from 'node:assert/strict';
import { decompress } from '../src/zstd.js';
import { createClipboard } from '../src/clipboard.js';

// Rust zstd 0.13.1, libzstd 1.5.6. bulk::Compressor::new(3).compress(...)
// matches hbb_common. encode_all(..., 3) omits the content size.
const frame = (value) => Buffer.from(value, 'base64');
const clip = frame('KLUv/WAAH8UAAIDmspDmnKjmtYvor5Xwn6q1AQDaf/q5BA==');
const stream = frame('KLUv/QBYVAAAEFJSAQD7/znAAgkAAFI=');

test('Rust bulk clipboard frames decode synchronously and honor the declared size', () => {
  const clipboard = createClipboard({ send: () => assert.fail('unexpected echo'), decompress });
  const result = clipboard.receive({ clipboard: { content: clip, compress: true } });
  assert.equal(result.text, '沐木测试🪵'.repeat(512));
  assert.equal(decompress(clip, 8192).length, 8192);
  assert.throws(() => decompress(clip, 8191), /超过上限/);
  assert.equal(decompress(frame('KLUv/SAAAQAA'), 0).length, 0);
});

test('Rust streaming frames with unknown size are limited across all blocks', () => {
  const actual = decompress(stream, 131073);
  assert.equal(Buffer.compare(actual, Buffer.alloc(131073, 82)), 0);
  assert.throws(() => decompress(stream, 131072), /超过上限/);
});

test('invalid headers, oversized windows and trailing frames are refused before decoding', () => {
  const bigWindow = Buffer.from(stream);
  bigWindow[5] = 0xff;
  assert.throws(() => decompress(bigWindow, 131073), /窗口超过上限/);
  const highBits = Buffer.from('28b52ffde00000000001000000010000', 'hex');
  assert.throws(() => decompress(highBits, 131073), /超过上限/);
  assert.throws(() => decompress(Buffer.concat([clip, bigWindow]), 131073), /多余数据/);
  assert.throws(() => decompress(clip.subarray(0, -1), 8192), /不完整/);
  assert.throws(() => decompress(clip, Infinity), /上限无效/);
  assert.throws(() => decompress(frame('KLUv/QRYVAAAEFJSAQD7/znAAgkAAFLcD5FE'), 131073), /校验和/);
});
