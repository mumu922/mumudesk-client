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
const MAX_DOWNLOAD = 256 * 1024 * 1024;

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

function validName(name) {
  return typeof name === 'string' && name.length > 0 && name.length <= 255
    && !/[\\/:*?"<>|\x00-\x1f]|[ .]$/.test(name)
    && !/^(?:con|prn|aux|nul|com[1-9¹²³]|lpt[1-9¹²³]|conin\$|conout\$) *(?:\.|$)/i.test(name);
}

function normalPath(path, allowRoot = true) {
  if (typeof path !== 'string' || path.length > MAX_PATH || path.includes('\0')) {
    throw new TypeError('invalid transfer path');
  }
  const raw = path.replaceAll('\\', '/');
  if (allowRoot && (raw === '/' || raw === '' || raw === '.')) return '/';
  const parts = raw.split('/');
  if (!parts.every(validName)) throw new Error('invalid relative transfer path');
  return `/${parts.join('/')}`;
}

function windowsFolder(path) {
  if (typeof path !== 'string' || path.length > MAX_PATH || !/^[a-z]:[\\/]/i.test(path)) {
    throw new Error('远端未返回有效的 Windows 用户目录');
  }
  return path.slice(0, 2) + normalPath(path.slice(3), false).replaceAll('/', '\\');
}

function declaredSize(value = 0) {
  const size = Number(value);
  if (!Number.isSafeInteger(size) || size < 0) throw new Error('invalid declared file size');
  if (size > MAX_DOWNLOAD) throw new Error('浏览器内存下载上限为 256 MiB');
  return size;
}

function fileSize(file) {
  if (file && Number.isSafeInteger(file.size) && file.size >= 0) return file.size;
  const bytes = asBytes(file);
  if (bytes) return bytes.byteLength;
  throw new TypeError('a selected file with a finite size is required');
}

async function readBlock(file, start, end) {
  const direct = asBytes(file);
  const data = direct ? direct.slice(start, end) : asBytes(await file.slice(start, end).arrayBuffer());
  if (!data || data.length !== end - start) throw new Error('selected file changed while reading');
  return data;
}

function sleep(ms) {
  return new Promise((resolve) => setTimeout(resolve, ms));
}

async function waitForBuffer(buffered, active) {
  const until = Date.now() + 5000;
  while (active() && Number(buffered()) > MAX_BUFFERED) {
    if (Date.now() >= until) throw new Error('file transfer backpressure timeout');
    await sleep(8);
  }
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
  let home = '';
  let closed = false;

  const emit = (name, body) => {
    if (closed) throw new Error('文件会话已关闭');
    send(unionMessage(name, body));
  };
  const emitResponse = (name, body) => {
    if (closed) throw new Error('文件会话已关闭');
    send(responseMessage(name, body));
  };
  const addJob = (job) => {
    if (closed) throw new Error('文件会话已关闭');
    if (!Number.isInteger(job.id) || job.id <= 0 || job.id > 0x7fffffff || job.fileNum !== 0) {
      throw new Error('文件任务参数无效');
    }
    if (jobs.has(job.id) || completed.has(job.id)) throw new Error('文件任务编号重复');
    nextId = Math.max(nextId, job.id + 1);
    jobs.set(job.id, job);
  };
  const active = (job) => !closed && jobs.get(job.id) === job;
  const cancel = (id, fileNum = 0) => {
    const job = jobs.get(id);
    if (!job || fileNum !== job.fileNum) return;
    jobs.delete(id);
    emit('cancel', { id });
  };
  const fail = (job, err) => {
    if (active(job)) {
      try { cancel(job.id); }
      catch (error) { notice('无法通知对端取消任务 ' + error.message); }
    }
    throw err;
  };
  const resolve = (relative) => {
    if (!home) throw new Error('等待被控端返回用户目录');
    const path = home + relative.replaceAll('/', '\\');
    if (path.length > MAX_PATH) throw new Error('文件路径过长');
    return path;
  };
  const readDir = (path = '/', includeHidden = false) => {
    const safe = normalPath(path);
    // On Windows an empty read_dir means the user's home. "/" lists drives.
    emit('read_dir', { path: safe === '/' ? '' : resolve(safe), include_hidden: Boolean(includeHidden) });
    return safe;
  };

  const upload = async (file, { path = '/', name = file?.name, id = nextId++, fileNum = 0, overwrite } = {}) => {
    const size = fileSize(file);
    if (!asBytes(file) && typeof file.slice !== 'function') throw new TypeError('请选择可读取的文件');
    const folder = normalPath(path);
    const filename = name ?? ('upload-' + id);
    if (!validName(filename)) throw new Error('文件名无效');
    const target = resolve((folder === '/' ? '' : folder) + '/' + filename);
    const modified = Number.isSafeInteger(file.lastModified) && file.lastModified > 0
      ? Math.floor(file.lastModified / 1000) : Math.floor(Date.now() / 1000);
    const job = { id, fileNum, direction: 'upload', file, size, path: target,
      overwrite, sent: 0, state: 'waiting_digest', queue: Promise.resolve() };
    addJob(job);
    try {
      // The Windows single-file form places the full destination in path.
      emit('receive', { id, path: target, files: [{ entry_type: 4, name: '', size, modified_time: modified }],
        file_num: fileNum, total_size: size });
      emitResponse('digest', { id, file_num: fileNum, file_size: size, last_modified: modified, is_resume: false });
    } catch (error) { fail(job, error); }
    return { id, fileNum, size, confirm: (allow) => confirm(id, fileNum, allow), cancel: () => cancel(id, fileNum) };
  };

  const download = ({ path, id = nextId++, fileNum = 0 } = {}) => {
    const source = resolve(normalPath(path, false));
    const job = { id, fileNum, direction: 'download', path: source,
      chunks: [], expected: null, received: 0, block: 0, state: 'waiting_list', queue: Promise.resolve() };
    addJob(job);
    try { emit('send', { id, path: source, include_hidden: false, file_num: fileNum, file_type: 0 }); }
    catch (error) { fail(job, error); }
    return { id, fileNum, confirm: (allow) => confirm(id, fileNum, allow), cancel: () => cancel(id, fileNum),
      save: (options) => saveDownload(id, options) };
  };

  const sendUploadBlocks = async (job) => {
    job.state = 'transferring';
    const stillSending = () => active(job) && job.state === 'transferring';
    for (let at = 0; at < job.size; at += BLOCK_SIZE) {
      await waitForBuffer(buffered, stillSending);
      if (!stillSending()) return;
      const data = await readBlock(job.file, at, Math.min(at + BLOCK_SIZE, job.size));
      if (!stillSending()) return;
      emitResponse('block', { id: job.id, file_num: 0, data, compressed: false, blk_id: at / BLOCK_SIZE });
      job.sent = at + data.length;
      onProgress({ id: job.id, fileNum: 0, sent: job.sent, total: job.size, direction: job.direction });
    }
    if (!stillSending()) return;
    emitResponse('block', { id: job.id, file_num: 0, data: new Uint8Array(), compressed: false });
    if (!stillSending()) return;
    job.state = 'waiting_ack';
    emitResponse('done', { id: job.id, file_num: 1 });
  };

  const sendConfirm = (id, allow) => emit('send_confirm', { id, file_num: 0,
    union: allow ? { $case: 'offset_blk', offset_blk: 0 } : { $case: 'skip', skip: true } });

  const confirm = async (id, fileNum, allow) => {
    const job = jobs.get(id);
    if (!job || job.fileNum !== fileNum || job.state !== 'waiting_confirm') {
      throw new Error('没有待确认的覆盖请求');
    }
    try {
      sendConfirm(job.id, allow === true);
      if (allow !== true) {
        cancel(id);
        notice('已跳过覆盖文件');
        return false;
      }
      await sendUploadBlocks(job);
      return true;
    } catch (error) { fail(job, error); }
  };

  const receiveUpload = async (job, type, value) => {
    if (job.state !== 'waiting_digest' || Number(value.file_num ?? 0) !== 0) throw new Error('上传回执顺序错误');
    if (type === 'send_confirm') {
      if (unionOf(value, 'skip') === true) {
        cancel(job.id);
        notice('被控端跳过了该文件');
      } else if (unionOf(value, 'offset_blk') === 0) {
        await sendUploadBlocks(job);
      } else throw new Error('不支持从指定偏移量上传');
    } else if (type === 'digest' && value.is_upload === true) {
      job.state = 'waiting_confirm';
      notice('需要确认覆盖远端文件 ' + job.path);
      if (typeof job.overwrite === 'boolean') await confirm(job.id, 0, job.overwrite);
      else if (typeof onConfirm === 'function') {
        const allow = await onConfirm({ id: job.id, fileNum: 0, path: job.path, direction: job.direction });
        if (active(job)) await confirm(job.id, 0, allow);
      }
    } else throw new Error('上传回执类型错误');
  };

  const receiveDownload = async (job, type, value) => {
    if (type === 'dir' && job.state === 'waiting_list') {
      const entry = value.entries?.[0];
      if (value.entries?.length !== 1 || Number(entry?.entry_type) !== 4 || (entry.name ?? '') !== ''
        || value.path !== job.path) throw new Error('请仅选择单个普通文件');
      job.expected = declaredSize(entry.size);
      job.state = 'waiting_digest';
      return;
    }
    if (Number(value.file_num ?? 0) !== 0) throw new Error('下载文件编号错误');
    if (type === 'digest' && job.state === 'waiting_digest' && !value.is_upload) {
      if (declaredSize(value.file_size) !== job.expected) throw new Error('远端文件大小已变化');
      job.state = 'transferring';
      // The browser only buffers bytes. A local save still needs a separate user gesture.
      sendConfirm(job.id, true);
      return;
    }
    if (type !== 'block' || job.state !== 'transferring') throw new Error('下载数据顺序错误');
    // The Windows CM does not set blk_id. An ordered transport supplies sequencing.
    const index = Number(value.blk_id ?? 0);
    if (index !== 0 && index !== job.block) throw new Error('文件块编号错误');
    let data = asBytes(value.data ?? new Uint8Array());
    if (!data || data.length > BLOCK_SIZE) throw new Error('远端文件块无效');
    if (value.compressed) {
      if (typeof decompress !== 'function') throw new Error('无法解压远端文件，请检查 zstd 支持');
      data = asBytes(await decompress(data, BLOCK_SIZE));
      if (!active(job)) return;
      if (!data?.length) throw new Error('远端文件块解压失败');
    }
    if (data.length === 0) {
      if (job.received !== job.expected) throw new Error('文件接收不完整');
      job.state = 'waiting_ack';
      return;
    }
    if (data.length > BLOCK_SIZE || job.received + data.length > job.expected) throw new Error('文件块超出声明大小');
    job.chunks.push(data.slice());
    job.received += data.length;
    job.block++;
    onProgress({ id: job.id, fileNum: 0, sent: job.received, total: job.expected, direction: job.direction });
  };

  const complete = (job, done) => {
    if (job.state !== 'waiting_ack' || Number(done.file_num) !== 1) throw new Error('文件未完整传输，结束回执无效');
    let bytes;
    if (job.direction === 'download') {
      bytes = new Uint8Array(job.received);
      let at = 0;
      for (const chunk of job.chunks) { bytes.set(chunk, at); at += chunk.length; }
      completed.set(job.id, { path: job.path, bytes });
    } else bytes = asBytes(job.file) ?? undefined;
    jobs.delete(job.id);
    onComplete({ id: job.id, fileNum: 0, path: job.path, size: job.size ?? job.received, bytes, direction: job.direction });
    return job.direction === 'download' ? { type: 'done', bytes } : { type: 'done' };
  };

  const receive = async (message) => {
    if (closed || !message) return null;
    const action = unionOf(unionOf(message, 'file_action'), 'send_confirm');
    const type = action ? 'send_confirm' : ['dir', 'digest', 'block', 'done', 'error'].find((key) => responseOf(message, key));
    if (!type) return null;
    const value = action || responseOf(message, type);
    const id = Number(value.id ?? 0);
    if (type === 'error') {
      jobs.delete(id);
      notice(value.error || '文件传输失败');
      return { type, value };
    }
    if (type === 'dir' && id === 0) {
      const path = windowsFolder(value.path);
      if (!home) home = path;
      if (path !== home && !path.startsWith(home + '\\')) throw new Error('远端目录超出了用户目录');
      const dir = { ...value, entries: (value.entries ?? []).filter((entry) => validName(entry?.name)),
        relativePath: path === home ? '/' : path.slice(home.length + 1).replaceAll('\\', '/') };
      onDirectory(dir);
      return { type, value: dir };
    }
    const job = jobs.get(id);
    if (!job) return null; // The peer may have sent a final block before seeing cancel.
    const process = async () => {
      if (!active(job)) return null;
      try {
        if (type === 'done') return complete(job, value);
        if (job.direction === 'upload') await receiveUpload(job, type, value);
        else await receiveDownload(job, type, value);
        return { type, value };
      } catch (error) { fail(job, error); }
    };
    // DataChannel callbacks do not await async confirmation or decompression.
    // Keep every response for a job in protocol order.
    job.queue = job.queue.then(process, process);
    return job.queue;
  };

  const saveDownload = (id, { userGesture = false, filename, mime = 'application/octet-stream' } = {}) => {
    if (!userGesture) throw new Error('download save requires a user gesture');
    const job = completed.get(Number(id));
    if (!job) throw new Error('download is not complete');
    const name = filename ?? job.path.split('\\').at(-1);
    if (!validName(name)) throw new Error('下载文件名无效');
    const blob = new Blob([job.bytes], { type: mime });
    if (typeof document !== 'undefined') {
      const a = document.createElement('a');
      a.href = URL.createObjectURL(blob);
      a.download = name;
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
    close() {
      for (const job of jobs.values()) {
        try { cancel(job.id); }
        catch (error) { notice('文件会话关闭，无法通知对端 ' + error.message); }
      }
      completed.clear();
      home = '';
      closed = true;
    },
    jobs: () => [...jobs.values()].map(({ file, chunks, queue, ...job }) => ({ ...job })),
  };
}

export { normalPath, responseOf, unionMessage, responseMessage };
