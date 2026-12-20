import { createVideo } from './video.js';
import { attachInput } from './input.js';
import { createFiles } from './files.js';
import { createClipboard } from './clipboard.js';
import { createWebGatewayConnect } from './gateway.js';

const root = document.getElementById('remote-app');
const sessionToken = (() => { try { return localStorage.getItem('mumudesk_console_token') || ''; } catch (_) { return ''; } })();
if (!sessionToken) {
  location.replace('/login?next=/remote/');
  throw new Error('登录后才能使用远程桌面');
}
const h = (tag, props = {}, ...children) => {
  const el = document.createElement(tag);
  for (const [key, value] of Object.entries(props)) {
    if (value == null) continue;
    if (key === 'class') el.className = value;
    else if (key.startsWith('on')) el.addEventListener(key.slice(2).toLowerCase(), value);
    else el.setAttribute(key, String(value));
  }
  children.flat().forEach((child) => el.append(child instanceof Node ? child : document.createTextNode(String(child))));
  return el;
};

const shell = h('div', { class: 'remote-shell' });
const top = h('header', { class: 'remote-top' }, h('span', { class: 'cat' }, '🐾'), h('div', { class: 'brand' }, '沐木远控', h('small', {}, 'Web 远程桌面')),
  h('span', { class: 'top-spacer' }), h('span', { class: 'route-pill', id: 'route-pill' }, '连接方式：未连接'));
const surface = h('section', { class: 'surface-wrap', tabindex: '0', 'aria-label': '远程桌面画布' });
const canvas = h('canvas', { width: '1280', height: '720' });
const video = h('video', { playsinline: '', muted: '' });
const empty = h('div', { class: 'surface-empty', id: 'surface-empty' }, h('strong', {}, '输入设备 ID 开始连接'), h('span', {}, '浏览器端优先走 WebRTC，失败时由 WSS 网关兜底。当前没有伪造连接状态。'));
const keyboard = h('input', { type: 'text', tabindex: '0', 'aria-label': '远程键盘输入', style: 'position:absolute;opacity:0;pointer-events:none;' });
const toolbar = h('div', { class: 'toolbar' });
const modeBtn = h('button', { class: 'tool', type: 'button' }, '适应窗口');
const relativeBtn = h('button', { class: 'tool', type: 'button' }, '相对鼠标');
const ctrlAltDel = h('button', { class: 'tool', type: 'button' }, 'Ctrl+Alt+Del');
const fileButton = h('button', { class: 'tool', type: 'button' }, '发送文件');
const pasteButton = h('button', { class: 'tool', type: 'button' }, '粘贴到远端');
const copyRemoteButton = h('button', { class: 'tool', type: 'button', disabled: 'true' }, '复制远端文本');
const disconnect = h('button', { class: 'tool', type: 'button', disabled: 'true' }, '断开');
const fileInput = h('input', { type: 'file', hidden: 'true', 'aria-label': '选择要发送的文件' });
toolbar.append(modeBtn, relativeBtn, ctrlAltDel, fileButton, pasteButton, copyRemoteButton, disconnect);
surface.append(canvas, video, empty, keyboard, toolbar);
surface.append(fileInput);

const idInput = h('input', { id: 'device-id', inputmode: 'numeric', autocomplete: 'off', placeholder: '输入设备 ID' });
const passwordInput = h('input', { id: 'device-password', type: 'password', autocomplete: 'off', placeholder: '设备密码（仅本次使用）' });
const connect = h('button', { class: 'primary', type: 'button' }, '连接');
const reconnect = h('button', { class: 'secondary', type: 'button', disabled: 'true' }, '重连');
const status = h('div', { class: 'status', 'data-state': 'idle' }, h('span', { class: 'status-dot' }), h('span', { id: 'status-text' }, '未连接'));
const notice = h('div', { class: 'notice', id: 'notice' }, '登录后才能使用远程桌面。请由控制台注入一次性票据。');
const metrics = h('div', { class: 'metric' }, h('div', {}, h('b', { id: 'fps' }, '—'), h('span', {}, 'FPS')), h('div', {}, h('b', { id: 'latency' }, '—'), h('span', {}, '延迟')));
const connectCard = h('section', { class: 'card' }, h('h2', {}, '连接设备'), h('div', { class: 'field' }, idInput), h('div', { class: 'field', style: 'margin-top:8px' }, passwordInput, connect, reconnect), h('p', {}, '设备密码只在浏览器内存中参与一次性鉴权，连接后立即清除。'), status, notice, metrics);
const infoCard = h('section', { class: 'card' }, h('h2', {}, '连接信息'), h('p', { id: 'connection-info' }, '路径：—\n中转：—\n目录版本：—'));
const side = h('aside', { class: 'side' }, connectCard, infoCard);
shell.append(top, h('div', { class: 'remote-main' }, surface, side));
root.replaceChildren(shell);

const initialDeviceId = new URLSearchParams(location.search).get('device_id')?.trim() || '';
if (initialDeviceId) idInput.value = initialDeviceId;

let transport = null;
let decoder = null;
let input = null;
let modeFit = true;
let route = 'unknown';
let frameCount = 0;
let firstFrameAt = 0;
let files = null;
let clipboard = null;
let removeMessageListener = null;
let remoteClipboardText = '';
let authorized = false;
let lastDeviceId = '';

function setStatus(state, text) { status.dataset.state = state; document.getElementById('status-text').textContent = text; }
function tell(text) { notice.textContent = text; }
function sendMisc(message) { transport?.send?.({ misc: { union: message } }); }
function sendControlKey(controlKey) {
  transport?.send?.({ union: { $case: 'key_event', key_event: {
    down: true, press: false, control_key: controlKey, modifiers: [], mode: 0,
  } } });
}
function updateRoute(value) {
  route = value || 'unknown';
  document.getElementById('route-pill').textContent = `连接方式：${route === 'direct' ? '打洞直连' : route === 'relay' ? 'WSS 中转' : '未知'}`;
  const relay = transport?.relay || '未返回';
  const revision = transport?.directory_revision || '未返回';
  document.getElementById('connection-info').textContent = `路径：${route === 'direct' ? '打洞直连' : route === 'relay' ? '中转' : '未知'}\n中转：${route === 'relay' ? relay : '—'}\n目录版本：${revision}`;
}
function markAuthorized() {
  if (authorized) return;
  authorized = true;
  input?.setEnabled?.(true);
  surface.classList.add('is-video'); empty.hidden = true;
  disconnect.disabled = false; setStatus('connected', '已连接'); tell('已收到真实首帧，远端会话已授权。');
  Promise.resolve(files?.readDir?.('/')).catch((error) => tell(`读取远端文件夹失败：${error?.message || error}`));
}
function clean() {
  removeMessageListener?.(); removeMessageListener = null;
  files?.close?.(); files = null;
  clipboard?.close?.(); clipboard = null;
  remoteClipboardText = ''; copyRemoteButton.disabled = true;
  authorized = false;
  input?.dispose?.(); input = null; decoder?.close?.(); decoder = null; transport?.close?.(); transport = null;
  disconnect.disabled = true; surface.classList.remove('is-video'); empty.hidden = false; setStatus('idle', '未连接'); updateRoute('unknown');
  reconnect.disabled = !lastDeviceId;
}

modeBtn.addEventListener('click', () => {
  modeFit = !modeFit;
  modeBtn.textContent = modeFit ? '适应窗口' : '原始尺寸';
  canvas.style.objectFit = modeFit ? 'contain' : 'none'; video.style.objectFit = modeFit ? 'contain' : 'none';
  input?.setDisplay?.({ width: canvas.width, height: canvas.height, fit: modeFit });
});
ctrlAltDel.addEventListener('click', () => sendControlKey(100));
relativeBtn.addEventListener('click', async () => { const on = await input?.toggleRelative?.(); relativeBtn.textContent = on ? '关闭相对鼠标' : '相对鼠标'; });
disconnect.addEventListener('click', clean);
reconnect.addEventListener('click', () => { if (lastDeviceId) { idInput.value = lastDeviceId; void connectWeb(); } });
fileButton.addEventListener('click', () => fileInput.click());
fileInput.addEventListener('change', async () => {
  const file = fileInput.files?.[0];
  fileInput.value = '';
  if (!file || !files) return;
  try { await files.upload(file, { path: '/', name: file.name }); tell(`已发送文件请求：${file.name}，等待被控端确认。`); }
  catch (error) { tell(`文件发送失败：${error?.message || error}`); }
});
pasteButton.addEventListener('click', async () => {
  if (!clipboard) return tell('尚未连接，不能读取本机剪贴板');
  try { await clipboard.readTextAndSend(); tell('本机文本已发送到远端'); }
  catch (error) { tell(`读取剪贴板失败：${error?.message || error}`); }
});
copyRemoteButton.addEventListener('click', async () => {
  if (!remoteClipboardText || !navigator.clipboard?.writeText) return tell('浏览器不允许写入剪贴板');
  try { await navigator.clipboard.writeText(remoteClipboardText); tell('远端文本已复制到本机剪贴板'); }
  catch (error) { tell(`复制远端文本失败：${error?.message || error}`); }
});

async function connectWeb() {
  const id = idInput.value.trim();
  if (!id) { tell('请输入设备 ID'); idInput.focus(); return; }
  const adapter = typeof globalThis.MUMUDESK_WEB_CONNECT === 'function'
    ? globalThis.MUMUDESK_WEB_CONNECT
    : (() => {
      const codec = globalThis.MUMUDESK_WEB_PROTOBUF;
      if (!codec) return null;
      try {
        return createWebGatewayConnect({ codec, token: sessionToken });
      } catch (error) {
        tell(error?.message || String(error));
        return null;
      }
    })();
  if (typeof adapter !== 'function') { setStatus('error', '未配置网关'); tell('页面壳已就绪，但尚未注入一次性票据网关或 protobuf 编解码器。不会伪造连接状态。'); return; }
  lastDeviceId = id;
  clean(); setStatus('connecting', '正在连接…'); tell('正在申请一次性票据，请等待被控端授权。'); connect.disabled = true; reconnect.disabled = true;
  try {
    const session = await adapter(id, { password: passwordInput.value });
    if (!session || typeof session.send !== 'function') throw new Error('网关未返回有效会话');
    transport = session;
    updateRoute(session.route);
    clipboard = createClipboard({
      send: (message) => session.send(message),
      notice: tell,
      onText: (text) => { remoteClipboardText = text; copyRemoteButton.disabled = false; tell('收到远端文本，点击“复制远端文本”写入本机剪贴板。'); },
    });
    files = createFiles({
      send: (message) => session.send(message),
      buffered: () => Number(session.buffered?.() || 0),
      notice: tell,
      onProgress: ({ sent, total, direction }) => tell(`${direction === 'upload' ? '发送' : '接收'}文件 ${sent}/${total} 字节`),
      onComplete: ({ direction, size }) => tell(`${direction === 'upload' ? '发送' : '接收'}文件完成，共 ${size} 字节。`),
      onConfirm: ({ path }) => globalThis.confirm?.(`允许覆盖远端文件？\n${path}`) === true,
    });
    removeMessageListener = session.addMessageListener?.((message) => {
      try {
        clipboard?.receive(message); files?.receive(message);
      }
      catch (error) { tell(`远端数据处理失败：${error?.message || error}`); }
    }) || null;
    decoder = await createVideo({ canvas, video, send: (m) => session.send(m), paint: ({ width, height, renderer, presented }) => {
      frameCount++; if (!firstFrameAt) firstFrameAt = performance.now();
      document.getElementById('fps').textContent = Math.round(frameCount / Math.max(1, (performance.now() - firstFrameAt) / 1000));
      input?.setDisplay?.({ width, height, fit: modeFit });
      if (presented === 1) markAuthorized();
      if (renderer === 'video') surface.classList.add('is-video');
    }, notice: tell, fail: (e) => tell(`视频解码失败：${e}`) });
    input = attachInput({ surface, keyboard, send: (m) => session.send(m), enabled: () => authorized, notice: tell,
      onRelativeChange: (on) => { relativeBtn.textContent = on ? '关闭相对鼠标' : '相对鼠标'; } });
    input.setDisplay({ width: canvas.width, height: canvas.height, fit: modeFit });
    session.onFrame?.((frame) => {
      decoder.push(frame);
    });
    session.onStats?.((stats) => {
      if (Number.isFinite(stats?.latency_ms)) document.getElementById('latency').textContent = `${Math.round(stats.latency_ms)} ms`;
      if (stats?.route) updateRoute(stats.route);
    });
    if (session.deferredStart === true && typeof session.start === 'function') {
      await session.start({ canvas, video, surface, keyboard });
    }
    disconnect.disabled = false; setStatus('connecting', '等待真实首帧…'); tell('传输通道已建立，等待被控端授权和真实首帧。');
  } catch (error) { clean(); setStatus('error', '连接失败'); tell(`连接失败：${error?.message || error}`); reconnect.disabled = false; }
  finally { passwordInput.value = ''; connect.disabled = false; }
}
connect.addEventListener('click', connectWeb);
window.addEventListener('pagehide', clean);
