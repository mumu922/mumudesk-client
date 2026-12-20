import { createFiles } from './files.js';
import { decompress } from './zstd.js';

const sizeText = (n) => n < 1024 ? n + ' B' : n < 1048576
  ? (n / 1024).toFixed(1) + ' KiB' : (n / 1048576).toFixed(1) + ' MiB';

export function createFilePanel({ openSession, notice = () => {} }) {
  const element = document.createElement('dialog');
  element.className = 'file-panel';
  element.setAttribute('aria-label', '文件传输');
  element.innerHTML = `
    <header><b><span aria-hidden="true">ฅ^•ﻌ•^ฅ</span> 文件传输</b><button class="end">关闭</button></header>
    <p class="message" role="status"></p>
    <fieldset hidden>
      <nav><button class="up">上一级</button><bdi class="path"></bdi><button class="refresh">刷新</button></nav>
      <div class="entries" aria-label="被控端文件"></div>
      <div class="drops">
        <button class="pick"><b>↑ 选择文件发送</b><small>或拖入本机文件</small></button>
        <div class="target"><b>↓ 接收到本机</b><small>点击或拖入上方文件</small></div>
      </div>
      <input type="file" hidden>
    </fieldset>
    <section hidden>
      <div class="job"><bdi></bdi><button class="cancel">取消</button><button class="save" hidden>保存到本机</button></div>
      <progress aria-label="传输进度"></progress>
      <div class="overwrite" hidden><span>远端已有同名文件，是否覆盖？</span><button class="skip">跳过</button><button class="replace">覆盖</button></div>
    </section>
    <small>每次传一个文件，单次下载最多 256 MiB。关闭会取消传输并清除未保存的文件。</small>`;
  const find = selector => element.querySelector(selector);
  const browser = find('fieldset'), entries = find('.entries'), picker = find('input');
  const job = find('section'), progress = find('progress'), overwrite = find('.overwrite');
  const tell = text => { find('.message').textContent = text; };
  let current;

  function close() {
    const ctx = current;
    current = null;
    if (element.open) element.close();
    entries.replaceChildren();
    picker.value = '';
    find('.path').textContent = find('.job bdi').textContent = '';
    browser.hidden = job.hidden = overwrite.hidden = true;
    ctx?.offState?.();
    ctx?.offMessage?.();
    ctx?.files?.close();
    ctx?.decide?.(false);
    ctx?.session?.close();
  }

  function fail(ctx, error) {
    if (current !== ctx) return;
    close();
    notice('文件会话已结束 · ' + (error?.message || error || '连接已断开'));
  }

  function browse(ctx, path) {
    browser.disabled = true;
    ctx.requested = path;
    tell('正在读取被控端目录…');
    try { ctx.files.readDir(path); }
    catch (error) { fail(ctx, error); }
  }

  function showDirectory(ctx, dir) {
    if (current !== ctx || !ctx.requested || dir.relativePath !== ctx.requested) return;
    ctx.requested = null;
    ctx.path = dir.relativePath;
    find('.path').textContent = '被控端 · ' + dir.path;
    find('.up').disabled = ctx.path === '/';
    const items = dir.entries.filter(e => e.entry_type === 4 || !e.entry_type);
    const rows = document.createDocumentFragment();
    for (const entry of items) {
      const file = entry.entry_type === 4;
      const path = (ctx.path === '/' ? '' : ctx.path + '/') + entry.name;
      const row = document.createElement('button');
      const label = document.createElement('bdi'), action = document.createElement('span');
      label.textContent = entry.name;
      action.textContent = file ? sizeText(entry.size ?? 0) + '  ↓ 下载' : '打开  ›';
      row.append(label, action);
      row.onclick = () => file ? transfer(ctx, { path, name: entry.name }) : browse(ctx, path);
      if (file) {
        row.draggable = true;
        row.ondragstart = event => {
          ctx.drag = { path, name: entry.name };
          event.dataTransfer.setData('application/x-mumudesk-file', 'file');
          event.dataTransfer.effectAllowed = 'copy';
        };
        row.ondragend = () => { ctx.drag = null; };
      }
      rows.append(row);
    }
    entries.replaceChildren(items.length ? rows : '这里还没有可传输的文件');
    entries.scrollTop = 0;
    browser.hidden = browser.disabled = false;
    tell(ctx.receipt || '文件会话已授权 · 请选择要传输的文件');
    ctx.receipt = '';
  }

  function resetJob(ctx, text) {
    ctx.transfer = null;
    ctx.decide?.(false);
    ctx.decide = null;
    job.hidden = overwrite.hidden = true;
    browser.disabled = false;
    tell(text);
  }

  async function transfer(ctx, { file, path, name }) {
    if (!ctx || ctx !== current || browser.disabled || browser.hidden) return;
    browser.disabled = true;
    job.hidden = false;
    find('.cancel').hidden = false;
    find('.save').hidden = true;
    progress.removeAttribute('value');
    find('.job bdi').textContent = (file ? '发送 · ' : '接收 · ') + name;
    tell(file ? '正在确认目标文件…' : '正在请求文件…');
    try {
      ctx.transfer = file ? await ctx.files.upload(file, { path: ctx.path }) : ctx.files.download({ path });
    } catch (error) {
      if (current === ctx) resetJob(ctx, error.message);
    }
  }

  function authorized(ctx) {
    if (ctx.files) return;
    const { session } = ctx;
    ctx.files = createFiles({
      send: message => session.send(message),
      buffered: () => session.buffered?.() || 0,
      decompress,
      notice: text => { if (current === ctx) tell(text); },
      onDirectory: dir => showDirectory(ctx, dir),
      onConfirm: () => new Promise(resolve => {
        ctx.decide = resolve;
        overwrite.hidden = false;
        find('.skip').focus();
      }),
      onProgress: ({ sent, total, direction }) => {
        progress.max = total;
        progress.value = sent;
        tell(sizeText(sent) + ' / ' + sizeText(total) + (sent === total
          ? direction === 'upload' ? ' · 等待对端写入回执' : ' · 等待结束回执' : ''));
      },
      onComplete: ({ direction, size }) => {
        if (direction === 'upload') {
          ctx.receipt = '被控端已确认写入 · ' + sizeText(size);
          resetJob(ctx, ctx.receipt);
          browse(ctx, ctx.path);
        } else {
          progress.max = progress.value = 1;
          find('.cancel').hidden = true;
          find('.save').hidden = false;
          tell('已接收 ' + sizeText(size) + ' · 请点击保存');
        }
      },
    });
    browse(ctx, '/');
  }

  async function receive(ctx, message) {
    if (ctx !== current) return;
    const u = message?.union, login = u?.login_response?.union, misc = u?.misc?.union;
    if (misc?.permission_info?.permission === 4 && !misc.permission_info.enabled) {
      return fail(ctx, '被控端未授予或已撤销文件权限');
    }
    if (misc?.$case === 'close_reason') return fail(ctx, misc.close_reason);
    if (login?.error === 'No Password Access') return tell('请在被控端再次点击普通“接受”');
    if (login?.error) return fail(ctx, login.error);
    if (login?.peer_info) return authorized(ctx);
    if (!ctx.files || (!u?.file_response && !u?.file_action)) return;
    const result = await ctx.files.receive(message);
    if (ctx !== current) return;
    if (result?.type === 'error') {
      if (ctx.requested || result.value.id === ctx.transfer?.id) fail(ctx, result.value.error || '文件传输失败');
    } else if (['digest', 'send_confirm'].includes(result?.type) && result.value.id === ctx.transfer?.id
      && !ctx.files.jobs().length && find('.save').hidden) resetJob(ctx, '已跳过文件');
  }

  async function open() {
    if (current) return;
    const ctx = current = {};
    try {
      document.exitPointerLock?.();
      element.showModal();
      tell('申请独立文件会话 · 需要被控端第二次普通“接受”');
      const session = await openSession();
      if (current !== ctx) return session.close();
      ctx.session = session;
      ctx.offState = session.onState(({ state, detail }) => {
        if (current !== ctx) return;
        if (['failed', 'closed', 'revoked', 'rejected'].includes(state)) return fail(ctx, detail);
        if (state === 'approval') tell('请在被控端再次点击普通“接受”');
      });
      ctx.offMessage = session.addMessageListener(message => {
        receive(ctx, message).catch(error => fail(ctx, error));
      });
      await session.start({});
    } catch (error) { fail(ctx, error); }
  }

  find('.end').onclick = close;
  element.oncancel = event => { event.preventDefault(); close(); };
  element.onclose = () => { if (!element.open && current) close(); };
  find('.refresh').onclick = () => browse(current, current.path);
  find('.up').onclick = () => browse(current, current.path.split('/').slice(0, -1).join('/') || '/');
  find('.pick').onclick = () => picker.click();
  picker.onchange = () => {
    const file = picker.files[0];
    picker.value = '';
    if (file) transfer(current, { file, name: file.name });
  };
  element.ondragover = event => event.preventDefault();
  element.ondrop = event => {
    event.preventDefault();
    if (!current || browser.disabled || browser.hidden) return;
    if (current.drag && event.target.closest('.target')) return transfer(current, current.drag);
    if (!event.dataTransfer.files.length) return;
    if (!event.target.closest('.pick')) return tell('请将本机文件拖到“选择文件发送”区域');
    if (event.dataTransfer.items[0]?.webkitGetAsEntry?.()?.isDirectory) return tell('请选择单个文件');
    if (event.dataTransfer.files.length === 1) {
      const file = event.dataTransfer.files[0];
      transfer(current, { file, name: file.name });
    } else tell('请每次拖入一个文件');
  };
  find('.cancel').onclick = () => {
    const ctx = current;
    try { ctx.transfer?.cancel(); resetJob(ctx, '已取消传输'); }
    catch (error) { fail(ctx, error); }
  };
  find('.save').onclick = () => {
    try { current.transfer.save({ userGesture: true }); resetJob(current, '已请求浏览器保存，请查看下载记录'); }
    catch (error) { tell(error.message); }
  };
  for (const allow of [false, true]) find(allow ? '.replace' : '.skip').onclick = () => {
    overwrite.hidden = true;
    current.decide?.(allow);
    current.decide = null;
  };
  return { element, open, close };
}
