import test from 'node:test';
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import zlib from 'node:zlib';
import { BLOCK_SIZE, createFiles, normalPath, unionMessage, responseMessage as response } from '../src/files.js';

const home = 'C:\\Users\\Demo';
const hash = (bytes) => createHash('sha256').update(bytes).digest('hex');
const confirm = (id) => unionMessage('send_confirm', { id, union: { $case: 'offset_blk', offset_blk: 0 } });
const done = (id) => response('done', { id, file_num: 1 });
const block = (id, data, extra) => response('block', { id, data, ...extra });
const listing = (id, size) => response('dir', { id, path: home + '\\sample.bin', entries: [{ entry_type: 4, size }] });

async function session(options = {}) {
  const sent = [];
  const completed = [];
  const files = createFiles({
    send: ({ union }) => sent.push(union[union.$case].union),
    onComplete: (result) => completed.push(result),
    ...options,
  });
  files.readDir('/');
  assert.equal(sent.shift().read_dir.path, '');
  await files.receive(response('dir', { path: home }));
  return { files, sent, completed };
}

test('Windows user home is required and untrusted names cannot redirect a transfer', async () => {
  const files = createFiles({ send: () => assert.fail('unexpected transfer') });
  assert.throws(() => files.download({ path: 'file.txt' }), /用户目录/);
  await assert.rejects(files.receive(response('dir', { path: '\\\\host\\share' })), /用户目录/);
  assert.equal(normalPath('/'), '/');
  assert.equal(normalPath('folder\\文件.txt'), '/folder/文件.txt');
  for (const name of ['../secret', 'C:/secret', '/secret', 'sub/.. /x', 'a:stream', 'aux.txt', 'lpt1', 'a.']) {
    assert.throws(() => normalPath(name));
  }
  const { files: ready, sent } = await session();
  await assert.rejects(ready.upload(new Uint8Array(), { name: '../secret' }));
  ready.readDir('folder');
  assert.equal(sent[0].read_dir.path, home + '\\folder');
  const dir = await ready.receive(response('dir', {
    path: home + '\\folder', entries: [{ name: '../outside' }, { name: 'ok.txt', entry_type: 4 }],
  }));
  assert.equal(dir.value.relativePath, 'folder');
  assert.deepEqual(dir.value.entries.map((e) => e.name), ['ok.txt']);
});

test('upload sends digest first, streams 128 KiB blocks, then waits for the Windows publish receipt', async () => {
  const { files, sent, completed } = await session();
  const bytes = new Uint8Array(BLOCK_SIZE + 3).fill(7);
  const blob = new Blob([bytes]);
  blob.arrayBuffer = () => assert.fail('must slice Blob before reading');
  const { id } = await files.upload(blob, { path: 'drop', name: 'sample.bin' });
  assert.deepEqual(sent.map((m) => m.$case), ['receive', 'digest']);
  assert.equal(sent[0].receive.path, home + '\\drop\\sample.bin');
  assert.equal(sent[0].receive.files[0].name, '');
  assert.equal(sent[1].digest.file_size, bytes.length);
  await files.receive(confirm(id));
  assert.deepEqual(sent.slice(2).map((m) => m.$case), ['block', 'block', 'block', 'done']);
  const parts = sent.slice(2, -1).map((m) => m.block.data);
  assert.deepEqual(parts.map((data) => data.length), [BLOCK_SIZE, 3, 0]);
  assert.equal(hash(Buffer.concat(parts)), hash(bytes));
  assert.equal(sent.at(-1).done.file_num, 1);
  assert.equal(completed.length, 0);
  await files.receive(done(id));
  assert.equal(completed[0].size, bytes.length);
});

test('empty files require EOF and completion in both directions', async () => {
  const { files, sent, completed } = await session();
  const upload = await files.upload(new Blob(), { name: 'empty.bin' });
  await files.receive(confirm(upload.id));
  assert.equal(sent.at(-2).block.data.length, 0);
  await files.receive(done(upload.id));
  const { id, save } = files.download({ path: 'sample.bin' });
  await files.receive(listing(id, 0));
  await files.receive(response('digest', { id }));
  await files.receive(block(id));
  await files.receive(done(id));
  assert.deepEqual(completed.map((job) => job.size), [0, 0]);
  assert.equal(save({ userGesture: true }).size, 0);
});

test('same-name upload only proceeds after explicit approval and allows rejection', async () => {
  const { files, sent, completed } = await session();
  for (const allow of [false, true]) {
    const transfer = await files.upload(Uint8Array.of(1), { name: 'sample.bin' });
    await files.receive(response('digest', { id: transfer.id, file_size: 4, is_upload: true }));
    assert.equal(sent.at(-1).$case, 'digest');
    await transfer.confirm(allow);
    const reply = sent.filter((m) => m.send_confirm).at(-1).send_confirm;
    assert.equal(reply.union.$case, allow ? 'offset_blk' : 'skip');
    assert.equal(sent.at(-1).$case, allow ? 'done' : 'cancel');
    await files.receive(done(transfer.id));
  }
  assert.equal(completed.length, 1);
  assert.equal(completed[0].size, 1);
});

test('download queues zstd blocks with omitted block IDs, validates size and needs a gesture to save', async () => {
  const { files, sent, completed } = await session({
    decompress: async (data, limit) => {
      await new Promise((resolve) => setImmediate(resolve));
      return zlib.zstdDecompressSync(data, { maxOutputLength: limit });
    },
  });
  const bytes = new Uint8Array(BLOCK_SIZE + 3).fill(5);
  const transfer = files.download({ path: 'sample.bin' });
  const { id } = transfer;
  assert.equal(sent[0].send.path, home + '\\sample.bin');
  await files.receive(listing(id, bytes.length));
  await files.receive(response('digest', { id, file_size: bytes.length }));
  assert.deepEqual(sent[1].send_confirm.union, { $case: 'offset_blk', offset_blk: 0 });
  await Promise.all([
    files.receive(block(id, zlib.zstdCompressSync(bytes.slice(0, BLOCK_SIZE)), { compressed: true })),
    files.receive(block(id, bytes.slice(BLOCK_SIZE), { blk_id: 0 })),
    files.receive(block(id)),
    files.receive(done(id)),
  ]);
  assert.equal(hash(completed[0].bytes), hash(bytes));
  assert.throws(() => transfer.save(), /gesture/);
  assert.throws(() => transfer.save({ userGesture: true, filename: '../bad' }));
  const saved = transfer.save({ userGesture: true });
  assert.equal(hash(Buffer.from(await saved.arrayBuffer())), hash(bytes));
  assert.throws(() => transfer.save({ userGesture: true }), /not complete/);
});

test('invalid completion, out-of-order block and peer write error never mark a job complete', async () => {
  const { files, completed } = await session();
  const { id } = await files.upload(Uint8Array.of(1), { name: 'upload.bin' });
  await assert.rejects(files.receive(done(id)), /回执/);
  const second = await files.upload(Uint8Array.of(2), { name: 'upload.bin' });
  await files.receive(confirm(second.id));
  await files.receive(response('error', { id: second.id, error: 'write failed' }));
  await files.receive(done(second.id));
  for (const invalid of [(n) => block(n, Uint8Array.of(1), { blk_id: 4 }),
    (n) => block(n, Uint8Array.of(1), { compressed: true }), (n) => block(n), done]) {
    const transfer = files.download({ path: 'sample.bin' });
    await files.receive(listing(transfer.id, 1));
    await files.receive(response('digest', { id: transfer.id, file_size: 1 }));
    await assert.rejects(files.receive(invalid(transfer.id)));
    assert.throws(() => transfer.save({ userGesture: true }), /not complete/);
  }
  assert.deepEqual(files.jobs(), []);
  assert.deepEqual(completed, []);
});

test('cancellation during progress stops the upload and closing discards unsaved bytes', async () => {
  const { files, sent, completed } = await session({ onProgress: ({ id }) => files.cancel(id) });
  const upload = await files.upload(new Uint8Array(BLOCK_SIZE * 2), { name: 'cancel.bin' });
  await files.receive(confirm(upload.id));
  assert.deepEqual(sent.map((m) => m.$case), ['receive', 'digest', 'block', 'cancel']);
  assert.equal(completed.length, 0);
  const { id, save } = files.download({ path: 'sample.bin' });
  await files.receive(listing(id, 0));
  await files.receive(response('digest', { id }));
  await files.receive(block(id));
  await files.receive(done(id));
  files.close();
  assert.throws(() => save({ userGesture: true }), /not complete/);
});
