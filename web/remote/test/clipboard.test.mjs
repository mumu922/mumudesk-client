import test from 'node:test';
import assert from 'node:assert/strict';
import { createClipboard, IMAGE_RGBA_FORMAT, TEXT_FORMAT } from '../src/clipboard.js';

function message(clipboard) {
  return { union: { $case: 'clipboard', clipboard } };
}

test('UTF-8 text is decoded without automatic system clipboard writes', () => {
  const sent = [];
  const received = [];
  const clipboard = createClipboard({ send: (value) => sent.push(value), onText: (text) => received.push(text) });
  clipboard.sendText('沐木 remote');
  assert.equal(sent[0].union.clipboard.format, TEXT_FORMAT);
  assert.deepEqual([...sent[0].union.clipboard.content], [...new TextEncoder().encode('沐木 remote')]);
  assert.deepEqual(clipboard.receive(sent[0]), { format: 'text', text: '沐木 remote' });
  assert.deepEqual(received, ['沐木 remote']);
});

test('multiple clipboard formats select text, then RGBA dimensions are checked', () => {
  let image;
  const clipboard = createClipboard({ send: () => {}, onImage: (value) => { image = value; } });
  const data = Uint8Array.of(1, 2, 3, 4);
  const result = clipboard.receive({ union: { $case: 'multi_clipboards', multi_clipboards: { clipboards: [
    { format: IMAGE_RGBA_FORMAT, content: data, width: 1, height: 1 },
    { format: TEXT_FORMAT, content: new TextEncoder().encode('text') },
  ] } } });
  assert.equal(result.text, 'text');
  assert.deepEqual([...image.content], [1, 2, 3, 4]);
  assert.throws(() => clipboard.receive(message({ format: IMAGE_RGBA_FORMAT, content: data, width: 2, height: 1 })), /尺寸无效/);
  clipboard.receive(message({ format: IMAGE_RGBA_FORMAT, content: data, width: 1, height: 1 }));
  assert.deepEqual([...image.content], [1, 2, 3, 4]);
});

test('compressed clipboard content requires a bounded decompressor and rejects malformed UTF-8', () => {
  const input = new TextEncoder().encode('compressed');
  let limit;
  const clipboard = createClipboard({
    send: () => {},
    decompress: (value, maxBytes) => { limit = maxBytes; return value; },
  });
  const result = clipboard.receive(message({ format: TEXT_FORMAT, compress: true, content: input }));
  assert.equal(result.text, 'compressed');
  assert.equal(limit, 8 * 1024 * 1024);
  assert.throws(() => clipboard.receive(message({ format: TEXT_FORMAT, content: Uint8Array.of(0xc3, 0x28) })), /UTF-8/);
});

test('clipboard does not send on receipt and rejects oversized images', () => {
  const sent = [];
  const clipboard = createClipboard({ send: (value) => sent.push(value) });
  assert.deepEqual(clipboard.receive(message({ format: 31, content: Uint8Array.of(1) })), { format: 'unsupported' });
  assert.equal(sent.length, 0);
  assert.throws(() => clipboard.sendImage({ data: new Uint8Array(5), width: 1, height: 1 }), /RGBA/);
});
