/*
 * Browser file-transfer state machine for an already-authorized MuMuDesk
 * session.  It speaks the message.proto FileAction/FileResponse union and
 * deliberately has no filesystem access.  A page supplies a File/Blob or
 * Uint8Array after an explicit picker action, and decides when a completed
 * download is saved after a user gesture.
 */

export const BLOCK_SIZE = 128 * 1024;
const MAX_BUFFERED = 512 * 1024;
const MAX_PATH = 4096;

function asBytes(value) {
  if (value instanceof Uint8Array) return value;
  if (value instanceof ArrayBuffer) return new Uint8Array(value);
  if (ArrayBuffer.isView(value)) return new Uint8Array(value.buffer, value.byteOffset, value.byteLength);
  return null;
}

function unionMessage(name, body) {
  return { union: { $case: 'file_action', file_action: { union: { $case: name, [name]: body } } } };
}

function responseMessage(name, body) {
  return { union: { $case: 'file_response', file_response: { union: { $case: name, [name]: body } } } };
}

function unionOf(message, name) {
  const u = message?.union;
  if (u?.$case === name) return u[name];
  if (message?.[name] != null) return message[name];
  if (u?.[name] != null) return u[name];
  return null;
}

function responseOf(message, name) {
  const response = unionOf(message, 'file_response') || message?.file_response;
  if (!response) return null;
  const u = response.union;
  if (u?.$case === name) return u[name];
  if (response[name] != null) return response[name];
  if (u?.[name] != null) return u[name];
  return null;
}

function normalPath(path, allowRoot = true) {
  if (typeof path !== 'string' || path.length > MAX_PATH || path.includes('\0')) {
    throw new TypeError('invalid transfer path');
  }
  const raw = path.replaceAll('\\', '/');
  if (raw === '' || raw === '.') return allowRoot ? '/' : (() => { throw new Error('empty transfer path'); })();
  if (raw === '/' && allowRoot) return '/';
  if (raw.startsWith('/') || /^[A-Za-z]:\//.test(raw) || raw.startsWith('//')) {
    throw new Error('absolute transfer paths are not allowed');
  }
  const parts = raw.split('/').filter(Boolean);
  if (!parts.length || parts.some((part) => part === '..' || part === '.')) {
    throw new Error('path traversal is not allowed');
  }
  return `/${parts.join('/')}`;
}

function fileName(path) {
  const p = String(path).replaceAll('\\', '/');
  const name = p.slice(p.lastIndexOf('/') + 1);
  if (!name || name === '.' || name === '..' || name.includes('\0')) throw new Error('invalid file name');
  return name;
}

function fileSize(file) {
  if (file && Number.isSafeInteger(file.size) && file.size >= 0) return file.size;
  const bytes = asBytes(file);
  if (bytes) return bytes.byteLength;
  throw new TypeError('a selected file with a finite size is required');
}

async function readBytes(file) {
  const direct = asBytes(file);
  if (direct) return direct.slice();
  if (file && typeof file.arrayBuffer === 'function') {
    const value = await file.arrayBuffer();
    const bytes = asBytes(value);
    if (bytes) return bytes.slice();
  }
  throw new TypeError('selected file is not readable');
}

function sleep(ms) {
  return new Promise((resolve) => setTimeout(resolve, ms));
}

async function waitForBuffer(buffered) {
  if (typeof buffered !== 'function') return;
  const until = Date.now() + 5000;
  while (Number(buffered()) > MAX_BUFFERED && Date.now() < until) await sleep(8);
  if (Number(buffered()) > MAX_BUFFERED) throw new Error('file transfer backpressure timeout');
}

/**
 * Create the browser file-transfer adapter.
 *
 * `send` is the already-authenticated transport function.  `notice` receives
 * user-facing errors and confirmation prompts.  `onDirectory` and
 * `onComplete` are optional UI callbacks.  `decompress` may be supplied for
 * compressed protocol blocks and must return Uint8Array or a Promise thereof.
 */
export function createFiles({ send, notice = () => {}, onDirectory = () => {}, onComplete = () => {},
  onProgress = () => {}, onConfirm, decompress, buffered = () => 0 } = {}) {
  if (typeof send !== 'function') throw new TypeError('send is required');
  const jobs = new Map();
  const completed = new Map();
  let nextId = 1;
  let closed = false;

  const tell = (text) => { try { notice(String(text)); } catch (_) {} };
  const emit = (name, body) => { if (closed) throw new Error('file transfer is closed'); send(unionMessage(name, body)); };
  const emitResponse = (name, body) => { if (closed) throw new Error('file transfer is closed'); send(responseMessage(name, body)); };
  const newId = () => { while (jobs.has(nextId)) nextId++; return nextId++; };
  const jobFor = (id, fileNum = 0) => {
    const job = jobs.get(Number(id));
    if (!job || job.fileNum !== Number(fileNum)) throw new Error('unknown file transfer job');
    return job;
  };

  const readDir = (path = '/', includeHidden = false) => {
    const safe = path === '/' ? '/' : normalPath(path);
    emit('read_dir', { path: safe, include_hidden: Boolean(includeHidden) });
    return safe;
  };

  const upload = async (file, { path = '/', name = file?.name, id = newId(), fileNum = 0, overwrite } = {}) => {
    if (closed) throw new Error('file transfer is closed');
    const bytes = await readBytes(file);
    const size = fileSize(file);
    if (jobs.has(id)) throw new Error('file transfer id is already in use');
    if (bytes.byteLength !== size) throw new Error('selected file changed while reading');
    const target = normalPath(path);
    const entryName = name || `upload-${id}`;
    if (typeof entryName !== 'string' || !entryName || entryName.includes('\0') || entryName.includes('/') || entryName.includes('\\') || entryName === '.' || entryName === '..') {
      throw new Error('file name must be a single safe path component');
    }
    const job = { id, fileNum, direction: 'upload', bytes, size, path: target,
      overwrite: overwrite === true ? true : overwrite === false ? false : null,
      block: 0, sent: 0, state: 'waiting_digest' };
    jobs.set(id, job);
    emit('receive', { id, path: target, files: [{ entry_type: 4, name: entryName, size, modified_time: 0 }],
      file_num: fileNum, total_size: size });
    return { id, fileNum, size, confirm: (allow) => confirm(id, fileNum, allow), cancel: () => cancel(id, fileNum) };
  };

  const download = ({ path, id = newId(), fileNum = 0, overwrite } = {}) => {
    const source = normalPath(path, false);
    if (jobs.has(id)) throw new Error('file transfer id is already in use');
    const job = { id, fileNum, direction: 'download', path: source, overwrite: overwrite === true ? true : overwrite === false ? false : null,
      chunks: [], expected: null, received: 0, block: 0, state: 'waiting_digest' };
    jobs.set(id, job);
    emit('send', { id, path: source, include_hidden: false, file_num: fileNum, file_type: 0 });
    return { id, fileNum, confirm: (allow) => confirm(id, fileNum, allow), cancel: () => cancel(id, fileNum),
      save: (options) => saveDownload(id, options) };
  };

  const confirm = async (id, fileNum, allow) => {
    const job = jobFor(id, fileNum);
    if (job.state !== 'waiting_confirm') throw new Error('transfer is not waiting for confirmation');
    const yes = allow === true;
    job.state = yes ? 'transferring' : 'skipped';
    emit('send_confirm', { id: job.id, file_num: job.fileNum,
      union: yes ? { $case: 'offset_blk', offset_blk: 0 } : { $case: 'skip', skip: true } });
    if (!yes) jobs.delete(job.id);
    if (yes && job.direction === 'upload') await sendUploadBlocks(job);
    return yes;
  };

  const cancel = (id, fileNum = 0) => {
    const job = jobFor(id, fileNum);
    emit('cancel', { id: job.id });
    jobs.delete(job.id);
  };

  const complete = (job) => {
    job.state = 'done';
    const bytes = job.direction === 'download' ? (() => {
      const out = new Uint8Array(job.received);
      let at = 0;
      for (const chunk of job.chunks) { out.set(chunk, at); at += chunk.length; }
      return out;
    })() : job.bytes;
    if (job.direction === 'download' && job.expected != null && bytes.length !== job.expected) {
      throw new Error('received file size does not match digest');
    }
    jobs.delete(job.id);
    if (job.direction === 'download') completed.set(job.id, { ...job, bytes: bytes.slice() });
    onComplete({ id: job.id, fileNum: job.fileNum, path: job.path, size: bytes.length, bytes, direction: job.direction });
    return bytes;
  };

  const sendUploadBlocks = async (job, offset = 0) => {
    if (job.direction !== 'upload' || job.state !== 'transferring') return;
    if (!Number.isInteger(offset) || offset < 0 || offset > job.bytes.length || offset % BLOCK_SIZE !== 0) {
      throw new Error('invalid transfer offset');
    }
    for (let at = offset, block = offset / BLOCK_SIZE; at < job.bytes.length; at += BLOCK_SIZE, block++) {
      await waitForBuffer(buffered);
      if (closed || job.state !== 'transferring') throw new Error('file transfer closed or cancelled');
      const data = job.bytes.slice(at, Math.min(at + BLOCK_SIZE, job.bytes.length));
      emitResponse('block', { id: job.id, file_num: job.fileNum, data, compressed: false, blk_id: block });
      job.sent = at + data.length;
      job.block = block + 1;
      onProgress({ id: job.id, fileNum: job.fileNum, sent: job.sent, total: job.size, direction: job.direction });
    }
  };

  const receive = async (message) => {
    if (closed || !message) return null;
    const dir = responseOf(message, 'dir');
    if (dir) { onDirectory(dir); return { type: 'dir', value: dir }; }
    const digest = responseOf(message, 'digest');
    if (digest) {
      const job = jobFor(digest.id, digest.file_num);
      job.expected = Number(digest.file_size);
      if (!Number.isSafeInteger(job.expected) || job.expected < 0) throw new Error('invalid declared file size');
      job.state = 'waiting_confirm';
      tell(`文件传输需要确认覆盖：${job.path}`);
      if (job.overwrite != null) {
        await confirm(job.id, job.fileNum, job.overwrite);
      } else if (typeof onConfirm === 'function') {
        const allow = await onConfirm({ id: job.id, fileNum: job.fileNum, path: job.path, direction: job.direction });
        await confirm(job.id, job.fileNum, allow === true);
      }
      return { type: 'digest', value: digest };
    }
    const block = responseOf(message, 'block');
    if (block) {
      const job = jobFor(block.id, block.file_num);
      if (job.direction !== 'download' || job.state !== 'transferring') throw new Error('unexpected file block');
      if (Number(block.blk_id) !== job.block) throw new Error('out-of-order or duplicate file block');
      let data = asBytes(block.data);
      if (!data) throw new Error('invalid file block');
      if (block.compressed) {
        if (typeof decompress !== 'function') throw new Error('compressed file block is unsupported');
        data = asBytes(await decompress(data));
        if (!data) throw new Error('decompressor returned invalid data');
      }
      if (data.length > BLOCK_SIZE || job.received + data.length > job.expected) throw new Error('file block exceeds declared size');
      job.chunks.push(data.slice()); job.received += data.length; job.block++;
      onProgress({ id: job.id, fileNum: job.fileNum, sent: job.received, total: job.expected, direction: job.direction });
      return { type: 'block', value: block };
    }
    const done = responseOf(message, 'done');
    if (done) {
      const job = jobs.get(Number(done.id));
      if (!job) throw new Error('unknown file transfer job');
      if (job.direction === 'download') return { type: 'done', bytes: complete(job) };
      job.state = 'done'; jobs.delete(job.id); onComplete({ id: job.id, fileNum: job.fileNum, path: job.path, size: job.size, bytes: job.bytes, direction: job.direction });
      return { type: 'done' };
    }
    const error = responseOf(message, 'error');
    if (error) {
      const job = jobs.get(Number(error.id));
      if (job) jobs.delete(job.id);
      tell(error.error || '文件传输失败');
      return { type: 'error', value: error };
    }
    return null;
  };

  const saveDownload = (id, { userGesture = false, filename, mime = 'application/octet-stream' } = {}) => {
    if (!userGesture) throw new Error('download save requires a user gesture');
    const job = completed.get(Number(id));
    if (!job) throw new Error('download is not complete');
    const blob = new Blob([job.bytes], { type: mime });
    if (typeof document !== 'undefined') {
      const a = document.createElement('a');
      a.href = URL.createObjectURL(blob);
      a.download = filename || fileName(job.path);
      a.click();
      setTimeout(() => URL.revokeObjectURL(a.href), 0);
    }
    completed.delete(Number(id));
    return blob;
  };

  return {
    start(peer = {}) { closed = false; return { peer, readDir }; },
    readDir,
    upload,
    download,
    confirm,
    cancel,
    receive,
    close() { for (const job of jobs.values()) { try { send(unionMessage('cancel', { id: job.id })); } catch (_) {} } jobs.clear(); closed = true; },
    jobs: () => [...jobs.values()].map(({ bytes, chunks, ...job }) => ({ ...job })),
  };
}

export { normalPath, responseOf, unionMessage, responseMessage };
