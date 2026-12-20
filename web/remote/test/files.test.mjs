import test from 'node:test';
import assert from 'node:assert/strict';
import { BLOCK_SIZE, createFiles, normalPath } from '../src/files.js';

function response(name, value) {
  return { union: { $case: 'file_response', file_response: { union: { $case: name, [name]: value } } } };
}

test('normalPath rejects traversal and absolute paths', () => {
  assert.equal(normalPath('/'), '/');
  assert.equal(normalPath('folder/file.txt'), '/folder/file.txt');
  assert.throws(() => normalPath('../secret'));
  assert.throws(() => normalPath('C:/secret'));
  assert.throws(() => normalPath('/secret'));
});

test('upload waits for explicit confirmation and emits 128 KiB response blocks', async () => {
  const sent = [];
  const done = [];
  const files = createFiles({ send: (m) => sent.push(m), onComplete: (v) => done.push(v) });
  const bytes = new Uint8Array(BLOCK_SIZE + 3).fill(7);
  const transfer = await files.upload(bytes, { path: 'drop', name: 'sample.bin', id: 10 });
  assert.equal(sent[0].union.file_action.union.$case, 'receive');
  await files.receive(response('digest', { id: 10, file_num: 0, file_size: bytes.length, is_upload: false }));
  assert.equal(sent.length, 1, 'no write is sent before user confirmation');
  await transfer.confirm(true);
  assert.equal(sent[1].union.$case, 'file_action');
  await new Promise((resolve) => setImmediate(resolve));
  const blocks = sent.filter((m) => m.union?.$case === 'file_response');
  assert.equal(blocks.length, 2);
  assert.equal(blocks[0].union.file_response.union.block.data.length, BLOCK_SIZE);
  assert.equal(blocks[1].union.file_response.union.block.data.length, 3);
  await files.receive(response('done', { id: 10, file_num: 0 }));
  assert.equal(done[0].size, bytes.length);
});

test('download rejects out-of-order blocks and requires a gesture to save', async () => {
  let completed;
  const files = createFiles({ send: () => {}, onComplete: (v) => { completed = v; } });
  const transfer = files.download({ path: 'remote/sample.bin', id: 20 });
  await files.receive(response('digest', { id: 20, file_num: 0, file_size: 3, is_upload: true }));
  transfer.confirm(true);
  await assert.rejects(() => files.receive(response('block', { id: 20, file_num: 0, blk_id: 1, data: Uint8Array.of(1), compressed: false })));
  await files.receive(response('block', { id: 20, file_num: 0, blk_id: 0, data: Uint8Array.of(1, 2, 3), compressed: false }));
  await files.receive(response('done', { id: 20, file_num: 0 }));
  assert.deepEqual([...completed.bytes], [1, 2, 3]);
  assert.throws(() => files.download({ path: 'remote/x', id: 21 }).save());
  assert.throws(() => transfer.save());
});

test('compressed blocks fail clearly without an explicit decompressor', async () => {
  const files = createFiles({ send: () => {} });
  const transfer = files.download({ path: 'remote/sample.bin', id: 30 });
  await files.receive(response('digest', { id: 30, file_num: 0, file_size: 1, is_upload: true }));
  transfer.confirm(true);
  await assert.rejects(() => files.receive(response('block', { id: 30, file_num: 0, blk_id: 0, data: Uint8Array.of(1), compressed: true }), /compressed file block/));
});

test('uses the page confirmation callback before overwriting a remote file', async () => {
  const sent = [];
  const decisions = [];
  const files = createFiles({
    send: (message) => sent.push(message),
    onConfirm: ({ path }) => { decisions.push(path); return false; },
  });
  const transfer = await files.upload(Uint8Array.of(4), { path: '/', name: 'remote.bin', id: 40 });
  await files.receive(response('digest', { id: 40, file_num: 0, file_size: 1, is_upload: false }));
  assert.deepEqual(decisions, ['/']);
  assert.equal(sent.at(-1).union.$case, 'file_action');
  assert.equal(sent.at(-1).union.file_action.union.$case, 'send_confirm');
  assert.equal(sent.at(-1).union.file_action.union.send_confirm.union.$case, 'skip');
  assert.equal(files.jobs().length, 0);
  assert.equal(transfer.id, 40);
});
