import test from 'node:test';
import assert from 'node:assert/strict';
import { createClipboard, IMAGE_RGBA_FORMAT, TEXT_FORMAT } from '../src/clipboard.js';

test('sends and receives UTF-8 clipboard text without writing it back automatically', async () => {
  const sent = [];
  const received = [];
  const clipboard = createClipboard({ send: (message) => sent.push(message), onText: (text) => received.push(text) });
  clipboard.sendText('沐木 remote');
  assert.equal(sent[0].union.clipboard.format, TEXT_FORMAT);
  assert.deepEqual([...sent[0].union.clipboard.content], [...new TextEncoder().encode('沐木 remote')]);
  const result = clipboard.receive(sent[0]);
  assert.deepEqual(result, { format: 'text', text: '沐木 remote' });
  assert.deepEqual(received, ['沐木 remote']);
});

test('validates RGBA clipboard dimensions before sending or accepting', () => {
  const clipboard = createClipboard({ send: () => {} });
  assert.throws(() => clipboard.sendImage({ data: Uint8Array.of(1), width: 1, height: 1 }), /RGBA/);
  assert.throws(() => clipboard.receive({ union: { $case: 'clipboard', clipboard: {
    content: Uint8Array.of(1), format: IMAGE_RGBA_FORMAT, width: 1, height: 1,
  } } }), /尺寸无效/);
});
