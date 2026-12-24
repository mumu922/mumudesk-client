// 沐木远控 account console — vanilla ES module frontend (no build step).

import { api, ApiError, session, setToken, clearToken, onUnauthorized } from './api.js';

import { adminDirectory } from './admin-directory.js';

const appEl = document.getElementById('app');
const REMOTE_ASSET_VERSION = '1.1.13-rc18';

/* ------------------------------------------------------------------ DOM helpers */

function appendChildren(node, child) {
  if (child === null || child === undefined || child === false) return;
  if (Array.isArray(child)) {
    child.forEach((c) => appendChildren(node, c));
    return;
  }
  if (child instanceof Node) {
    node.appendChild(child);
    return;
  }
  node.appendChild(document.createTextNode(String(child)));
}

function h(tag, props, ...children) {
  const el = document.createElement(tag);
  const p = props || {};
  for (const [key, value] of Object.entries(p)) {
    if (value === null || value === undefined || value === false) continue;
    if (key === 'class') el.className = value;
    else if (key === 'html') el.innerHTML = value;
    else if (key === 'style' && typeof value === 'object') Object.assign(el.style, value);
    else if (key === 'dataset') Object.assign(el.dataset, value);
    else if (key.startsWith('on') && typeof value === 'function') {
      el.addEventListener(key.slice(2).toLowerCase(), value);
    } else if (key === 'value') el.value = value;
    else if (key === 'checked' || key === 'disabled' || key === 'selected' || key === 'autofocus' || key === 'hidden') {
      el[key] = Boolean(value);
    } else el.setAttribute(key, value === true ? '' : String(value));
  }
  appendChildren(el, children);
  return el;
}

const ICONS = {
  monitor: '<rect x="2" y="3" width="20" height="14" rx="2"/><line x1="8" y1="21" x2="16" y2="21"/><line x1="12" y1="17" x2="12" y2="21"/>',
  book: '<path d="M2 3h6a4 4 0 0 1 4 4v14a3 3 0 0 0-3-3H2z"/><path d="M22 3h-6a4 4 0 0 0-4 4v14a3 3 0 0 1 3-3h7z"/>',
  user: '<path d="M20 21v-2a4 4 0 0 0-4-4H8a4 4 0 0 0-4 4v2"/><circle cx="12" cy="7" r="4"/>',
  users: '<path d="M17 21v-2a4 4 0 0 0-4-4H5a4 4 0 0 0-4 4v2"/><circle cx="9" cy="7" r="4"/><path d="M23 21v-2a4 4 0 0 0-3-3.87"/><path d="M16 3.13a4 4 0 0 1 0 7.75"/>',
  shield: '<path d="M12 22s8-4 8-10V5l-8-3-8 3v7c0 6 8 10 8 10z"/>',
  logout: '<path d="M9 21H5a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2h4"/><polyline points="16 17 21 12 16 7"/><line x1="21" y1="12" x2="9" y2="12"/>',
  copy: '<rect x="9" y="9" width="13" height="13" rx="2"/><path d="M5 15H4a2 2 0 0 1-2-2V4a2 2 0 0 1 2-2h9a2 2 0 0 1 2 2v1"/>',
  refresh: '<polyline points="23 4 23 10 17 10"/><polyline points="1 20 1 14 7 14"/><path d="M3.51 9a9 9 0 0 1 14.85-3.36L23 10"/><path d="M1 14l4.64 4.36A9 9 0 0 0 20.49 15"/>',
  plus: '<line x1="12" y1="5" x2="12" y2="19"/><line x1="5" y1="12" x2="19" y2="12"/>',
  trash: '<polyline points="3 6 5 6 21 6"/><path d="M19 6v14a2 2 0 0 1-2 2H7a2 2 0 0 1-2-2V6m3 0V4a2 2 0 0 1 2-2h4a2 2 0 0 1 2 2v2"/><line x1="10" y1="11" x2="10" y2="17"/><line x1="14" y1="11" x2="14" y2="17"/>',
  edit: '<path d="M17 3a2.83 2.83 0 1 1 4 4L7.5 20.5 2 22l1.5-5.5z"/>',
  close: '<line x1="18" y1="6" x2="6" y2="18"/><line x1="6" y1="6" x2="18" y2="18"/>',
  menu: '<line x1="3" y1="12" x2="21" y2="12"/><line x1="3" y1="6" x2="21" y2="6"/><line x1="3" y1="18" x2="21" y2="18"/>',
  clock: '<circle cx="12" cy="12" r="10"/><polyline points="12 6 12 12 16 14"/>',
  mail: '<path d="M4 4h16c1.1 0 2 .9 2 2v12c0 1.1-.9 2-2 2H4c-1.1 0-2-.9-2-2V6c0-1.1.9-2 2-2z"/><polyline points="22,6 12,13 2,6"/>',
  lock: '<rect x="3" y="11" width="18" height="11" rx="2"/><path d="M7 11V7a5 5 0 0 1 10 0v4"/>',
  eye: '<path d="M1 12s4-8 11-8 11 8 11 8-4 8-11 8-11-8-11-8z"/><circle cx="12" cy="12" r="3"/>',
  eyeOff: '<path d="M17.94 17.94A10.07 10.07 0 0 1 12 20c-7 0-11-8-11-8a18.45 18.45 0 0 1 5.06-5.94M9.9 4.24A9.12 9.12 0 0 1 12 4c7 0 11 8 11 8a18.5 18.5 0 0 1-2.16 3.19m-6.72-1.07a3 3 0 1 1-4.24-4.24"/><line x1="1" y1="1" x2="23" y2="23"/>',
  key: '<path d="M21 2l-2 2m-7.61 7.61a5.5 5.5 0 1 1-7.778 7.778 5.5 5.5 0 0 1 7.777-7.777zm0 0L15.5 7.5m0 0l3 3L22 7l-3-3m-3.5 3.5L19 4"/>',
  ticket: '<path d="M2 9V7a2 2 0 0 1 2-2h16a2 2 0 0 1 2 2v2a3 3 0 0 0 0 6v2a2 2 0 0 1-2 2H4a2 2 0 0 1-2-2v-2a3 3 0 0 0 0-6z"/><line x1="13" y1="5" x2="13" y2="19"/>',
  info: '<circle cx="12" cy="12" r="10"/><line x1="12" y1="16" x2="12" y2="12"/><line x1="12" y1="8" x2="12.01" y2="8"/>',
  search: '<circle cx="11" cy="11" r="8"/><line x1="21" y1="21" x2="16.65" y2="16.65"/>',
  arrowRight: '<line x1="5" y1="12" x2="19" y2="12"/><polyline points="12 5 19 12 12 19"/>',
  check: '<polyline points="20 6 9 17 4 12"/>',
  chevronRight: '<polyline points="9 18 15 12 9 6"/>',
  link: '<path d="M10 13a5 5 0 0 0 7.54.54l3-3a5 5 0 0 0-7.07-7.07l-1.72 1.71"/><path d="M14 11a5 5 0 0 0-7.54-.54l-3 3a5 5 0 0 0 7.07 7.07l1.71-1.71"/>',
  alert: '<path d="M10.29 3.86L1.82 18a2 2 0 0 0 1.71 3h16.94a2 2 0 0 0 1.71-3L13.71 3.86a2 2 0 0 0-3.42 0z"/><line x1="12" y1="9" x2="12" y2="13"/><line x1="12" y1="17" x2="12.01" y2="17"/>',
  checkCircle: '<path d="M22 11.08V12a10 10 0 1 1-5.93-9.14"/><polyline points="22 4 12 14.01 9 11.01"/>',
  stars: '<path d="m12 3 1.9 5.7H20l-4.9 3.6 1.9 5.7-5-3.5-5 3.5 1.9-5.7L4 8.7h6.1z"/>',
  globe: '<circle cx="12" cy="12" r="10"/><line x1="2" y1="12" x2="22" y2="12"/><path d="M12 2a15.3 15.3 0 0 1 4 10 15.3 15.3 0 0 1-4 10 15.3 15.3 0 0 1-4-10 15.3 15.3 0 0 1 4-10z"/>',
  power: '<path d="M18.36 6.64a9 9 0 1 1-12.73 0"/><line x1="12" y1="2" x2="12" y2="12"/>',
  userPlus: '<path d="M16 21v-2a4 4 0 0 0-4-4H5a4 4 0 0 0-4 4v2"/><circle cx="8.5" cy="7" r="4"/><line x1="20" y1="8" x2="20" y2="14"/><line x1="23" y1="11" x2="17" y2="11"/>',
};

function icon(name, size = 18) {
  const tpl = document.createElement('template');
  tpl.innerHTML = `<svg viewBox="0 0 24 24" width="${size}" height="${size}" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">${ICONS[name] || ''}</svg>`;
  return tpl.content.firstChild;
}

function avatarBox(user, size = 36, extraClass = '') {
  const display = String(
    (user && (user.display_name || user.name || user.username || user.email)) || 'M'
  ).trim();
  const letter = (display.charAt(0) || 'M').toUpperCase();
  const box = h('span', {
    class: `avatar-box ${extraClass}`,
    style: { width: `${size}px`, height: `${size}px`, fontSize: `${Math.round(size * 0.42)}px` },
  });
  const avatar = user && /^https?:\/\//i.test(String(user.avatar || '')) ? String(user.avatar) : '';
  if (/^https?:\/\//i.test(avatar)) {
    const img = h('img', { class: 'avatar-img', src: avatar, alt: '', loading: 'lazy' });
    img.addEventListener('error', () => {
      img.remove();
      box.textContent = letter;
    }, { once: true });
    box.appendChild(img);
  } else {
    box.textContent = letter;
  }
  return box;
}

function formatId(id) {
  const s = String(id || '');
  if (/^\d{6,}$/.test(s)) return s.replace(/(\d{3})(?=\d)/g, '$1 ');
  return s;
}

function fullTime(ts) {
  if (!ts) return '—';
  const d = parseTimestamp(ts);
  if (Number.isNaN(d.getTime())) return '—';
  return new Intl.DateTimeFormat('zh-CN', {
    timeZone: 'Asia/Shanghai', year: 'numeric', month: '2-digit', day: '2-digit',
    hour: '2-digit', minute: '2-digit', hour12: false,
  }).format(d).replaceAll('/', '-');
}

function beijingTime(ts) {
  if (!ts) return '—';
  const d = parseTimestamp(ts);
  if (Number.isNaN(d.getTime())) return '—';
  return new Intl.DateTimeFormat('zh-CN', {
    timeZone: 'Asia/Shanghai', year: 'numeric', month: '2-digit', day: '2-digit',
    hour: '2-digit', minute: '2-digit', second: '2-digit', hour12: false,
  }).format(d).replaceAll('/', '-');
}

// API responses use both Unix seconds and ISO/RFC3339 strings. Keep all
// operator-facing timestamps in one deterministic Beijing representation.
function parseTimestamp(value) {
  if (value instanceof Date) return value;
  if (typeof value === 'number' || /^\d+(?:\.\d+)?$/.test(String(value))) {
    const n = Number(value);
    return new Date(n < 1e12 ? n * 1000 : n);
  }
  return new Date(String(value));
}

function formatBytes(value) {
  const n = Number(value);
  if (!Number.isFinite(n) || n < 0) return '—';
  if (n < 1024) return `${n} B`;
  if (n < 1024 ** 2) return `${(n / 1024).toFixed(1)} KiB`;
  if (n < 1024 ** 3) return `${(n / 1024 ** 2).toFixed(1)} MiB`;
  return `${(n / 1024 ** 3).toFixed(2)} GiB`;
}

function formatPoints(value) {
  const n = Number(value);
  return Number.isFinite(n)
    ? (Math.abs(n) < 0.005 ? 0 : n).toLocaleString('zh-CN', { minimumFractionDigits: 2, maximumFractionDigits: 2 })
    : '—';
}

function displayLedgerText(value, fallback = '未知') {
  const key = String(value ?? '').trim().toLowerCase();
  const labels = {
    pool: '公共池', public_pool: '公共池', official: '官方中转', official_relay: '官方中转',
    contribution: '贡献节点', contributor: '贡献节点', contribution_relay: '贡献节点',
    direct: '打洞直连', p2p: '打洞直连', webrtc: '打洞直连',
    settled: '已结算', pending: '待结算', anomaly: '异常',
    credit: '入账', debit: '扣除', refund: '退回', unknown: '未知',
  };
  return labels[key] || (value == null || key === '' ? fallback : String(value));
}

function relTime(ts) {
  if (!ts) return '暂无记录';
  const diff = Math.max(0, Date.now() / 1000 - Number(ts));
  if (diff < 60) return '刚刚';
  if (diff < 3600) return `${Math.floor(diff / 60)} 分钟前`;
  if (diff < 86400) return `${Math.floor(diff / 3600)} 小时前`;
  if (diff < 86400 * 7) return `${Math.floor(diff / 86400)} 天前`;
  return fullTime(ts);
}

const ERROR_TEXT = {
  'Wrong username or password': '邮箱或密码错误',
  'Invalid token': '登录状态已失效，请重新登录',
  'Account disabled': '账号已被禁用，请联系管理员',
};

function errText(err) {
  const msg = (err && err.message) || '';
  return ERROR_TEXT[msg] || msg || '操作失败，请稍后重试';
}

function toast(message, type = 'ok') {
  const container = document.getElementById('toasts');
  if (!container) return;
  const el = h('div', { class: `toast ${type === 'ok' ? '' : type}` }, message);
  container.appendChild(el);
  setTimeout(() => el.classList.add('out'), 2800);
  setTimeout(() => el.remove(), 3150);
}

async function copyText(text, okMessage = '已复制') {
  const value = String(text || '');
  if (!value) return;
  try {
    if (navigator.clipboard && window.isSecureContext) {
      await navigator.clipboard.writeText(value);
    } else {
      const ta = document.createElement('textarea');
      ta.value = value;
      ta.setAttribute('readonly', '');
      ta.style.position = 'fixed';
      ta.style.left = '-9999px';
      ta.style.opacity = '0';
      document.body.appendChild(ta);
      ta.select();
      document.execCommand('copy');
      ta.remove();
    }
    toast(okMessage);
  } catch (_) {
    toast('复制失败，请手动选择复制', 'error');
  }
}

function setButtonBusy(btn, busy, idleText, busyText, idleIcon) {
  if (!btn) return;
  if (busy) {
    if (!btn.dataset.idleText) btn.dataset.idleText = idleText || '';
    if (!btn.dataset.idleIcon) btn.dataset.idleIcon = idleIcon || '';
    btn.disabled = true;
    const light = btn.classList.contains('btn-primary') || btn.classList.contains('btn-danger-solid');
    btn.replaceChildren(
      h('span', { class: `spinner ${light ? 'light' : ''}` }),
      document.createTextNode(busyText || '处理中…')
    );
  } else {
    btn.disabled = false;
    const text = idleText || btn.dataset.idleText || '确定';
    const iconName = idleIcon || btn.dataset.idleIcon || '';
    const nodes = [];
    if (iconName) nodes.push(icon(iconName, 15));
    nodes.push(document.createTextNode(text));
    btn.replaceChildren(...nodes);
  }
}

function showAlert(el, message) {
  if (!message) {
    el.hidden = true;
    el.replaceChildren();
    return;
  }
  el.hidden = false;
  el.replaceChildren(icon('alert', 16), h('span', {}, message));
}

function loadingBlock(text) {
  return h('div', { class: 'loading-block', role: 'status' }, h('span', { class: 'spinner' }), text);
}

function errorBlock(text, onRetry) {
  const alert = h('div', { class: 'alert alert-error', style: { marginBottom: onRetry ? '12px' : '0' } }, icon('alert', 16), h('span', {}, text));
  return h('div', { class: 'card card-pad' }, alert,
    onRetry ? h('button', { class: 'btn btn-outline btn-sm', type: 'button', onclick: onRetry }, icon('refresh', 14), '重试') : null);
}

function passwordInput(props) {
  const input = h('input', {
    class: 'input input-icon-left input-icon-right',
    type: 'password',
    ...props,
  });
  const eye = h('button', { class: 'pw-toggle', type: 'button', 'aria-label': '显示密码', title: '显示密码' }, icon('eye', 18));
  eye.addEventListener('click', () => {
    const show = input.type === 'password';
    input.type = show ? 'text' : 'password';
    eye.replaceChildren(icon(show ? 'eyeOff' : 'eye', 18));
    eye.setAttribute('aria-label', show ? '隐藏密码' : '显示密码');
    eye.title = show ? '隐藏密码' : '显示密码';
    input.focus();
  });
  return { input, eye };
}

/* ------------------------------------------------------------------ modal helpers */

function openModal({ icon: iconName = 'info', title, subtitle, body, footer, onClose, maxWidth = 460 }) {
  const onKey = (e) => {
    if (e.key === 'Escape') close();
  };
  const close = () => {
    if (!scrim.isConnected) return;
    scrim.remove();
    document.removeEventListener('keydown', onKey);
    if (typeof onClose === 'function') onClose();
  };
  const modalEl = h('div', {
    class: 'modal',
    role: 'dialog',
    'aria-modal': 'true',
    style: { maxWidth: `${maxWidth}px` },
  },
    h('div', { class: 'modal-head' },
      h('div', { class: 'modal-icon' }, icon(iconName, 20)),
      h('div', { class: 'modal-heading' },
        h('h3', { class: 'modal-title' }, title),
        subtitle ? h('p', { class: 'modal-sub' }, subtitle) : null,
      ),
      h('button', { class: 'icon-btn modal-close', type: 'button', 'aria-label': '关闭', onclick: () => close() }, icon('close', 16)),
    ),
    h('div', { class: 'modal-body' }, body),
    footer && footer.length ? h('div', { class: 'modal-actions' }, footer) : null,
  );
  const scrim = h('div', {
    class: 'modal-scrim',
    onclick: (e) => {
      if (e.target === scrim) close();
    },
  }, modalEl);
  document.body.appendChild(scrim);
  document.addEventListener('keydown', onKey);
  return { close, modal: modalEl };
}

function confirmDialog({ title, message, confirmText = '确定', cancelText = '取消', danger = false }) {
  return new Promise((resolve) => {
    let settled = false;
    const finish = (value) => {
      if (settled) return;
      settled = true;
      modal.close();
      resolve(value);
    };
    const modal = openModal({
      icon: danger ? 'alert' : 'info',
      title,
      body: h('p', { class: 'modal-text' }, message),
      footer: [
        h('button', { class: 'btn btn-outline', type: 'button', onclick: () => finish(false) }, cancelText),
        h('button', { class: `btn ${danger ? 'btn-danger-solid' : 'btn-primary'}`, type: 'button', onclick: () => finish(true) }, confirmText),
      ],
      onClose: () => {
        if (!settled) {
          settled = true;
          resolve(false);
        }
      },
    });
  });
}

function connectionGuideModal({ iconName = 'monitor', title, subtitle, id, rows = [] }) {
  openModal({
    icon: iconName,
    title,
    subtitle,
    body: [
      h('div', { class: 'detail-id-box' },
        h('div', { class: 'detail-id-label' }, '设备 ID'),
        h('div', { class: 'detail-id-value' }, formatId(id)),
        h('div', { class: 'detail-id-actions' },
          h('button', { class: 'btn btn-primary', type: 'button', onclick: () => copyText(id, '已复制设备 ID') }, icon('copy', 15), '复制设备 ID'),
          h('a', { class: 'btn btn-outline', href: `/remote/?v=${REMOTE_ASSET_VERSION}&device=${encodeURIComponent(String(id))}` }, icon('monitor', 15), '浏览器远控'),
        ),
      ),
      rows.length
        ? h('div', { class: 'detail-grid' }, rows.map((r) => h('div', { class: 'detail-item' },
            h('span', { class: 'detail-label' }, r.label),
            h('span', { class: 'detail-value' }, r.value),
          )))
        : null,
      h('div', { class: 'steps-box' },
        h('div', { class: 'steps-title' }, icon('link', 15), '如何连接这台设备'),
        h('ol', { class: 'steps' },
          h('li', {}, '打开沐木远控客户端，进入首页「远程控制」。'),
          h('li', {}, '在「连接到另一台设备」输入上面的设备 ID。'),
          h('li', {}, '点击「连接」，输入对方密码或等待对方确认。'),
        ),
        h('p', { class: 'steps-note' }, '如果对方离线，请先确认对方已开机并启动沐木远控服务。'),
      ),
    ],
  });
}

/* ------------------------------------------------------------------ router state */

let cleanupFns = [];
function addCleanup(fn) {
  cleanupFns.push(fn);
}
function runCleanup() {
  const fns = cleanupFns;
  cleanupFns = [];
  fns.forEach((fn) => {
    try {
      fn();
    } catch (_) {
      /* ignore cleanup errors */
    }
  });
}

function normalizePath(pathname) {
  let p = pathname || '/';
  if (p.length > 1) p = p.replace(/\/+$/, '');
  return p || '/';
}

let renderSeq = 0;

function navigate(path, { replace = false } = {}) {
  if (replace) history.replaceState(null, '', path);
  else history.pushState(null, '', path);
  render();
}

// Only the local remote desktop and its device ID may survive a login redirect.
function remoteTarget(path) {
  if (!/^\/remote\/?(?:\?|$)/.test(path)) return '';
  const params = new URL(path, location.origin).searchParams;
  const id = (params.get('device') || params.get('device_id') || '').trim();
  return id ? `/remote/?v=${REMOTE_ASSET_VERSION}&device=${encodeURIComponent(id)}` : `/remote/?v=${REMOTE_ASSET_VERSION}`;
}

function loginTarget() {
  const next = remoteTarget(location.pathname + location.search);
  return next ? '/login?next=' + encodeURIComponent(next) : '/login';
}

function afterLogin(replace = false) {
  const next = remoteTarget(new URLSearchParams(location.search).get('next'));
  if (next) location.replace(next);
  else navigate('/', { replace });
}

window.addEventListener('popstate', () => render());

/* ------------------------------------------------------------------ auth helpers & pages */

function hostFromConfig() {
  try {
    return new URL(session.config && session.config.public_url).host;
  } catch (_) {
    return 'desk.521015.xyz';
  }
}

function authBrand() {
  const feature = (iconName, title, desc) => h('div', { class: 'brand-feature' },
    h('div', { class: 'brand-feature-icon' }, icon(iconName, 18)),
    h('div', {},
      h('div', { class: 'brand-feature-title' }, title),
      h('div', { class: 'brand-feature-desc' }, desc),
    ),
  );
  return h('section', { class: 'brand-panel' },
    h('div', { class: 'brand-top' },
      h('div', { class: 'brand-logo' }, h('img', { src: '/assets/icon.svg', alt: '沐木远控' })),
      h('div', { class: 'brand-heading' },
        h('h1', {}, '沐木远控'),
        h('p', { class: 'brand-tag' }, '登录账号，让常用设备跟着你走'),
      ),
    ),
    h('div', { class: 'brand-features' },
      feature('monitor', '我的设备', '登录该账号的电脑自动出现在设备卡片里，可查看最近上报时间。'),
      feature('book', '地址簿同步', '网页和沐木远控客户端共用地址簿，刷新后可查看另一端的修改。'),
      feature('shield', '安全远控', '复用 RustDesk 端到端加密与自有中转服务。'),
    ),
    h('div', { class: 'brand-foot' },
      h('span', { class: 'brand-foot-chip' }, icon('globe', 14), `账号服务 ${hostFromConfig()}`),
    ),
  );
}

function buildAuthPage(cardChildren) {
  return h('div', { class: 'auth-page' },
    h('div', { class: 'auth-wrap' },
      authBrand(),
      h('section', { class: 'auth-card' }, cardChildren),
    ),
  );
}

function isValidEmail(email) {
  return /^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$/.test(email);
}

function domainAllowed(email, domains) {
  const domain = String(email).split('@').pop().toLowerCase();
  return domains.includes(domain);
}

async function renderLogin(root) {
  document.title = '登录 · 沐木远控控制台';
  const params = new URLSearchParams(location.search);
  const prefillEmail = params.get('email') || '';
  let busy = false;

  const errorBox = h('div', { class: 'alert alert-error', hidden: true });
  const setError = (message) => showAlert(errorBox, message);

  const emailInput = h('input', {
    class: 'input input-icon-left',
    type: 'email',
    id: 'login-email',
    name: 'email',
    placeholder: 'name@gmail.com',
    autocomplete: 'username',
    spellcheck: 'false',
    value: prefillEmail,
    oninput: () => { if (!errorBox.hidden) setError(''); },
  });
  const pw = passwordInput({
    id: 'login-password',
    name: 'password',
    placeholder: '请输入密码',
    autocomplete: 'current-password',
    oninput: () => { if (!errorBox.hidden) setError(''); },
  });
  const submitBtn = h('button', { class: 'btn btn-primary btn-block btn-lg', type: 'submit' }, '登录');

  const submit = async () => {
    if (busy) return;
    const email = emailInput.value.trim();
    const password = pw.input.value;
    if (!email) { setError('请输入邮箱'); emailInput.focus(); return; }
    if (!password) { setError('请输入密码'); pw.input.focus(); return; }
    setError('');
    busy = true;
    setButtonBusy(submitBtn, true, '登录', '登录中…');
    try {
      const resp = await api('POST', '/api/login', {
        username: email,
        password,
        id: '',
        uuid: '',
        autoLogin: true,
        type: 'account',
        deviceInfo: {},
      }, { auth: false });
      if (!resp || resp.type !== 'access_token' || !resp.access_token) {
        throw new ApiError(0, '登录失败：服务器返回了异常数据');
      }
      setToken(resp.access_token);
      session.user = await api('POST', '/api/currentUser', { id: '', uuid: '' }, { skipUnauthorized: true });
      toast('登录成功');
      afterLogin();
    } catch (err) {
      setError(errText(err));
      busy = false;
      setButtonBusy(submitBtn, false, '登录');
    }
  };

  const form = h('form', {
    class: 'auth-form',
    novalidate: true,
    onsubmit: (e) => {
      e.preventDefault();
      submit();
    },
  },
    h('div', { class: 'field' },
      h('label', { class: 'field-label', for: 'login-email' }, '邮箱'),
      h('div', { class: 'input-wrap' },
        h('span', { class: 'input-icon' }, icon('mail', 18)),
        emailInput,
      ),
    ),
    h('div', { class: 'field' },
      h('label', { class: 'field-label', for: 'login-password' }, '密码'),
      h('div', { class: 'input-wrap' },
        h('span', { class: 'input-icon' }, icon('lock', 18)),
        pw.input,
        pw.eye,
      ),
    ),
    errorBox,
    h('div', { class: 'auth-actions' }, submitBtn),
  );

  root.replaceChildren(buildAuthPage([
    h('div', { class: 'auth-head' },
      h('div', { class: 'auth-title-row' },
        h('div', {},
          h('h2', { class: 'auth-title' }, '登录沐木远控'),
          h('p', { class: 'auth-sub' }, '使用注册邮箱和密码登录控制台'),
        ),
        h('div', { class: 'auth-badge' }, icon('lock', 20)),
      ),
    ),
    form,
    h('div', { class: 'auth-divider' }),
    h('div', { class: 'auth-switch' },
      h('span', {}, '还没有账号？'),
      h('a', {
        href: '/register',
        onclick: (e) => {
          e.preventDefault();
          navigate('/register');
        },
      }, '立即注册'),
    ),
  ]));

  if (prefillEmail) {
    pw.input.focus();
  } else {
    emailInput.focus();
  }
}

async function renderRegister(root) {
  document.title = '注册 · 沐木远控控制台';
  const cfg = session.config || {};
  const siteKey = cfg.turnstile_site_key || '';
  const turnstileRequired = Boolean(cfg.turnstile_required) && Boolean(siteKey);
  const domains = Array.isArray(cfg.register_domains) && cfg.register_domains.length
    ? cfg.register_domains
    : ['gmail.com', 'qq.com'];
  const minLen = Number(cfg.password_min_length) || 8;

  let busy = false;
  let sending = false;
  let cooldown = 0;
  let cooldownTimer = null;
  let widgetId = null;
  let turnstileToken = '';
  let cancelled = false;

  addCleanup(() => {
    cancelled = true;
    if (cooldownTimer) clearInterval(cooldownTimer);
  });

  const errorBox = h('div', { class: 'alert alert-error', hidden: true });
  const setError = (message) => showAlert(errorBox, message);
  const clearError = () => { if (!errorBox.hidden) setError(''); };
  const devHint = h('div', { class: 'dev-hint', hidden: true });

  const emailInput = h('input', {
    class: 'input input-icon-left',
    type: 'email',
    id: 'reg-email',
    name: 'email',
    placeholder: `name@${domains[0]}`,
    autocomplete: 'email',
    spellcheck: 'false',
    oninput: clearError,
  });
  const codeInput = h('input', {
    class: 'input input-icon-left',
    type: 'text',
    id: 'reg-code',
    name: 'code',
    placeholder: '6 位验证码',
    inputmode: 'numeric',
    maxlength: '6',
    autocomplete: 'one-time-code',
    oninput: clearError,
  });
  const sendBtn = h('button', { class: 'btn btn-outline send-code-btn', type: 'button' }, '获取验证码');
  const pw = passwordInput({
    id: 'reg-password',
    name: 'password',
    placeholder: `至少 ${minLen} 位`,
    autocomplete: 'new-password',
    oninput: clearError,
  });
  const confirmPw = passwordInput({
    id: 'reg-confirm',
    name: 'confirm',
    placeholder: '再次输入密码',
    autocomplete: 'new-password',
    oninput: clearError,
  });
  const inviteInput = h('input', {
    class: 'input input-icon-left',
    type: 'text',
    id: 'reg-invite',
    name: 'invite_code',
    placeholder: 'MUMU-XXXX-XXXX',
    autocomplete: 'off',
    spellcheck: 'false',
    oninput: () => {
      inviteInput.value = inviteInput.value.toUpperCase();
      clearError();
    },
  });
  const turnstileBox = h('div', { class: 'turnstile-box', id: 'turnstile-box' });
  const submitBtn = h('button', { class: 'btn btn-primary btn-block btn-lg', type: 'submit' }, icon('userPlus', 17), '注册');

  function paintCooldown() {
    if (cooldown > 0) {
      sendBtn.disabled = true;
      sendBtn.textContent = `${cooldown} 秒后重发`;
    } else {
      sendBtn.disabled = false;
      sendBtn.textContent = '获取验证码';
    }
  }

  function startCooldown(seconds) {
    cooldown = seconds;
    paintCooldown();
    if (cooldownTimer) clearInterval(cooldownTimer);
    cooldownTimer = setInterval(() => {
      cooldown -= 1;
      if (cooldown <= 0) {
        cooldown = 0;
        clearInterval(cooldownTimer);
        cooldownTimer = null;
      }
      paintCooldown();
    }, 1000);
  }

  function resetTurnstile() {
    turnstileToken = '';
    if (widgetId !== null && window.turnstile) {
      try {
        window.turnstile.reset(widgetId);
      } catch (_) {
        /* ignore */
      }
    }
  }

  function mountTurnstile() {
    if (!siteKey) return;
    let tries = 0;
    const attempt = () => {
      if (cancelled) return;
      const box = document.getElementById('turnstile-box');
      if (!box) return;
      if (window.turnstile && typeof window.turnstile.render === 'function') {
        try {
          widgetId = window.turnstile.render(box, {
            sitekey: siteKey,
            theme: 'light',
            language: 'zh-CN',
            callback: (token) => { turnstileToken = token; if (!errorBox.hidden) clearError(); },
            'expired-callback': () => { turnstileToken = ''; },
            'error-callback': () => { turnstileToken = ''; },
          });
        } catch (err) {
          console.warn('Turnstile render failed', err);
        }
      } else if (tries++ < 120) {
        setTimeout(attempt, 150);
      }
    };
    attempt();
  }

  const checkTurnstile = () => {
    if (siteKey && cfg.turnstile_required && !turnstileToken) {
      setError('请先完成下方的人机验证');
      return false;
    }
    return true;
  };

  sendBtn.addEventListener('click', async () => {
    if (sending || cooldown > 0) return;
    const email = emailInput.value.trim().toLowerCase();
    if (!isValidEmail(email)) { setError('请输入正确的邮箱地址'); emailInput.focus(); return; }
    if (!domainAllowed(email, domains)) { setError(`仅支持 ${domains.join(' / ')} 邮箱注册`); emailInput.focus(); return; }
    if (!checkTurnstile()) return;
    setError('');
    devHint.hidden = true;
    sending = true;
    sendBtn.disabled = true;
    sendBtn.textContent = '发送中…';
    try {
      const resp = await api('POST', '/api/register/send_code', { email, turnstile_token: turnstileToken }, { auth: false });
      toast('验证码已发送，请查收邮箱');
      if (resp && resp.dev_code) {
        devHint.hidden = false;
        devHint.textContent = `本地开发模式：验证码 ${resp.dev_code}（仅在未配置 SMTP 的调试环境显示）`;
      }
      resetTurnstile();
      startCooldown(60);
      codeInput.focus();
    } catch (err) {
      setError(errText(err));
      sendBtn.disabled = false;
      sendBtn.textContent = '获取验证码';
    } finally {
      sending = false;
    }
  });

  const submit = async () => {
    if (busy) return;
    const email = emailInput.value.trim().toLowerCase();
    const code = codeInput.value.trim();
    const password = pw.input.value;
    const confirm = confirmPw.input.value;
    const invite = inviteInput.value.trim().toUpperCase();
    if (!email) { setError('请输入邮箱'); emailInput.focus(); return; }
    if (!isValidEmail(email)) { setError('请输入正确的邮箱地址'); emailInput.focus(); return; }
    if (!domainAllowed(email, domains)) { setError(`仅支持 ${domains.join(' / ')} 邮箱注册`); emailInput.focus(); return; }
    if (!/^\d{6}$/.test(code)) { setError('请输入 6 位邮箱验证码'); codeInput.focus(); return; }
    if (password.length < minLen) { setError(`密码长度至少 ${minLen} 位`); pw.input.focus(); return; }
    if (password !== confirm) { setError('两次输入的密码不一致'); confirmPw.input.focus(); return; }
    if (!invite) { setError('请输入邀请码'); inviteInput.focus(); return; }
    if (!checkTurnstile()) return;
    setError('');
    busy = true;
    setButtonBusy(submitBtn, true, '注册', '注册中…');
    try {
      await api('POST', '/api/register', {
        email,
        code,
        password,
        invite_code: invite,
        turnstile_token: turnstileToken,
      }, { auth: false });
      toast('注册成功，请使用邮箱和密码登录');
      navigate(`/login?email=${encodeURIComponent(email)}`);
    } catch (err) {
      setError(errText(err));
      resetTurnstile();
      busy = false;
      setButtonBusy(submitBtn, false, '注册', undefined, 'userPlus');
    }
  };

  const form = h('form', {
    class: 'auth-form',
    novalidate: true,
    onsubmit: (e) => {
      e.preventDefault();
      submit();
    },
  },
    h('div', { class: 'field' },
      h('label', { class: 'field-label', for: 'reg-email' }, '邮箱'),
      h('div', { class: 'input-wrap' },
        h('span', { class: 'input-icon' }, icon('mail', 18)),
        emailInput,
      ),
      h('div', { class: 'field-hint' }, `仅支持 ${domains.join(' / ')} 邮箱注册`),
    ),
    h('div', { class: 'field' },
      h('label', { class: 'field-label', for: 'reg-code' }, '邮箱验证码'),
      h('div', { class: 'input-row' },
        h('div', { class: 'input-wrap' },
          h('span', { class: 'input-icon' }, icon('key', 18)),
          codeInput,
        ),
        sendBtn,
      ),
      h('div', { class: 'field-hint' }, '验证码 10 分钟内有效，请先点击「获取验证码」'),
    ),
    h('div', { class: 'field' },
      h('label', { class: 'field-label', for: 'reg-password' }, '密码'),
      h('div', { class: 'input-wrap' },
        h('span', { class: 'input-icon' }, icon('lock', 18)),
        pw.input,
        pw.eye,
      ),
      h('div', { class: 'field-hint' }, `至少 ${minLen} 位，包含字母和数字更安全`),
    ),
    h('div', { class: 'field' },
      h('label', { class: 'field-label', for: 'reg-confirm' }, '确认密码'),
      h('div', { class: 'input-wrap' },
        h('span', { class: 'input-icon' }, icon('lock', 18)),
        confirmPw.input,
        confirmPw.eye,
      ),
    ),
    h('div', { class: 'field' },
      h('label', { class: 'field-label', for: 'reg-invite' }, '邀请码 ', h('span', { class: 'req' }, '*')),
      h('div', { class: 'input-wrap' },
        h('span', { class: 'input-icon' }, icon('ticket', 18)),
        inviteInput,
      ),
      h('div', { class: 'field-hint' }, '由管理员发放；注册完成后可回到沐木远控客户端登录'),
    ),
    turnstileBox,
    devHint,
    errorBox,
    h('div', { class: 'auth-actions' }, submitBtn),
  );

  root.replaceChildren(buildAuthPage([
    h('div', { class: 'auth-head' },
      h('div', { class: 'auth-title-row' },
        h('div', {},
          h('h2', { class: 'auth-title' }, '注册沐木远控账号'),
          h('p', { class: 'auth-sub' }, '邮箱验证码 + 邀请码注册，注册后可在网页端和客户端登录'),
        ),
        h('div', { class: 'auth-badge' }, icon('userPlus', 20)),
      ),
    ),
    form,
    h('div', { class: 'auth-divider' }),
    h('div', { class: 'auth-switch' },
      h('span', {}, '已有账号？'),
      h('a', {
        href: '/login',
        onclick: (e) => {
          e.preventDefault();
          navigate('/login');
        },
      }, '返回登录'),
    ),
  ]));

  mountTurnstile();
}

/* ------------------------------------------------------------------ app shell */

function buildTopbar(shell) {
  return h('header', { class: 'topbar-mobile' },
    h('button', { class: 'icon-btn', type: 'button', 'aria-label': '打开菜单', onclick: () => shell.classList.add('nav-open') }, icon('menu', 20)),
    h('img', { class: 'topbar-logo', src: '/assets/icon.svg', alt: '' }),
    h('span', { class: 'topbar-title' }, '沐木远控'),
    h('span', { class: 'topbar-spacer' }),
    avatarBox(session.user, 32),
  );
}

async function doLogout() {
  const ok = await confirmDialog({
    title: '退出登录',
    message: '退出后需要重新登录才能查看设备与地址簿。',
    confirmText: '退出登录',
    danger: true,
  });
  if (!ok) return;
  try {
    await api('POST', '/api/logout', { id: '', uuid: '' });
  } catch (_) {
    /* local logout still proceeds */
  }
  clearToken();
  try {
    session.user = null;
  } catch (_) {
    /* ignore */
  }
  toast('已退出登录');
  navigate('/login');
}

function buildSidebar(shell) {
  const current = normalizePath(location.pathname);
  const user = session.user || {};
  const items = [
    { path: '/', label: '我的设备', icon: 'monitor', active: current === '/' || current === '/devices' },
    { path: '/remote/', label: '远程桌面', icon: 'monitor', external: true, active: false },
    { path: '/connections', label: '连接记录', icon: 'clock', active: current === '/connections' },
    { path: '/ab', label: '地址簿', icon: 'book', active: current === '/ab' },
    { path: '/contributor', label: '贡献节点', icon: 'globe', active: current === '/contributor' },
    { path: '/points', label: '积分中心', icon: 'stars', active: current === '/points' },
    { path: '/relays', label: '共享中转', icon: 'globe', active: current === '/relays' },
    { path: '/account', label: '账户', icon: 'user', active: current === '/account' },
  ];
  if (user.is_admin) {
    items.push({ path: '/admin', label: '管理员', icon: 'shield', active: current === '/admin' });
  }
  const nav = h('nav', { class: 'nav' }, items.map((item) => h('a', {
    class: `nav-item ${item.active ? 'active' : ''}`,
    href: item.path,
    onclick: item.external ? undefined : (e) => {
      e.preventDefault();
      shell.classList.remove('nav-open');
      if (normalizePath(location.pathname) !== item.path) navigate(item.path);
    },
  }, icon(item.icon, 18), h('span', {}, item.label))));

  return h('aside', { class: 'sidebar' },
    h('div', { class: 'sidebar-brand' },
      h('div', { class: 'sidebar-brand-logo' }, h('img', { src: '/assets/mumu-cat.svg', alt: '' })),
      h('div', {},
        h('div', { class: 'sidebar-brand-name' }, '沐木远控'),
        h('div', { class: 'sidebar-brand-sub' }, '账号控制台'),
      ),
    ),
    h('div', { class: 'nav-section-title' }, '控制台'),
    nav,
    h('div', { class: 'nav-spacer' }),
    h('div', { class: 'sidebar-user' },
      avatarBox(user, 34),
      h('div', { class: 'sidebar-user-info' },
        h('div', { class: 'sidebar-user-name' }, user.display_name || user.name || '用户'),
        h('div', { class: 'sidebar-user-email' }, user.email || ''),
      ),
    ),
    h('button', { class: 'btn btn-outline sidebar-logout', type: 'button', onclick: doLogout }, icon('logout', 16), '退出登录'),
  );
}

function buildShell(root) {
  const shell = h('div', { class: 'shell' });
  const sidebar = buildSidebar(shell);
  const scrim = h('div', { class: 'drawer-scrim', onclick: () => shell.classList.remove('nav-open') });
  const content = h('div', { class: 'page' });
  const bar = h('header', { class: 'workspace-bar' },
    icon('monitor', 16), '控制台', icon('chevronRight', 14),
    h('strong', {}, sidebar.querySelector('.nav-item.active')?.textContent || '沐木远控'),
    h('span', { class: 'workspace-user' }, session.user?.display_name || session.user?.name || ''));
  const main = h('div', { class: 'main' }, buildTopbar(shell), bar, content);
  shell.append(sidebar, scrim, main);
  root.replaceChildren(shell);
  return { shell, content };
}

function pageHead(title, subtitle, actions = []) {
  return h('div', { class: 'page-head' },
    h('div', { class: 'page-head-text' },
      h('h1', { class: 'page-title' }, title),
      subtitle ? h('p', { class: 'page-sub' }, subtitle) : null,
    ),
    actions && actions.length ? h('div', { class: 'head-actions' }, actions) : null,
  );
}

function sectionCard({ icon: iconName, title, subtitle, children, className = '' }) {
  return h('section', { class: `card card-pad ${className}` },
    h('div', { class: 'card-head' },
      h('div', { class: 'card-head-icon' }, icon(iconName, 18)),
      h('div', {},
        h('h3', { class: 'card-title' }, title),
        subtitle ? h('p', { class: 'card-sub' }, subtitle) : null,
      ),
    ),
    children,
  );
}

/* ------------------------------------------------------------------ devices page */

async function renderDevices(root) {
  document.title = '我的设备 · 沐木远控控制台';
  const { content } = buildShell(root);
  const refreshBtn = h('button', { class: 'btn btn-outline btn-sm', type: 'button' }, icon('refresh', 15), '刷新');
  content.appendChild(pageHead('我的设备', '按设备 ID 显示最近上报情况。远控能否连接，请在客户端确认。', [refreshBtn]));

  const statsRow = h('div', { class: 'device-overview' });
  const search = h('input', { type: 'search', class: 'input', placeholder: '搜索设备名、系统或 ID', 'aria-label': '搜索设备' });
  const filter = h('select', { class: 'input', 'aria-label': '筛选上报状态' },
    ...['全部设备', '近期上报', '上报超时', '状态未知'].map((name) => h('option', {}, name)));
  const tools = h('div', { class: 'device-tools', hidden: true }, search, filter);
  const body = h('div');
  content.append(statsRow, tools, body);

  let cancelled = false;
  let loading = false;
  let lastDevices = null;
  addCleanup(() => {
    cancelled = true;
  });

  const renderList = (devices, stale = false) => {
    const online = devices.filter((d) => d.online).length;
    const metric = (label, amount, note) => h('div', { class: 'card dashboard-metric' },
      h('span', {}, label), h('strong', {}, amount), h('small', {}, note));
    const latest = devices.reduce((max, d) => Math.max(max, d.last_seen || 0), 0);
    statsRow.replaceChildren(
      metric('设备总数', devices.length + ' 台', stale ? '刷新失败，显示上次记录' : '按设备 ID 统计'),
      metric('近期上报', stale ? '—' : online + ' 台', stale ? '状态未知' : '每 15 秒刷新'),
      metric('上报超时', stale ? '—' : (devices.length - online) + ' 台', '最近上报 ' + relTime(latest)),
    );
    tools.hidden = devices.length === 0;
    if (!devices.length) {
      body.replaceChildren(h('div', { class: 'card empty-state' },
        h('div', { class: 'empty-icon' }, icon('monitor', 30)),
        h('h3', { class: 'empty-title' }, '还没有设备登录这个账号'),
        h('p', { class: 'empty-text' }, '在沐木远控客户端「账号」页登录同一个账号后，这台电脑会自动出现在这里。列表每 15 秒刷新一次。'),
        h('button', { class: 'btn btn-outline btn-sm', type: 'button', onclick: () => load(true) }, icon('refresh', 15), '刷新看看'),
      ));
      return;
    }
    function display() {
      const query = search.value.trim().replaceAll(' ', '').toLowerCase();
      const matches = devices.filter((device) =>
        (!filter.selectedIndex || reportStatus(device) === filter.value) &&
        [device.id, device.hostname, device.os].some((s) =>
          String(s || '').toLowerCase().replaceAll(' ', '').includes(query)));
      body.replaceChildren(matches.length
        ? h('div', { class: 'device-grid' }, matches.map(deviceCard))
        : h('div', { class: 'card empty-state' }, '没有符合筛选条件的设备'));
    }
    search.oninput = filter.onchange = display;
    display();
  };

  async function load(manual = false) {
    if (loading) return;
    loading = true;
    if (manual) setButtonBusy(refreshBtn, true, '刷新', '刷新中…', 'refresh');
    try {
      const data = await api('GET', '/api/console/devices');
      if (cancelled) return;
      if (!Array.isArray(data?.devices) || data.devices.some((d) => typeof d?.online !== 'boolean')) {
        throw new Error('无法确认设备上报状态');
      }
      const devices = data.devices;
      lastDevices = devices;
      renderList(devices);
      if (manual) toast('设备列表已刷新');
    } catch (err) {
      if (cancelled) return;
      if (err.status === 401) return;
      if (!lastDevices?.length) {
        statsRow.replaceChildren();
        body.replaceChildren(errorBlock(errText(err), () => load(true)));
      } else {
        renderList(lastDevices.map((device) => ({ ...device, online: null })), true);
        if (manual) toast(errText(err), 'error');
      }
    } finally {
      loading = false;
      if (manual && !cancelled) setButtonBusy(refreshBtn, false, '刷新', undefined, 'refresh');
    }
  }

  refreshBtn.addEventListener('click', () => load(true));
  body.appendChild(loadingBlock('正在加载设备…'));
  const timer = setInterval(() => {
    if (!document.hidden) load(false);
  }, 15000);
  addCleanup(() => clearInterval(timer));
  await load();
}

function reportStatus(dev) {
  if (typeof dev.online !== 'boolean') return '状态未知';
  return dev.online ? '近期上报' : '上报超时';
}

function deviceCard(dev) {
  const name = dev.hostname || '未命名设备';
  const meta = [dev.os, dev.version ? `v${dev.version}` : ''].filter(Boolean).join(' · ') || '沐木远控设备';
  const online = dev.online === true;
  const remoteButton = h('a', {
    class: `btn btn-primary btn-xs device-remote ${online ? '' : 'is-disabled'}`,
    href: online ? `/remote/?v=${REMOTE_ASSET_VERSION}&device=${encodeURIComponent(String(dev.id || ''))}` : undefined,
    'aria-disabled': String(!online),
    title: online ? '打开浏览器远控' : '设备离线，无法发起 Web 远控',
    onclick: (e) => {
      e.stopPropagation();
      if (!online) {
        e.preventDefault();
        toast('设备当前离线，请先启动沐木远控客户端', 'info');
      }
    },
  }, icon('monitor', 13), online ? '远控' : '离线');
  return h('article', {
    class: `device-card ${online ? 'is-online' : ''}`,
    tabindex: '0',
    role: 'button',
    'aria-label': `查看设备 ${name} 详情`,
    onclick: () => showDeviceDetail(dev),
    onkeydown: (e) => {
      if (e.key === 'Enter' || e.key === ' ') {
        e.preventDefault();
        showDeviceDetail(dev);
      }
    },
  },
    h('div', { class: 'device-head' },
      h('div', { class: 'device-avatar' }, icon('monitor', 21)),
      h('div', { class: 'device-title' },
        h('h3', { class: 'device-name' }, name),
        h('div', { class: 'device-meta' }, meta),
      ),
      h('span', { class: `status-pill ${online ? 'online' : ''}` },
        h('span', { class: `dot ${online ? 'online' : ''}` }),
        reportStatus(dev),
      ),
    ),
    h('div', { class: 'id-row' },
      h('span', { class: 'id-label' }, '设备 ID'),
      h('span', { class: 'id-mono' }, formatId(dev.id)),
      h('button', {
        class: 'icon-btn',
        type: 'button',
        title: '复制 ID',
        'aria-label': '复制设备 ID',
        onclick: (e) => {
          e.stopPropagation();
          copyText(dev.id, '已复制设备 ID');
        },
      }, icon('copy', 15)),
    ),
    h('div', { class: 'device-foot' },
      icon('clock', 13),
      h('span', {}, `最后上报：${relTime(dev.last_seen)}`),
      h('span', { class: 'foot-spacer' }),
      remoteButton,
      icon('chevronRight', 14),
    ),
  );
}

function showDeviceDetail(dev) {
  const rows = [
    { label: '最后上报', value: fullTime(dev.last_seen) },
    { label: '操作系统', value: dev.os || '—' },
    { label: '客户端版本', value: dev.version ? `v${dev.version}` : '—' },
  ];
  connectionGuideModal({
    iconName: 'monitor',
    title: dev.hostname || '未命名设备',
    subtitle: '沐木远控设备详情',
    id: dev.id,
    rows,
  });
}

/* ------------------------------------------------------------------ address book page */

function peerName(peer) {
  return peer.alias || formatId(peer.id);
}

function parseAbResponse(resp) {
  if (resp !== null && (typeof resp !== 'object' || resp.data === undefined)) {
    throw new Error('地址簿数据格式错误');
  }
  let obj = null;
  if (resp && typeof resp === 'object' && resp.data !== undefined && resp.data !== null) {
    obj = typeof resp.data === 'string' ? JSON.parse(resp.data) : resp.data;
  }
  if (obj === null) return { tags: [], peers: [], tag_colors: '{}' };
  if (!Array.isArray(obj.peers)) throw new Error('地址簿数据格式错误');
  const peers = obj.peers.map((peer) => {
    if (!peer || (typeof peer.id !== 'string' && !Number.isSafeInteger(peer.id))
      || !String(peer.id).trim() || (peer.alias !== undefined && typeof peer.alias !== 'string')) {
      throw new Error('地址簿设备格式错误');
    }
    return { id: String(peer.id).trim(), alias: peer.alias || '' };
  });
  return { tags: [], peers, tag_colors: '{}' };
}

// Production and older console deployments use different envelopes for the
// account device list. Normalize them here so an otherwise valid response
// never renders as an empty cloud address book.
function parseAccountDevicesResponse(resp) {
  const rows = Array.isArray(resp) ? resp
    : Array.isArray(resp?.devices) ? resp.devices
      : Array.isArray(resp?.items) ? resp.items
        : Array.isArray(resp?.data?.devices) ? resp.data.devices
          : Array.isArray(resp?.account_devices) ? resp.account_devices : null;
  if (!rows) return null;
  const devices = new Map();
  for (const row of rows) {
    if (!row || typeof row !== 'object') continue;
    const id = String(row.id ?? row.device_id ?? row.peer_id ?? '').trim();
    if (!/^[A-Za-z0-9_-]{3,64}$/.test(id) || devices.has(id)) continue;
    devices.set(id, {
      id,
      alias: String(row.hostname ?? row.name ?? row.alias ?? row.display_name ?? '').trim(),
      online: row.online === true,
    });
  }
  return [...devices.values()];
}

function cloneJson(value) {
  return JSON.parse(JSON.stringify(value));
}

async function renderAddressBook(root) {
  document.title = '地址簿 · 沐木远控控制台';
  const { content } = buildShell(root);
  const addBtn = h('button', { class: 'btn btn-primary btn-sm', type: 'button' }, icon('plus', 15), '添加设备');
  content.appendChild(pageHead('设备地址簿', '与沐木远控客户端同步的常用设备；添加或删除后会立即同步到账号。', [addBtn]));
  const body = h('div');
  content.appendChild(body);

  let ab = { tags: [], peers: [], tag_colors: '{}' };
  let accountDevices = null;
  let bookTag = null;
  const all = '全部设备';
  const unassigned = '未分组';
  let filter = all;
  let grouping = null;
  let draft = null;
  const strongTag = /^"[^"\n]+"$/;
  let loaded = false;
  let cancelled = false;
  const accountToken = session.token;
  const currentAccount = () => !cancelled && accountToken && session.token === accountToken;
  addCleanup(() => {
    cancelled = true;
  });

  function validGroupName(name) {
    return name && name === name.trim() && [...name].length <= 32 &&
      ![all, unassigned].includes(name) && !/[\uD800-\uDFFF]/u.test(name);
  }

  function validGroups(groups) {
    if (!groups || typeof groups !== 'object' || Array.isArray(groups)) return false;
    const names = new Set();
    const available = new Set(ab.peers.map(p => p.id));
    for (const [name, ids] of Object.entries(groups)) {
      if (!validGroupName(name) || names.has(name.toLowerCase()) || !Array.isArray(ids) ||
          !ids.every(id => typeof id === 'string' && available.delete(id))) return false;
      names.add(name.toLowerCase());
    }
    return true;
  }

  async function groupRequest(path, body) {
    if (!currentAccount()) return;
    const { data, status } = await api('POST', path, body, { withStatus: true });
    if (!currentAccount()) return;
    if (status !== 200 || !Number.isSafeInteger(data?.revision) || data.revision < 0 ||
        !data.groups || typeof data.groups !== 'object' || Array.isArray(data.groups)) {
      throw new Error('无法核对分组版本或设备列表，请刷新地址簿。');
    }
    const available = new Set(ab.peers.map(p => String(p.id)));
    const groups = {};
    for (const [name, ids] of Object.entries(data.groups)) {
      if (!validGroupName(name) || !Array.isArray(ids)) continue;
      // Empty groups are valid and must remain visible after a readback. Drop
      // only peers that no longer exist in the address book.
      const filtered = ids.map(String).filter(id => available.has(id));
      groups[name] = [...new Set(filtered)];
    }
    return { revision: data.revision, groups };
  }

  function groupError(err) {
    if (err.status === 400) return '请核对分组名称、设备归属和版本格式。';
    if (err.status === 403) return '当前账号没有分组同步权限。';
    if (err.status === 404) return '云端分组接口未部署（404），请联系管理员。';
    return errText(err);
  }

  async function loadGroups() {
    grouping = null;
    try {
      grouping = await groupRequest('/api/ab/groups/get', {});
    } catch (err) {
      if (currentAccount() && err.status !== 401) toast(groupError(err), 'error');
    }
    if (!grouping || (filter !== unassigned && !Object.hasOwn(grouping.groups, filter))) filter = all;
  }

  async function saveGroups(change) {
    if (!currentAccount() || !grouping || body.inert || (draft && draft !== change)) return;
    const { revision } = grouping;
    // Reapply only the requested edit to the latest snapshot after confirmation.
    const groups = change.apply(grouping.groups);
    if (!validGroups(groups) || JSON.stringify(groups) === JSON.stringify(grouping.groups)) {
      toast('设备或分组已变化，请核对最新内容后重新编辑。', 'info');
      return;
    }
    body.inert = addBtn.disabled = true;
    try {
      const result = await groupRequest('/api/ab/groups', { revision, groups });
      if (!currentAccount()) return;
      const readback = await groupRequest('/api/ab/groups/get', {});
      if (!currentAccount()) return;
      if (![result, readback].every(s => s.revision === revision + 1 &&
          JSON.stringify(s.groups) === JSON.stringify(groups))) {
        throw new Error('分组回读与提交的版本、内容或顺序不一致。');
      }
      draft = null;
      grouping = readback;
      if (change.select) filter = change.select;
      renderList();
      toast('分组已保存');
    } catch (err) {
      if (!currentAccount() || err.status === 401) return;
      draft = change;
      if ([409, 412].includes(err.status)) toast('其他设备已修改分组，正在刷新，请核对草稿', 'info');
      else toast(groupError(err), 'error');
      await load();
    } finally {
      body.inert = addBtn.disabled = false;
    }
  }

  function editGroup(previous) {
    const input = h('input', { class: 'input', id: 'ab-group-name', value: previous || '', placeholder: '输入 1–32 个字符的分组名', 'aria-label': '分组名称' });
    const error = h('div', { class: 'alert alert-error', hidden: true });
    const submit = h('button', { class: 'btn btn-primary', type: 'button', onclick: () => {
      if (cancelled || !grouping) return;
      const name = input.value.trim();
      const names = Object.keys(grouping.groups);
      if (!validGroupName(name)) {
        return showAlert(error, '请使用 1–32 个字符，不能使用“全部设备”或“未分组”');
      }
      if (names.some((n) => n !== previous && n.toLowerCase() === name.toLowerCase())) {
        return showAlert(error, '已存在同名分组');
      }
      modal.close();
      if (previous === name) return;
      saveGroups({
        label: previous ? '将“' + previous + '”重命名为“' + name + '”' : '新建“' + name + '”',
        select: previous ? name : null,
        apply(groups) {
          if (Object.hasOwn(groups, name) || (previous && !Object.hasOwn(groups, previous))) return null;
          if (!previous) return { ...groups, [name]: [] };
          return Object.fromEntries(Object.entries(groups).map(([key, ids]) => [key === previous ? name : key, ids]));
        },
      });
    } }, '保存分组');
    const modal = openModal({
      title: previous ? '重命名分组' : '新建分组', icon: previous ? 'edit' : 'plus',
      body: h('div', { class: 'modal-form' }, error, input), footer: [submit],
    });
    input.addEventListener('keydown', (e) => { if (!e.isComposing && e.key === 'Enter') submit.click(); });
    input.focus();
  }

  async function deleteGroup() {
    const name = filter;
    if (!await confirmDialog({ title: '删除分组', message: `删除“${name}”后，组内设备将移到未分组。确定删除吗？`, confirmText: '删除分组', danger: true })) return;
    await saveGroups({
      label: '删除“' + name + '”并将组内设备移到未分组',
      select: all,
      apply(groups) {
        const next = { ...groups };
        delete next[name];
        return next;
      },
    });
  }

  function groupSelect(peerId, current) {
    const options = peerId ? [unassigned] : [all, unassigned];
    options.push(...Object.keys(grouping.groups));
    return h('select', {
      class: 'input ab-group', id: peerId ? null : 'ab-group-filter',
      disabled: !!peerId && !!draft,
      'aria-label': peerId ? '移动设备到分组' : '筛选分组',
      onclick: (event) => event.stopPropagation(), onkeydown: (event) => event.stopPropagation(),
      onchange: (event) => {
        const name = event.target.value;
        if (!peerId) {
          filter = name;
          renderList();
          return;
        }
        event.target.value = current;
        saveGroups({
          label: '将设备 ' + formatId(peerId) + ' 移至“' + name + '”',
          apply(groups) {
            if (name !== unassigned && (!Object.hasOwn(groups, name) || groups[name].includes(peerId))) return null;
            const next = cloneJson(groups);
            for (const key of Object.keys(next)) next[key] = next[key].filter(id => id !== peerId);
            if (name !== unassigned) next[name].push(peerId);
            return next;
          },
        });
      },
    }, options.map((name) => h('option', { value: name, selected: current === name }, name)));
  }

  async function importDevices(devices, button) {
    if (!loaded || body.inert || !currentAccount()) return;
    body.inert = addBtn.disabled = true;
    button.textContent = '正在同步…';
    try {
      const next = { ...ab, peers: [...ab.peers, ...devices] };
      await saveAb(next, '已同步 ' + devices.length + ' 台设备到云端地址簿', true);
    } catch (err) {
      if (!currentAccount()) return;
      toast([409, 412].includes(err.status)
        ? '其他设备已修改地址簿，正在刷新，请核对后再同步。' : errText(err), 'error');
      await load();
    } finally {
      body.inert = addBtn.disabled = false;
    }
  }

  function pendingDevices(peers) {
    if (!accountDevices) {
      return h('div', { class: 'toolbar' }, '账号设备暂时无法读取，云端地址簿仍可使用。',
        h('button', { class: 'btn btn-outline btn-sm', onclick: load }, '重新读取'));
    }
    const known = new Set(peers.map(peer => peer.id));
    const pending = accountDevices.filter(device => !known.has(device.id));
    if (!pending.length) return null;
    const syncButton = (devices, label) => h('button', {
      class: 'btn btn-outline btn-sm', type: 'button', disabled: !!draft,
      onclick: event => importDevices(devices, event.currentTarget),
    }, label);
    return h('section', { class: 'card card-pad ab-pending', style: { marginBottom: '16px' } },
      h('div', { class: 'toolbar' },
        icon('monitor', 18), h('h3', { class: 'card-title' }, '我的设备 · ' + pending.length + ' 台待同步'),
        h('span', { class: 'toolbar-spacer' }),
        pending.length > 1 && syncButton(pending, '全部同步到地址簿')),
      pending.map(device => h('div', { class: 'toolbar' },
        h('div', { class: 'peer-title' },
          h('div', { class: 'peer-name' }, device.alias || '未命名设备'),
          h('div', { class: 'peer-sub' }, formatId(device.id))),
        syncButton([device], '同步到地址簿'))),
      h('p', { class: 'card-sub' }, '只同步设备 ID 和名称。已保存的备注保持不变，移除的设备不会自动添加。'));
  }

  function renderList() {
    const peers = Array.isArray(ab.peers) ? ab.peers : [];
    const membership = new Map();
    const toolbar = h('div', { class: 'toolbar' });
    if (draft) {
      toolbar.append(
        h('div', { class: 'alert alert-info', role: 'status' }, '本页草稿尚未确认保存 · ' + draft.label),
        grouping ? h('button', { class: 'btn btn-primary btn-sm', onclick: () => saveGroups(draft) }, '确认按新版重试')
          : h('button', { class: 'btn btn-outline btn-sm', onclick: load }, '重新读取'),
        h('button', { class: 'btn btn-outline btn-sm', onclick: () => { draft = null; renderList(); } }, '放弃草稿'),
      );
    }
    if (grouping) {
      for (const [name, ids] of Object.entries(grouping.groups)) {
        for (const id of ids) membership.set(id, name);
      }
      toolbar.append(h('span', { class: 'mm-chip' }, '云端 v' + grouping.revision), groupSelect(null, filter),
        !draft && h('button', { class: 'btn btn-outline btn-sm', onclick: () => editGroup() }, '新建分组'));
      if (!draft && Object.hasOwn(grouping.groups, filter)) {
        toolbar.append(h('button', { class: 'btn btn-outline btn-sm', onclick: () => editGroup(filter) }, '重命名分组'),
          h('button', { class: 'btn btn-danger btn-sm', onclick: deleteGroup }, '删除分组'));
      }
    }
    const groupOf = (peer) => membership.get(peer.id) || unassigned;
    const visible = filter === all ? peers : peers.filter((peer) => groupOf(peer) === filter);
    const pending = filter === all && pendingDevices(peers);
    body.replaceChildren(toolbar);
    if (pending) body.append(pending);
    if (!peers.length) {
      body.append(h('div', { class: 'card empty-state' },
        h('div', { class: 'empty-icon' }, icon('book', 30)),
        h('h3', { class: 'empty-title' }, '地址簿里还没有设备'),
        h('p', { class: 'empty-text' }, '添加常用电脑的沐木远控 ID 和备注名称，之后在客户端和这里都能快速找到并连接。'),
        h('button', { class: 'btn btn-primary btn-sm', type: 'button', onclick: openAddDialog }, icon('plus', 15), '添加第一台设备'),
      ));
      return;
    }
    body.append(
      h('div', { class: 'chip-row' },
        h('span', { class: 'stat-chip' }, icon('book', 13), '共 ', h('strong', {}, String(visible.length)), ' 台设备'),
      ),
      visible.length ? h('div', { class: 'peer-grid' }, visible.map((peer) => peerCard(peer, groupOf(peer))))
        : h('div', { class: 'card empty-state' }, '此分组没有设备，请在全部设备中移动设备。'),
    );
  }

  async function load() {
    loaded = false;
    body.replaceChildren(loadingBlock('正在加载地址簿…'));
    try {
      const [{ data, etag }, owned] = await Promise.all([
        api('POST', '/api/ab/get', {}, { withETag: true }),
        api('GET', '/api/console/devices').catch(() => null),
      ]);
      if (!currentAccount()) return;
      ab = parseAbResponse(data);
      accountDevices = null;
      accountDevices = parseAccountDevicesResponse(owned);
      bookTag = etag;
      await loadGroups();
      if (!currentAccount()) return;
      loaded = true;
      renderList();
    } catch (err) {
      if (cancelled) return;
      if (err.status === 401) return;
      body.replaceChildren(errorBlock(errText(err), () => load()));
    }
  }

  async function saveAb(nextAb, okMessage, verifyImport = false) {
    if (!currentAccount() || !strongTag.test(bookTag)) {
      throw new Error('无法确认地址簿版本，请刷新后重试');
    }
    const { data, etag } = await api('POST', '/api/ab', { data: JSON.stringify(nextAb) }, {
      withETag: true, ifMatch: bookTag,
    });
    if (!currentAccount()) return;
    if (data?.ok !== true || !strongTag.test(etag) || etag === bookTag) {
      throw new Error('无法确认地址簿保存结果，请刷新后核对');
    }
    if (verifyImport) {
      const latest = await api('POST', '/api/ab/get', {}, { withETag: true });
      if (!currentAccount()) return;
      if (latest.etag !== etag || JSON.stringify(parseAbResponse(latest.data).peers) !== JSON.stringify(nextAb.peers)) {
        throw new Error('云端回读与本次同步不一致，请核对刷新后的设备与备注。');
      }
    }
    bookTag = etag;
    const removed = nextAb.peers.length < ab.peers.length;
    ab = nextAb;
    if (removed && grouping) {
      body.inert = addBtn.disabled = true;
      await loadGroups();
      body.inert = addBtn.disabled = false;
      if (cancelled) return;
    }
    if (!removed) filter = all;
    renderList();
    if (okMessage) toast(okMessage);
  }

  function peerCard(peer, group) {
    const id = String(peer.id || '');
    const name = peerName(peer);
    return h('article', {
      class: 'peer-card',
      tabindex: '0',
      role: 'button',
      'aria-label': `查看设备 ${name}`,
      onclick: () => showPeerDetail(peer),
      onkeydown: (e) => {
        if (e.key === 'Enter' || e.key === ' ') {
          e.preventDefault();
          showPeerDetail(peer);
        }
      },
    },
      h('div', { class: 'peer-head' },
        h('div', { class: 'peer-avatar' }, icon('monitor', 20)),
        h('div', { class: 'peer-title' },
          h('div', { class: 'peer-name' }, name),
          h('div', { class: 'peer-sub' }, '地址簿设备'),
        ),
        h('div', { class: 'peer-actions' },
          h('a', {
            class: 'btn btn-primary btn-xs',
            href: `/remote/?v=${REMOTE_ASSET_VERSION}&device=${encodeURIComponent(id)}`,
            onclick: (e) => e.stopPropagation(),
          }, icon('monitor', 13), '远控'),
          h('button', { class: 'icon-btn', type: 'button', title: '编辑备注', 'aria-label': '编辑备注', onclick: (e) => { e.stopPropagation(); editPeer(peer); } }, icon('edit', 15)),
          h('button', {
            class: 'icon-btn',
            type: 'button',
            title: '复制 ID',
            'aria-label': '复制设备 ID',
            onclick: (e) => {
              e.stopPropagation();
              copyText(id, '已复制设备 ID');
            },
          }, icon('copy', 15)),
          h('button', {
            class: 'icon-btn danger',
            type: 'button',
            title: '从地址簿删除',
            'aria-label': '从地址簿删除',
            onclick: (e) => {
              e.stopPropagation();
              removePeer(peer);
            },
          }, icon('trash', 15)),
        ),
      ),
      h('div', { class: 'id-row' },
        h('span', { class: 'id-label' }, '设备 ID'),
        h('span', { class: 'id-mono' }, formatId(id)),
      ),
      h('div', { class: 'peer-foot' },
        grouping ? groupSelect(id, group) : h('span', {}, '与客户端地址簿同步'),
        h('span', { class: 'peer-foot-link' }, '连接说明 ', icon('chevronRight', 13)),
      ),
    );
  }

  function showPeerDetail(peer) {
    const rows = [
      { label: '备注名称', value: peer.alias || '—' },
    ];
    connectionGuideModal({
      iconName: 'book',
      title: peerName(peer),
      subtitle: '地址簿设备',
      id: String(peer.id || ''),
      rows,
    });
  }

  function openAddDialog() {
    const idInput = h('input', {
      class: 'input',
      type: 'text',
      id: 'ab-peer-id',
      placeholder: '例如 123456789',
      autocomplete: 'off',
      spellcheck: 'false',
      maxlength: '64',
    });
    const aliasInput = h('input', {
      class: 'input',
      type: 'text',
      id: 'ab-peer-alias',
      placeholder: '例如 公司电脑（可选）',
      autocomplete: 'off',
      maxlength: '40',
    });
    const errBox = h('div', { class: 'alert alert-error', hidden: true });
    let busy = false;
    const submitBtn = h('button', { class: 'btn btn-primary', type: 'button' }, '保存设备');
    const cancelBtn = h('button', { class: 'btn btn-outline', type: 'button', onclick: () => modal.close() }, '取消');
    const modal = openModal({
      icon: 'plus',
      title: '添加设备到地址簿',
      subtitle: '保存后会同步到沐木远控客户端的地址簿。',
      body: h('div', { class: 'modal-form' },
        errBox,
        h('div', { class: 'field' },
          h('label', { class: 'field-label', for: 'ab-peer-id' }, '设备 ID ', h('span', { class: 'req' }, '*')),
          idInput,
          h('div', { class: 'field-hint' }, '对方沐木远控首页「本机设备 ID」中的号码'),
        ),
        h('div', { class: 'field' },
          h('label', { class: 'field-label', for: 'ab-peer-alias' }, '备注名称'),
          aliasInput,
          h('div', { class: 'field-hint' }, '可选，方便在地址簿中认出这台设备'),
        ),
      ),
      footer: [cancelBtn, submitBtn],
    });
    idInput.addEventListener('keydown', (e) => {
      if (e.key === 'Enter') submitBtn.click();
    });
    idInput.addEventListener('input', () => { if (!errBox.hidden) errBox.hidden = true; });
    submitBtn.addEventListener('click', async () => {
      if (busy) return;
      const id = idInput.value.replace(/\s+/g, '').trim();
      const alias = aliasInput.value.trim();
      if (!id) {
        showAlert(errBox, '请输入设备 ID');
        idInput.focus();
        return;
      }
      if (!/^[A-Za-z0-9_-]{3,64}$/.test(id)) {
        showAlert(errBox, '设备 ID 仅支持字母、数字、下划线和短横线');
        idInput.focus();
        return;
      }
      if ((ab.peers || []).some((p) => String(p.id) === id)) {
        showAlert(errBox, '该设备已在地址簿中');
        idInput.focus();
        return;
      }
      busy = true;
      errBox.hidden = true;
      setButtonBusy(submitBtn, true, '保存设备', '保存中…');
      const nextAb = cloneJson(ab);
      nextAb.peers = Array.isArray(nextAb.peers) ? nextAb.peers : [];
      nextAb.peers.push({ id, alias });
      try {
        await saveAb(nextAb, '设备已添加到地址簿');
        modal.close();
      } catch (err) {
        showAlert(errBox, errText(err));
        busy = false;
        setButtonBusy(submitBtn, false, '保存设备');
      }
    });
    setTimeout(() => idInput.focus(), 30);
  }

  async function removePeer(peer) {
    const name = peerName(peer);
    const ok = await confirmDialog({
      title: '删除设备',
      message: `确定从地址簿移除“${name}”吗？不会影响对方设备，也不会断开正在进行的远控。`,
      confirmText: '删除设备',
      danger: true,
    });
    if (!ok) return;
    const nextAb = cloneJson(ab);
    nextAb.peers = (nextAb.peers || []).filter((p) => String(p.id) !== String(peer.id));
    try {
      await saveAb(nextAb, '已从地址簿移除');
    } catch (err) {
      toast(errText(err), 'error');
    }
  }

  function editPeer(peer) {
    const aliasInput = h('input', { class: 'input', type: 'text', maxlength: '40', value: peer.alias || '', placeholder: '备注名称（可选）' });
    const error = h('div', { class: 'alert alert-error', hidden: true });
    const note = h('div', { class: 'muted-note' }, '设备密码由 Windows 客户端通过加密密码同步接口保存，网页不会接收或明文保存密码。请在客户端地址簿中修改密码。');
    const save = h('button', { class: 'btn btn-primary', type: 'button' }, '保存备注');
    const modal = openModal({ icon: 'edit', title: '编辑地址簿设备', subtitle: formatId(peer.id), body: h('div', { class: 'modal-form' }, error,
      h('div', { class: 'field' }, h('label', { class: 'field-label' }, '备注名称'), aliasInput), note), footer: [h('button', { class: 'btn btn-outline', type: 'button', onclick: () => modal.close() }, '取消'), save] });
    save.onclick = async () => {
      const next = cloneJson(ab);
      next.peers = next.peers.map((item) => String(item.id) === String(peer.id) ? { ...item, alias: aliasInput.value.trim() } : item);
      save.disabled = true;
      try { await saveAb(next, '地址簿备注已保存'); modal.close(); }
      catch (err) { showAlert(error, errText(err)); save.disabled = false; }
    };
    setTimeout(() => aliasInput.focus(), 30);
  }

  addBtn.addEventListener('click', () => {
    if (!loaded) {
      toast('地址簿还在加载，请稍候', 'info');
      return;
    }
    openAddDialog();
  });

  await load();
}

/* ------------------------------------------------------------------ account page */

function profileHero(user) {
  return h('section', { class: 'profile-hero' },
    avatarBox(user, 72, 'avatar-hero'),
    h('div', { class: 'profile-main' },
      h('div', { class: 'profile-name-row' },
        h('h2', { class: 'profile-name' }, user.display_name || user.name || '未设置昵称'),
        h('span', { class: 'pill pill-light' }, h('span', { class: 'dot online' }), '已登录'),
        user.is_admin ? h('span', { class: 'pill pill-amber' }, '管理员') : null,
      ),
      h('div', { class: 'profile-handle' }, `@${user.name || user.username || ''}`),
      user.email ? h('div', { class: 'profile-email' }, icon('mail', 14), user.email) : null,
    ),
    h('div', { class: 'profile-meta' }, '注册时间', h('strong', {}, fullTime(user.created_at))),
  );
}

function inviteRow(code) {
  const label = code.disabled
    ? ['已停用', 'badge-danger']
    : code.expired
      ? ['已过期', 'badge-warn']
      : code.used_count >= code.max_uses
        ? ['已用完', 'badge-warn']
        : ['可用', 'badge-ok'];
  return h('div', { class: 'invite-item' },
    h('span', { class: 'invite-code' }, code.code),
    h('button', {
      class: 'icon-btn',
      type: 'button',
      title: '复制邀请码',
      'aria-label': '复制邀请码',
      onclick: () => copyText(code.code, '已复制邀请码'),
    }, icon('copy', 14)),
    code.note ? h('span', { class: 'invite-note' }, code.note) : null,
    h('div', { class: 'invite-meta' },
      h('span', { class: `badge ${label[1]}` }, label[0]),
      h('span', { class: 'invite-note' }, `已使用 ${code.used_count} / ${code.max_uses} 次`),
    ),
  );
}

async function renderAccount(root) {
  document.title = '账户 · 沐木远控控制台';
  const { content } = buildShell(root);
  content.appendChild(pageHead('账户', '管理个人资料、登录密码和你的邀请码。'));

  let cancelled = false;
  addCleanup(() => {
    cancelled = true;
  });

  const heroSlot = h('div');
  heroSlot.appendChild(profileHero(session.user));
  content.appendChild(heroSlot);

  const grid = h('div', { class: 'account-grid' });
  content.appendChild(grid);

  /* 基本资料 */
  const profileErr = h('div', { class: 'alert alert-error', hidden: true });
  const displayInput = h('input', {
    class: 'input',
    type: 'text',
    id: 'acc-display-name',
    maxlength: '40',
    placeholder: '设置一个显示昵称',
    value: session.user.display_name || '',
    oninput: () => { if (!profileErr.hidden) profileErr.hidden = true; },
  });
  const avatarInput = h('input', {
    class: 'input',
    type: 'url',
    id: 'acc-avatar',
    placeholder: 'https://example.com/avatar.png（可选）',
    value: /^https?:\/\//i.test(String(session.user.avatar || '')) ? session.user.avatar : '',
    oninput: () => { if (!profileErr.hidden) profileErr.hidden = true; },
  });
  const profileSave = h('button', { class: 'btn btn-primary btn-sm', type: 'button' }, icon('check', 15), '保存资料');
  profileSave.addEventListener('click', async () => {
    if (profileSave.disabled) return;
    profileErr.hidden = true;
    const avatar = avatarInput.value.trim();
    if (avatar && !/^https?:\/\//i.test(avatar)) {
      showAlert(profileErr, '头像链接必须以 http:// 或 https:// 开头');
      return;
    }
    if (avatar) {
      try {
        await new Promise((resolve, reject) => {
          const image = new Image();
          const timer = setTimeout(() => { image.src = ''; reject(new Error('头像图片加载超时')); }, 8000);
          image.onload = () => { clearTimeout(timer); resolve(); };
          image.onerror = () => { clearTimeout(timer); reject(new Error('头像链接不是可加载的图片')); };
          image.src = avatar;
        });
      } catch (error) {
        showAlert(profileErr, error.message);
        return;
      }
    }
    setButtonBusy(profileSave, true, '保存资料', '保存中…', 'check');
    try {
      const resp = await api('POST', '/api/account/profile', {
        display_name: displayInput.value.trim(),
        avatar,
      });
      session.user = resp.user;
      toast('资料已保存');
      render();
    } catch (err) {
      showAlert(profileErr, errText(err));
      setButtonBusy(profileSave, false, '保存资料', undefined, 'check');
    }
  });
  grid.appendChild(sectionCard({
    icon: 'edit',
    title: '基本资料',
    subtitle: '昵称会显示在控制台和客户端账号页，头像支持图片链接。',
    children: h('div', { class: 'form-grid' },
      h('div', { class: 'field' },
        h('label', { class: 'field-label', for: 'acc-display-name' }, '昵称'),
        displayInput,
      ),
      h('div', { class: 'field' },
        h('label', { class: 'field-label', for: 'acc-avatar' }, '头像链接'),
        avatarInput,
      ),
      h('div', { class: 'field', style: { gridColumn: '1 / -1', marginBottom: '0' } },
        profileErr,
        h('div', { class: 'form-actions' }, profileSave),
      ),
    ),
  }));

  /* 修改密码 */
  const pwErr = h('div', { class: 'alert alert-error', hidden: true });
  const minLen = Number(session.config && session.config.password_min_length) || 8;
  const oldPw = passwordInput({ id: 'acc-old-pw', type: 'password', placeholder: '当前登录密码', autocomplete: 'current-password', oninput: () => { if (!pwErr.hidden) pwErr.hidden = true; } });
  const newPw = passwordInput({ id: 'acc-new-pw', type: 'password', placeholder: `新密码（至少 ${minLen} 位）`, autocomplete: 'new-password', oninput: () => { if (!pwErr.hidden) pwErr.hidden = true; } });
  const confirmPw = passwordInput({ id: 'acc-confirm-pw', type: 'password', placeholder: '再次输入新密码', autocomplete: 'new-password', oninput: () => { if (!pwErr.hidden) pwErr.hidden = true; } });
  const pwSave = h('button', { class: 'btn btn-primary btn-sm', type: 'button' }, icon('key', 15), '修改密码');
  pwSave.addEventListener('click', async () => {
    if (pwSave.disabled) return;
    pwErr.hidden = true;
    const oldPassword = oldPw.input.value;
    const newPassword = newPw.input.value;
    const confirm = confirmPw.input.value;
    if (!oldPassword) { showAlert(pwErr, '请输入当前密码'); oldPw.input.focus(); return; }
    if (newPassword.length < minLen) { showAlert(pwErr, `新密码长度至少 ${minLen} 位`); newPw.input.focus(); return; }
    if (newPassword !== confirm) { showAlert(pwErr, '两次输入的新密码不一致'); confirmPw.input.focus(); return; }
    setButtonBusy(pwSave, true, '修改密码', '提交中…', 'key');
    try {
      await api('POST', '/api/account/password', { old_password: oldPassword, new_password: newPassword });
      oldPw.input.value = '';
      newPw.input.value = '';
      confirmPw.input.value = '';
      toast('密码已修改，其他设备需要重新登录');
      setButtonBusy(pwSave, false, '修改密码', undefined, 'key');
    } catch (err) {
      showAlert(pwErr, errText(err));
      setButtonBusy(pwSave, false, '修改密码', undefined, 'key');
    }
  });
  grid.appendChild(sectionCard({
    icon: 'lock',
    title: '修改密码',
    subtitle: '修改后，除当前浏览器外的其他登录会话会立即失效。',
    children: [
      h('div', { class: 'field' }, h('label', { class: 'field-label', for: 'acc-old-pw' }, '当前密码'), h('div', { class: 'input-wrap' }, h('span', { class: 'input-icon' }, icon('lock', 18)), oldPw.input, oldPw.eye)),
      h('div', { class: 'field' }, h('label', { class: 'field-label', for: 'acc-new-pw' }, '新密码'), h('div', { class: 'input-wrap' }, h('span', { class: 'input-icon' }, icon('key', 18)), newPw.input, newPw.eye)),
      h('div', { class: 'field' }, h('label', { class: 'field-label', for: 'acc-confirm-pw' }, '确认新密码'), h('div', { class: 'input-wrap' }, h('span', { class: 'input-icon' }, icon('key', 18)), confirmPw.input, confirmPw.eye)),
      pwErr,
      h('div', { class: 'form-actions' }, pwSave),
    ],
  }));

  /* 我的邀请码。只展示服务端返回的个人码，不在浏览器生成或猜测。 */
  const inviteBody = h('div', {}, loadingBlock('正在加载邀请码…'));
  grid.appendChild(sectionCard({
    icon: 'ticket',
    title: '我的邀请码',
    subtitle: '管理员分配给你的邀请码，可分享给朋友注册沐木远控。',
    className: 'card-wide',
    children: inviteBody,
  }));

  async function loadPersonalInvite() {
    const data = await api('GET', '/api/account/invite');
    if (cancelled || !inviteBody.isConnected) return;
    if (!data || !data.code) {
      inviteBody.replaceChildren(
        h('div', { class: 'muted-note' }, '暂未分配个人邀请码，管理员分配后会自动显示。'),
      );
      return;
    }
    const link = String(data.link || `${location.origin}/register?invite=${encodeURIComponent(data.code)}`);
    const copyLink = h('button', { class: 'btn btn-outline btn-sm', type: 'button', onclick: () => copyText(link, '邀请链接已复制') }, icon('link', 14), '复制邀请链接');
    const reset = h('button', { class: 'btn btn-outline btn-sm', type: 'button' }, icon('refresh', 14), '重置邀请码');
    reset.onclick = async () => {
      if (!await confirmDialog({ title: '重置个人邀请码', message: '旧邀请码会立即失效，已使用旧码注册的账号不受影响。确定重置吗？', confirmText: '重置邀请码', danger: true })) return;
      setButtonBusy(reset, true, '重置邀请码', '重置中…', 'refresh');
      try {
        const next = await api('POST', '/api/account/invite/reset', { request_id: crypto.randomUUID() });
        if (!next?.code) throw new Error('服务端未返回新邀请码');
        toast('个人邀请码已重置');
        await loadPersonalInvite();
      } catch (err) {
        toast(errText(err), 'error');
      } finally {
        setButtonBusy(reset, false, '重置邀请码', undefined, 'refresh');
      }
    };
    inviteBody.replaceChildren(
      h('div', { class: 'invite-item invite-personal' },
        h('div', { class: 'invite-personal-code' }, h('span', { class: 'invite-code' }, data.code), h('button', { class: 'icon-btn', type: 'button', title: '复制邀请码', onclick: () => copyText(data.code, '已复制邀请码') }, icon('copy', 14))),
        h('div', { class: 'invite-meta' },
          h('span', { class: 'invite-note' }, `已邀请 ${Number(data.invited_count || 0)} 人`),
          data.max_uses != null ? h('span', { class: 'invite-note' }, `剩余 ${Math.max(0, Number(data.max_uses) - Number(data.invited_count || 0))} 次`) : null,
        ),
        h('div', { class: 'form-actions' }, copyLink, reset),
      ),
    );
  }
  loadPersonalInvite().catch((err) => {
    if (cancelled || !inviteBody.isConnected) return;
    inviteBody.replaceChildren(h('div', { class: 'alert alert-error', style: { marginBottom: '0' } }, icon('alert', 16), h('span', {}, errText(err))));
  });
}

/* ------------------------------------------------------------------ admin page */

async function renderAdmin(root) {
  document.title = '管理后台 · 沐木远控控制台';
  const { content } = buildShell(root);
  content.appendChild(pageHead('管理后台', '管理用户、设备、中转目录与邀请码。'));

  const state = { active: 'users', users: [], userSearch: '', deviceSearch: '' };
  const tabBar = h('div', { class: 'tabs' });
  const pane = h('div', { class: 'tab-pane admin-pane' });
  content.append(tabBar, pane);
  let paneGen = 0;
  let alertsTimer = null;

  const tabs = [
    { key: 'overview', label: '总览', icon: 'info' },
    { key: 'alerts', label: '告警', icon: 'alert' },
    { key: 'rules', label: '规则', icon: 'shield' },
    { key: 'users', label: '用户列表', icon: 'users' },
    { key: 'points', label: '积分账本', icon: 'stars' },
    { key: 'feedback', label: '反馈中心', icon: 'info' },
    { key: 'devices', label: '设备总览', icon: 'monitor' },
    { key: 'directory', label: '中转目录', icon: 'globe' },
    { key: 'invites', label: '邀请码管理', icon: 'ticket' },
    { key: 'announcements', label: '公告', icon: 'info' },
  ];

  function renderTabs() {
    tabBar.replaceChildren(...tabs.map((t) => h('button', {
      class: `tab-btn ${state.active === t.key ? 'active' : ''}`,
      type: 'button',
      role: 'tab',
      'aria-selected': state.active === t.key ? 'true' : 'false',
      onclick: () => {
        if (state.active !== t.key) {
          state.active = t.key;
          renderTabs();
          loadPane();
        }
      },
    }, icon(t.icon, 16), t.label)));
  }

  async function loadPane() {
    const gen = ++paneGen;
    pane.replaceChildren(loadingBlock('正在加载…'));
    try {
      if (state.active === 'overview') await loadOverviewTab(gen);
      else if (state.active === 'alerts') await loadAlertsTab(gen);
      else if (state.active === 'rules') await loadRulesTab(gen);
      else if (state.active === 'points') await loadPointsTab(gen);
      else if (state.active === 'feedback') await loadFeedbackTab(gen);
      else if (state.active === 'users') await loadUsersTab(gen);
      else if (state.active === 'devices') await loadDevicesTab(gen);
      else if (state.active === 'directory') await directoryTools(gen).relays();
      else if (state.active === 'invites') await loadInvitesTab(gen);
      else await loadAnnouncementsTab(gen);
    } catch (err) {
      if (gen !== paneGen) return;
      if (err.status === 403) {
        toast('没有管理员权限', 'error');
        navigate('/');
        return;
      }
      pane.replaceChildren(errorBlock(errText(err), () => loadPane()));
    }
  }

  function adminMetricGrid(data) {
    const labels = {
      users: '用户数', devices: '设备数', online_devices: '在线设备', points_issued: '累计发放积分',
      points_reclaimed: '累计回收积分', points_balance: '积分净余额', relays: '中转节点',
      relay_bytes: '中转流量', direct_success_rate: '打洞成功率', server_time: '服务端时间',
      user_count: '用户数', device_count: '设备数', online_count: '在线设备',
      points_total: '积分总量', points_available: '可用积分', points_reserved: '冻结积分',
      official_bytes: '官方中转流量', contribution_bytes: '贡献节点流量',
      relay_count: '中转节点数', direct_connections: '直连会话数', relay_connections: '中转会话数',
      contributor: '贡献节点', contributors: '贡献节点',
      sessions_settled: '已结算会话', settled_sessions: '已结算会话',
      settled_bytes: '已结算流量', settled_traffic: '已结算流量',
      anomaly: '异常记录', anomalies: '异常记录',
      redeemed: '已兑换积分', redeemed_points: '已兑换积分',
      pool_balance: '公共池余额', public_pool_balance: '公共池余额',
      web_sessions_active: '当前网页会话', active_web_sessions: '当前网页会话',
    };
    const source = data && typeof data === 'object' && !Array.isArray(data)
      ? (data.metrics && typeof data.metrics === 'object' ? data.metrics : data)
      : {};
    const entries = Object.entries(source).filter(([key, value]) =>
      !['items', 'alerts', 'rules', 'revision', 'rule_version'].includes(key) &&
      (typeof value === 'string' || typeof value === 'number' || typeof value === 'boolean'));
    return h('div', { class: 'metric-grid' }, entries.length ? entries.map(([key, value]) => {
      const label = labels[key] || ({
        active_users: '当前使用人数', active_count: '当前连接数', relay_count: '中转节点数',
        relay_nodes: '中转节点数', contribution_bytes: '贡献流量', official_bytes: '官方中转流量',
        p2p_success_rate: '打洞成功率', cpu_usage: 'CPU 使用率', memory_usage: '内存使用率',
        bandwidth_mbps: '带宽（Mbps）', latency_ms: '延迟（毫秒）', uptime_seconds: '运行时长（秒）',
      }[key] || key.replace(/_/g, ' ').replace(/\b(server|time|users|devices|points|relay|online|count|rate|bytes)\b/gi, (word) => ({
        server: '服务端', time: '时间', users: '用户', devices: '设备', points: '积分',
        relay: '中转', online: '在线', count: '数量', rate: '比例', bytes: '流量',
      }[word.toLowerCase()] || word)) || '统计项');
      const display = key === 'server_time' ? beijingTime(value) :
        key.endsWith('_bytes') || key === 'relay_bytes' ? formatBytes(value) :
        key.endsWith('_rate') && typeof value === 'number' ? `${value}%` :
        (key.includes('points') || key.includes('balance') || key === 'pool_balance') ? `${formatPoints(value)} 分` : String(value);
      return h('div', { class: `metric-card metric-${key.replace(/[^a-z0-9_-]/gi, '-')}` },
        h('div', { class: 'metric-label' }, label), h('div', { class: 'metric-value' }, display));
    })
      : h('div', { class: 'table-empty' }, '服务端未返回可展示的统计数据'));
  }

  async function loadOverviewTab(gen) {
    const data = await api('GET', '/api/admin/overview');
    if (gen !== paneGen) return;
    pane.replaceChildren(
      h('div', { class: 'toolbar' }, h('strong', {}, '运营总览'), h('span', { class: 'toolbar-spacer' }),
        h('button', { class: 'btn btn-outline btn-sm', type: 'button', onclick: () => loadPane() }, icon('refresh', 14), '刷新')),
      h('div', { class: 'card card-pad' }, adminMetricGrid(data)),
    );
  }

  async function loadAlertsTab(gen) {
    clearTimeout(alertsTimer);
    alertsTimer = null;
    const data = await api('GET', '/api/admin/alerts');
    if (gen !== paneGen) return;
    const rows = Array.isArray(data?.items) ? data.items : Array.isArray(data?.alerts) ? data.alerts : [];
    const list = rows.length ? rows.map((item) => h('article', { class: 'mm-device' },
      h('div', { class: 'mm-line' }, h('strong', { class: 'mm-grow' }, item.title || item.type || '告警'),
        h('span', { class: `badge ${String(item.status).toLowerCase() === 'resolved' ? 'badge-ok' : 'badge-warn'}` },
          String(item.status).toLowerCase() === 'resolved' ? '已恢复' : '进行中')),
      h('div', { class: 'cell-sub' }, [item.message || item.detail, item.at || item.created_at ? beijingTime(item.at || item.created_at) : ''].filter(Boolean).join(' · ') || '服务端未提供详情')))
      : [h('div', { class: 'table-empty' }, '当前没有服务端告警')];
    pane.replaceChildren(h('div', { class: 'toolbar' }, h('strong', {}, '告警'), h('span', { class: 'toolbar-spacer' }),
      h('button', { class: 'btn btn-outline btn-sm', type: 'button', onclick: () => loadPane() }, icon('refresh', 14), '刷新')), h('div', { class: 'mm-stack' }, list));
    if (state.active === 'alerts' && content.isConnected) {
      alertsTimer = setTimeout(() => {
        if (state.active === 'alerts' && content.isConnected) loadAlertsTab(paneGen);
      }, 30000);
    }
  }

  async function loadRulesTab(gen) {
    const data = await api('GET', '/api/admin/rules');
    if (gen !== paneGen) return;
    const source = data?.rules && typeof data.rules === 'object' ? data.rules : data;
    const revision = Number(data?.rule_version ?? data?.revision);
    const fields = Object.entries(source && typeof source === 'object' ? source : {})
      .filter(([key, value]) => !['rule_version', 'revision'].includes(key) &&
        (typeof value === 'string' || typeof value === 'number' || typeof value === 'boolean'))
      .map(([key, value]) => {
        const input = h('input', { class: 'input', name: key, value: String(value),
          type: typeof value === 'number' ? 'number' : 'text' });
        return h('label', { class: 'field' }, h('span', { class: 'field-label' }, key), input);
      });
    const form = h('form', { class: 'mm-form' }, fields);
    const save = h('button', { class: 'btn btn-primary', type: 'submit' }, '保存规则');
    form.append(save);
    form.addEventListener('submit', async (event) => {
      event.preventDefault();
      if (!Number.isSafeInteger(revision)) { toast('服务端未返回 rule_version，不能修改规则', 'error'); return; }
      const rules = {};
      for (const input of fields.flatMap((field) => [...field.querySelectorAll('input')])) {
        const raw = input.value;
        rules[input.name] = input.type === 'number' ? Number(raw) : raw;
      }
      save.disabled = true;
      try {
        const reply = await api('PUT', '/api/admin/rules', { ...rules, rule_version: revision });
        if (!Number.isSafeInteger(Number(reply?.rule_version)) || Number(reply.rule_version) <= revision) {
          throw new Error('服务端未确认规则版本递增');
        }
        toast('规则已由服务端确认更新');
        await loadPane();
      } catch (error) { toast(errText(error), 'error'); save.disabled = false; }
    });
    pane.replaceChildren(h('div', { class: 'toolbar' }, h('strong', {}, `规则 · v${Number.isSafeInteger(revision) ? revision : '未知'}`),
      h('span', { class: 'toolbar-spacer' }), h('button', { class: 'btn btn-outline btn-sm', type: 'button', onclick: () => loadPane() }, icon('refresh', 14), '刷新')),
      h('div', { class: 'card card-pad' }, Number.isSafeInteger(revision) ? form : h('div', { class: 'table-empty' }, '服务端未返回可编辑规则版本')));
  }

  async function loadPointsTab(gen) {
    const data = await api('GET', '/api/admin/points/ledger');
    if (gen !== paneGen) return;
    const rows = Array.isArray(data?.items) ? data.items : Array.isArray(data?.ledger) ? data.ledger : [];
    const body = rows.length
      ? rows.map((row) => h('tr', {},
        h('td', {}, beijingTime(row.at || row.created_at)), h('td', {}, row.user_ref || row.username || '—'),
        h('td', {}, formatPoints(row.points ?? row.delta)), h('td', {}, displayLedgerText(row.reason || row.route)),
        h('td', {}, displayLedgerText(row.status))))
      : h('tr', {}, h('td', { colspan: '5' }, h('div', { class: 'table-empty' }, '服务端暂无积分流水')));
    const table = h('table', { class: 'data-table' },
      h('thead', {}, h('tr', {}, ['时间', '用户', '变化', '来源', '状态'].map((title) => h('th', {}, title)))),
      h('tbody', {}, body));
    pane.replaceChildren(h('div', { class: 'toolbar' }, h('strong', {}, '积分账本'), h('span', { class: 'toolbar-spacer' }),
      h('button', { class: 'btn btn-outline btn-sm', type: 'button', onclick: () => loadPane() }, icon('refresh', 14), '刷新')),
      h('div', { class: 'table-card' }, h('div', { class: 'table-wrap' }, table)));
  }

  async function loadFeedbackTab(gen) {
    const filters = { device_id: '', version: '', channel: '', from: '', to: '' };
    const makeInput = (placeholder, name) => h('input', {
      class: 'input', type: 'search', placeholder, name,
      'aria-label': placeholder,
    });
    const deviceInput = makeInput('设备 ID', 'device_id');
    const versionInput = makeInput('版本号', 'version');
    const channelInput = makeInput('通道（正式/rc/beta）', 'channel');
    const fromInput = makeInput('开始时间（北京时间）', 'from');
    const toInput = makeInput('结束时间（北京时间）', 'to');
    const search = h('button', { class: 'btn btn-primary btn-sm', type: 'button' }, icon('search', 14), '筛选');
    const refresh = h('button', { class: 'btn btn-outline btn-sm', type: 'button' }, icon('refresh', 14), '刷新');
    const tbody = h('tbody');
    const count = h('span', { class: 'stat-chip' });
    const table = h('table', { class: 'data-table' },
      h('thead', {}, h('tr', {}, ['时间', '设备', '版本/通道', '账号', '说明', '操作'].map((title) => h('th', {}, title)))),
      tbody,
    );
    const toolbar = h('div', { class: 'toolbar' },
      h('div', { class: 'search-wrap', style: { flex: '1 1 180px' } }, deviceInput),
      h('div', { class: 'search-wrap', style: { flex: '1 1 150px' } }, versionInput),
      h('div', { class: 'search-wrap', style: { flex: '1 1 170px' } }, channelInput),
      h('div', { class: 'search-wrap', style: { flex: '1 1 190px' } }, fromInput),
      h('div', { class: 'search-wrap', style: { flex: '1 1 190px' } }, toInput),
      search, count, h('span', { class: 'toolbar-spacer' }), refresh,
    );
    pane.replaceChildren(toolbar, h('div', { class: 'table-card' }, h('div', { class: 'table-wrap' }, table)));

    async function load() {
      filters.device_id = deviceInput.value.trim();
      filters.version = versionInput.value.trim();
      filters.channel = channelInput.value.trim();
      filters.from = toUnixSeconds(fromInput.value);
      filters.to = toUnixSeconds(toInput.value);
      const query = new URLSearchParams();
      for (const [key, value] of Object.entries(filters)) if (value) query.set(key, value);
      const suffix = query.toString() ? `?${query}` : '';
      const data = await api('GET', `/api/admin/feedback${suffix}`);
      if (gen !== paneGen) return;
      const rows = Array.isArray(data?.items) ? data.items : Array.isArray(data?.feedback) ? data.feedback : [];
      count.replaceChildren(h('span', {}, '共 '), h('strong', {}, String(rows.length)), h('span', {}, ' 条'));
      if (!rows.length) {
        tbody.replaceChildren(h('tr', {}, h('td', { colspan: '6' }, h('div', { class: 'table-empty' }, '暂无反馈记录'))));
        return;
      }
      tbody.replaceChildren(...rows.map((row) => {
        const details = h('button', { class: 'btn btn-outline btn-xs', type: 'button', onclick: () => showFeedback(row) }, icon('eye', 13), '查看');
        return h('tr', {},
          h('td', { 'data-label': '时间' }, beijingTime(row.created_at)),
          h('td', { 'data-label': '设备' }, h('span', { class: 'cell-mono' }, row.device_id || '—')),
          h('td', { 'data-label': '版本/通道' }, h('div', {}, h('div', { class: 'cell-name' }, row.product_version || '—'), h('div', { class: 'cell-sub' }, row.channel || '正式'))),
          h('td', { 'data-label': '账号' }, h('div', {}, h('div', { class: 'cell-name' }, row.username || '—'), h('div', { class: 'cell-sub' }, row.email || ''))),
          h('td', { 'data-label': '说明' }, h('div', { class: 'feedback-summary' }, row.summary || '未填写说明')),
          h('td', { 'data-label': '操作' }, details),
        );
      }));
    }

    function toUnixSeconds(value) {
      if (!value) return '';
      const timestamp = Date.parse(value.replace(' ', 'T') + '+08:00');
      return Number.isFinite(timestamp) ? String(Math.floor(timestamp / 1000)) : '';
    }

    async function showFeedback(row) {
      try {
        const detail = await api('GET', `/api/admin/feedback/${encodeURIComponent(row.id)}`);
        const payload = detail?.payload ?? detail;
        const text = JSON.stringify(payload, null, 2);
        const pre = h('pre', { class: 'feedback-json' }, text);
        const modal = openModal({
          icon: 'info',
          title: `反馈 #${row.id}`,
          subtitle: `${row.device_id || '未知设备'} · ${row.product_version || '未知版本'} · ${row.channel || '正式'} · ${beijingTime(row.created_at)}`,
          body: h('div', { class: 'modal-form' },
            h('div', { class: 'field' }, h('label', { class: 'field-label' }, '用户说明'), h('div', { class: 'field-readonly' }, detail?.summary || row.summary || '未填写说明')),
            h('div', { class: 'field' }, h('label', { class: 'field-label' }, '脱敏诊断内容'), pre),
          ),
          footer: [
            h('button', { class: 'btn btn-outline', type: 'button', onclick: () => copyText(text, '已复制诊断内容') }, icon('copy', 14), '复制内容'),
            h('button', { class: 'btn btn-primary', type: 'button', onclick: () => modal.close() }, '关闭'),
          ],
        });
      } catch (err) { toast(errText(err), 'error'); }
    }

    search.onclick = () => load().catch((err) => toast(errText(err), 'error'));
    refresh.onclick = () => load().catch((err) => toast(errText(err), 'error'));
    await load();
  }

  /* ---------- 用户列表 */

  async function loadUsersTab(gen) {
    const data = await api('GET', '/api/admin/users');
    if (gen !== paneGen) return;
    state.users = (data && data.users) || [];
    renderUsersTab();
  }

  function renderUsersTab() {
    const all = state.users;
    const tbody = h('tbody');
    const countChip = h('span', { class: 'stat-chip' });
    const searchInput = h('input', {
      class: 'input search-input',
      type: 'search',
      placeholder: '搜索用户名或邮箱',
      value: state.userSearch,
      oninput: (e) => {
        state.userSearch = e.target.value;
        fillUserRows();
      },
    });
    const toolbar = h('div', { class: 'toolbar' },
      h('div', { class: 'search-wrap' }, h('span', { class: 'search-icon' }, icon('search', 16)), searchInput),
      countChip,
      h('span', { class: 'toolbar-spacer' }),
      h('button', { class: 'btn btn-outline btn-sm', type: 'button', onclick: () => loadPane() }, icon('refresh', 14), '刷新'),
      h('button', { class: 'btn btn-primary btn-sm', type: 'button', onclick: openCreateUser }, icon('userPlus', 16), '添加用户'),
    );
    const table = h('table', { class: 'data-table' },
      h('thead', {}, h('tr', {}, ['用户', '邮箱', '设备 ID 数', '状态', '注册时间', '操作'].map((t) => h('th', {}, t)))),
      tbody,
    );
    pane.replaceChildren(toolbar, h('div', { class: 'table-card' }, h('div', { class: 'table-wrap' }, table)));

    function fillUserRows() {
      const q = state.userSearch.trim().toLowerCase();
      const list = q
        ? all.filter((u) => [u.username, u.email, u.display_name].some((v) => String(v || '').toLowerCase().includes(q)))
        : all;
      countChip.replaceChildren(h('span', {}, '共 '), h('strong', {}, String(list.length)), h('span', {}, ' 位用户'));
      if (!list.length) {
        tbody.replaceChildren(h('tr', {}, h('td', { colspan: '6' }, h('div', { class: 'table-empty' }, '没有匹配的用户'))));
        return;
      }
      tbody.replaceChildren(...list.map(buildUserRow));
    }
    fillUserRows();
  }

  function openCreateUser() {
    const cfg = session.config || {};
    const domains = Array.isArray(cfg.register_domains) && cfg.register_domains.length
      ? cfg.register_domains
      : ['gmail.com', 'qq.com'];
    const minLen = Number(cfg.password_min_length) || 8;
    const errBox = h('div', { class: 'alert alert-error', role: 'alert', hidden: true });
    const emailInput = h('input', {
      class: 'input input-icon-left', id: 'new-user-email', name: 'email', type: 'email',
      autocomplete: 'off', placeholder: '请输入邮箱地址', maxlength: 254, required: true,
    });
    const pw = passwordInput({
      id: 'new-user-password', name: 'password', autocomplete: 'new-password',
      placeholder: `至少 ${minLen} 位`, required: true,
    });
    const role = h('select', { class: 'input', id: 'new-user-role', name: 'is_admin' },
      h('option', { value: 'false' }, '普通用户'),
      h('option', { value: 'true' }, '管理员'),
    );
    const form = h('form', {
      id: 'new-user-form', class: 'modal-form', novalidate: true,
      oninput: () => showAlert(errBox, ''), onsubmit: submit,
    },
      errBox,
      h('div', { class: 'field' },
        h('label', { class: 'field-label', for: emailInput.id }, '邮箱'),
        h('div', { class: 'input-wrap' }, h('span', { class: 'input-icon' }, icon('mail', 18)), emailInput),
        h('div', { class: 'field-hint' }, `仅支持 ${domains.join(' / ')} 邮箱`),
      ),
      h('div', { class: 'field' },
        h('label', { class: 'field-label', for: pw.input.id }, '初始密码'),
        h('div', { class: 'input-wrap' }, h('span', { class: 'input-icon' }, icon('lock', 18)), pw.input, pw.eye),
      ),
      h('div', { class: 'field' },
        h('label', { class: 'field-label', for: role.id }, '用户角色'),
        role,
      ),
    );
    const submitBtn = h('button', { class: 'btn btn-primary', type: 'submit', form: form.id }, '确认添加');
    const modal = openModal({
      icon: 'userPlus',
      title: '添加用户',
      subtitle: '创建后，用户可直接使用邮箱和密码登录。',
      body: form,
      footer: [
        h('button', { class: 'btn btn-outline', type: 'button', onclick: () => modal.close() }, '取消'),
        submitBtn,
      ],
    });
    emailInput.focus();

    async function submit(event) {
      event.preventDefault();
      if (submitBtn.disabled) return;
      const email = emailInput.value.trim().toLowerCase();
      if (!isValidEmail(email) || !domainAllowed(email, domains)) {
        showAlert(errBox, `请输入有效的 ${domains.join(' / ')} 邮箱地址`);
        emailInput.focus();
        return;
      }
      const password = pw.input.value;
      const length = Array.from(password).length;
      if (length < minLen || length > 128) {
        showAlert(errBox, `密码长度应为 ${minLen}–128 位`);
        pw.input.focus();
        return;
      }
      setButtonBusy(submitBtn, true, '确认添加', '添加中…');
      try {
        await api('POST', '/api/admin/users', { email, password, is_admin: role.value === 'true' });
        modal.close();
        toast('用户已添加');
        state.userSearch = '';
        loadPane();
      } catch (err) {
        showAlert(errBox, errText(err));
        setButtonBusy(submitBtn, false, '确认添加');
        if (err.status === 409) emailInput.focus();
      }
    }
  }

  function buildUserRow(u) {
    const isSelf = session.user && u.id === session.user.id;
    const statusBadge = u.status === 1
      ? h('span', { class: 'badge badge-ok' }, '正常')
      : h('span', { class: 'badge badge-danger' }, '已禁用');
    const actions = h('div', { class: 'row-actions' });
    actions.appendChild(h('button', { class: 'btn btn-outline btn-xs', type: 'button', onclick: () => adjustPoints(u) }, icon('stars', 13), '积分调账'));
    actions.appendChild(h('button', { class: 'btn btn-outline btn-xs', type: 'button', onclick: () => openResetPassword(u) }, icon('key', 13), '重置密码'));
    if (!isSelf) {
      actions.appendChild(h('button', { class: 'btn btn-outline btn-xs', type: 'button', onclick: () => toggleAdmin(u) }, icon('shield', 13), u.is_admin ? '取消管理员' : '设为管理员'));
      actions.appendChild(u.status === 1
        ? h('button', { class: 'btn btn-danger btn-xs', type: 'button', onclick: () => toggleStatus(u) }, icon('power', 13), '禁用')
        : h('button', { class: 'btn btn-outline btn-xs', type: 'button', onclick: () => toggleStatus(u) }, icon('check', 13), '启用'));
    }
    return h('tr', {},
      h('td', { 'data-label': '用户' }, h('div', { class: 'cell-user' },
        avatarBox(u, 30),
        h('div', { style: { minWidth: '0' } },
          h('div', { class: 'cell-name' }, u.display_name || u.username,
            u.is_admin ? h('span', { class: 'badge badge-admin', style: { marginLeft: '6px' } }, '管理员') : null,
          ),
          h('div', { class: 'cell-sub' }, `@${u.username}`),
        ),
      )),
      h('td', { 'data-label': '邮箱' }, u.email || '—'),
      h('td', { 'data-label': '设备 ID 数' }, String(u.device_count ?? 0)),
      h('td', { 'data-label': '状态' }, statusBadge,
        u.online ? h('span', { class: 'badge badge-online', style: { marginLeft: '5px' } }, '近期上报') : null,
      ),
      h('td', { 'data-label': '注册时间' }, fullTime(u.created_at)),
      h('td', { 'data-label': '操作' }, actions),
    );
  }

  async function adjustPoints(user) {
    const raw = globalThis.prompt?.(`给“${user.display_name || user.username}”调整积分（可填负数）`, '0');
    if (raw == null) return;
    const delta = Number(raw.trim());
    if (!Number.isSafeInteger(delta) || delta === 0) { toast('积分必须是非零整数', 'error'); return; }
    const reason = globalThis.prompt?.('填写调账原因');
    if (!reason?.trim()) { toast('调账原因不能为空', 'error'); return; }
    try {
      const reply = await api('POST', `/api/admin/users/${encodeURIComponent(user.id)}/points`, {
        delta, reason: reason.trim(), request_id: crypto.randomUUID(),
      });
      if (!reply || (!reply.ledger_id && reply.balance_points == null && reply.points == null)) {
        throw new Error('服务端未返回积分调账回执');
      }
      const balance = reply.balance_points == null ? '' : `，余额 ${reply.balance_points} 分`;
      toast(`积分调账已由服务端确认${balance}`);
    } catch (err) { toast(errText(err), 'error'); }
  }

  async function toggleStatus(u) {
    const disabling = u.status === 1;
    if (disabling) {
      const ok = await confirmDialog({
        title: '禁用账号',
        message: `禁用“${u.display_name || u.username}”后，该账号将无法登录客户端和网页端，已登录的会话会立即失效。`,
        confirmText: '禁用账号',
        danger: true,
      });
      if (!ok) return;
    }
    try {
      await api('POST', `/api/admin/users/${u.id}/status`, { status: disabling ? 0 : 1 });
      toast(disabling ? '账号已禁用' : '账号已启用');
      loadPane();
    } catch (err) {
      toast(errText(err), 'error');
    }
  }

  async function toggleAdmin(u) {
    const promote = !u.is_admin;
    const ok = await confirmDialog({
      title: promote ? '设为管理员' : '取消管理员',
      message: promote
        ? `确定将“${u.display_name || u.username}”设为管理员吗？管理员可以查看所有用户、设备和邀请码。`
        : `确定取消“${u.display_name || u.username}”的管理员权限吗？`,
      confirmText: promote ? '设为管理员' : '取消管理员',
      danger: !promote,
    });
    if (!ok) return;
    try {
      await api('POST', `/api/admin/users/${u.id}/admin`, { is_admin: promote });
      toast(promote ? '已设为管理员' : '已取消管理员');
      if (u.id === session.user.id) {
        session.user = await api('POST', '/api/currentUser', { id: '', uuid: '' });
        render();
        return;
      }
      loadPane();
    } catch (err) {
      toast(errText(err), 'error');
    }
  }

  function openResetPassword(u) {
    const minLen = Number(session.config && session.config.password_min_length) || 8;
    const input = h('input', { class: 'input', type: 'text', placeholder: `输入新密码（至少 ${minLen} 位）`, autocomplete: 'new-password', spellcheck: 'false' });
    const errBox = h('div', { class: 'alert alert-error', hidden: true });
    let busy = false;
    const submitBtn = h('button', { class: 'btn btn-primary', type: 'button' }, '重置密码');
    const modal = openModal({
      icon: 'key',
      title: '重置密码',
      subtitle: `为 ${u.display_name || u.username} (@${u.username}) 设置新密码`,
      body: h('div', { class: 'modal-form' },
        errBox,
        h('div', { class: 'field' },
          h('label', { class: 'field-label' }, '新密码'),
          input,
          h('div', { class: 'field-hint' }, '重置后该用户已登录的会话会全部失效。'),
        ),
      ),
      footer: [
        h('button', { class: 'btn btn-outline', type: 'button', onclick: () => modal.close() }, '取消'),
        submitBtn,
      ],
    });
    submitBtn.addEventListener('click', async () => {
      if (busy) return;
      const password = input.value;
      if (password.length < minLen) {
        showAlert(errBox, `密码长度至少 ${minLen} 位`);
        input.focus();
        return;
      }
      busy = true;
      errBox.hidden = true;
      setButtonBusy(submitBtn, true, '重置密码', '提交中…');
      try {
        await api('POST', `/api/admin/users/${u.id}/password`, { password });
        modal.close();
        toast('密码已重置');
      } catch (err) {
        showAlert(errBox, errText(err));
        busy = false;
        setButtonBusy(submitBtn, false, '重置密码');
      }
    });
    setTimeout(() => input.focus(), 30);
  }

  /* ---------- 设备总览 */

  function directoryTools(gen) {
    return adminDirectory({ h, icon, openModal, toast, errText, formatId, fullTime, pane,
      reload: loadPane, current: () => gen === paneGen });
  }

  async function loadDevicesTab(gen) {
    const data = await api('GET', '/api/admin/devices');
    if (gen !== paneGen) return;
    if (data?.schema === 2 || data?.devices?.some?.(d =>
        d?.status != null || d?.hbbs_registered != null)) {
      directoryTools(gen).devices(data, state);
      return;
    }
    if (!Array.isArray(data?.devices) || data.devices.some((d) => typeof d?.online !== 'boolean')) {
      throw new Error('无法确认设备上报状态');
    }
    const all = data.devices;
    const tbody = h('tbody');
    const countChip = h('span', { class: 'stat-chip' });
    const searchInput = h('input', {
      class: 'input search-input',
      type: 'search',
      placeholder: '搜索设备名、ID 或用户',
      value: state.deviceSearch,
      oninput: (e) => {
        state.deviceSearch = e.target.value;
        fill();
      },
    });
    const toolbar = h('div', { class: 'toolbar' },
      h('div', { class: 'search-wrap' }, h('span', { class: 'search-icon' }, icon('search', 16)), searchInput),
      countChip,
      h('span', { class: 'cell-sub' }, '查询时间 ', fullTime(data.server_time)),
      h('span', { class: 'toolbar-spacer' }),
      h('button', { class: 'btn btn-outline btn-sm', type: 'button', onclick: () => loadPane() }, icon('refresh', 14), '刷新'),
    );
    const table = h('table', { class: 'data-table' },
      h('thead', {}, h('tr', {}, ['设备', '设备 ID', '所属用户', '状态', '最后上报'].map((t) => h('th', {}, t)))),
      tbody,
    );
    pane.replaceChildren(toolbar, h('div', { class: 'table-card' }, h('div', { class: 'table-wrap' }, table)));

    function fill() {
      const q = state.deviceSearch.trim().toLowerCase();
      const list = q
        ? all.filter((d) => [d.hostname, d.id, d.username, d.email, d.display_name].some((v) => String(v || '').toLowerCase().includes(q)))
        : all;
      const onlineCount = list.filter((d) => d.online).length;
      countChip.replaceChildren(
        h('span', {}, '共 '), h('strong', {}, String(list.length)), h('span', {}, ' 条记录 · 近期上报 '),
        h('strong', {}, String(onlineCount)), h('span', {}, ' 条'),
      );
      if (!list.length) {
        tbody.replaceChildren(h('tr', {}, h('td', { colspan: '5' }, h('div', { class: 'table-empty' }, '暂无设备'))));
        return;
      }
      tbody.replaceChildren(...list.map((d) => h('tr', {},
        h('td', { 'data-label': '设备' }, h('div', {},
          h('div', { class: 'cell-device-name' }, d.hostname || '未命名设备'),
          h('div', { class: 'cell-sub' }, [d.os, d.version ? `v${d.version}` : ''].filter(Boolean).join(' · ') || '—'),
        )),
        h('td', { 'data-label': '设备 ID' }, h('span', { class: 'cell-mono' }, formatId(d.id))),
        h('td', { 'data-label': '所属用户' }, h('div', {},
          h('div', { class: 'cell-name' }, d.display_name || d.username || '—'),
          h('div', { class: 'cell-sub' }, d.email || `@${d.username || ''}`),
        )),
        h('td', { 'data-label': '状态' }, h('span', { class: `badge ${d.online ? 'badge-ok' : ''}` },
          h('span', { class: `dot ${d.online ? 'online' : ''}`, style: { marginRight: '5px' } }),
          reportStatus(d),
        )),
        h('td', { 'data-label': '最后上报' }, fullTime(d.last_seen)),
      )));
    }
    fill();
  }

  /* ---------- 邀请码管理 */

  async function loadInvitesTab(gen) {
    const inviteData = await api('GET', '/api/admin/invite_codes');
    if (!state.users.length) {
      const usersData = await api('GET', '/api/admin/users');
      state.users = (usersData && usersData.users) || [];
    }
    if (gen !== paneGen) return;
    const codes = (inviteData && inviteData.codes) || [];

    const noteInput = h('input', { class: 'input', type: 'text', maxlength: '100', placeholder: '备注（可选）' });
    const countInput = h('input', { id: 'invite-count', class: 'input', type: 'number', min: '1', max: '200', value: '1' });
    const maxInput = h('input', { id: 'invite-max-uses', class: 'input', type: 'number', min: '1', max: '10000', value: '1' });
    const ownerSelect = h('select', { class: 'input' },
      h('option', { value: '' }, '不指定（仅管理员可见）'),
      ...state.users.map((u) => h('option', { value: String(u.id) }, `${u.display_name || u.username} (@${u.username})`)),
    );
    const createBtn = h('button', { class: 'btn btn-primary', type: 'submit' }, icon('plus', 15), '生成邀请码');
    const assignBtn = h('button', { class: 'btn btn-outline', type: 'button' }, icon('key', 15), '分配/重置个人码');
    const createForm = h('form', {
      class: 'invite-form',
      onsubmit: (e) => {
        e.preventDefault();
        createInvite();
      },
    },
      h('div', { class: 'field' }, h('label', { class: 'field-label' }, '备注'), noteInput),
      h('div', { class: 'field' }, h('label', { class: 'field-label' }, '生成数量（最多 200）'), countInput),
      h('div', { class: 'field' }, h('label', { class: 'field-label' }, '最大使用次数'), maxInput),
      h('div', { class: 'field' }, h('label', { class: 'field-label' }, '归属用户'), ownerSelect),
      createBtn,
    );
    assignBtn.onclick = async () => {
      const owner = ownerSelect.value;
      if (!owner) { toast('请先选择要分配邀请码的用户', 'error'); return; }
      const target = state.users.find((u) => String(u.id) === owner);
      if (!target || !await confirmDialog({ title: '分配个人邀请码', message: `为 ${target.display_name || target.username} 失效旧个人码并生成新码？`, confirmText: '生成新码', danger: true })) return;
      assignBtn.disabled = true;
      try {
        const existing = codes.filter((c) => String(c.owner_user_id ?? c.owner_id ?? '') === owner && !c.disabled);
        for (const code of existing) await api('POST', `/api/admin/invite_codes/${encodeURIComponent(code.code)}/disable`, { disabled: true });
        const resp = await api('POST', '/api/admin/invite_codes', { note: '个人邀请码', count: 1, max_uses: 1, owner_user_id: Number(owner) });
        if (!Array.isArray(resp?.codes) || !resp.codes[0]?.code) throw new Error('服务端未返回个人邀请码');
        toast(`已为 ${target.display_name || target.username} 分配 ${resp.codes[0].code}`);
        await loadPane();
      } catch (err) { toast(errText(err), 'error'); }
      finally { assignBtn.disabled = false; }
    };

    const tbody = h('tbody');
    if (!codes.length) {
      tbody.appendChild(h('tr', {}, h('td', { colspan: '7' }, h('div', { class: 'table-empty' }, '还没有邀请码。填写备注和次数，点击「生成邀请码」创建第一个。'))));
    } else {
      tbody.replaceChildren(...codes.map(inviteAdminRow));
    }
    const table = h('table', { class: 'data-table' },
      h('thead', {}, h('tr', {}, ['邀请码', '归属用户', '使用情况', '备注', '创建时间', '状态', '操作'].map((t) => h('th', {}, t)))),
      tbody,
    );
    pane.replaceChildren(
      h('div', { class: 'card card-pad', style: { marginBottom: '14px' } }, createForm),
      h('div', { class: 'toolbar' }, assignBtn, h('span', { class: 'cell-sub' }, '重置个人码会先停用该用户当前未停用的邀请码。')),
      h('div', { class: 'table-card' }, h('div', { class: 'table-wrap' }, table)),
    );

    async function createInvite() {
      if (createBtn.disabled) return;
      const maxUses = parseInt(maxInput.value, 10);
      const count = parseInt(countInput.value, 10);
      if (!Number.isFinite(count) || count < 1 || count > 200) {
        toast('生成数量需在 1–200 之间', 'error');
        countInput.focus();
        return;
      }
      if (!Number.isFinite(maxUses) || maxUses < 1 || maxUses > 10000) {
        toast('最大使用次数需在 1–10000 之间', 'error');
        maxInput.focus();
        return;
      }
      const ownerVal = ownerSelect.value;
      setButtonBusy(createBtn, true, '生成邀请码', '生成中…', 'plus');
      try {
        const resp = await api('POST', '/api/admin/invite_codes', {
          note: noteInput.value.trim(),
          count,
          max_uses: maxUses,
          owner_user_id: ownerVal ? Number(ownerVal) : null,
        });
        const created = (resp && resp.codes) || [];
        toast(created.length ? `已生成邀请码 ${created[0].code}` : '邀请码已生成');
        loadPane();
      } catch (err) {
        toast(errText(err), 'error');
        setButtonBusy(createBtn, false, '生成邀请码', undefined, 'plus');
      }
    }

    function inviteAdminRow(c) {
      const label = c.disabled
        ? ['已停用', 'badge-danger']
        : c.expired
          ? ['已过期', 'badge-warn']
          : c.used_count >= c.max_uses
            ? ['已用完', 'badge-warn']
            : ['可用', 'badge-ok'];
      return h('tr', {},
        h('td', { 'data-label': '邀请码' }, h('div', { class: 'row-actions' },
          h('span', { class: 'cell-mono' }, c.code),
          h('button', {
            class: 'icon-btn',
            type: 'button',
            title: '复制邀请码',
            'aria-label': '复制邀请码',
            onclick: () => copyText(c.code, '已复制邀请码'),
          }, icon('copy', 14)),
        )),
        h('td', { 'data-label': '归属用户' }, c.owner_username ? `@${c.owner_username}` : '—'),
        h('td', { 'data-label': '使用情况' }, `${c.used_count} / ${c.max_uses}`),
        h('td', { 'data-label': '备注' }, c.note || '—'),
        h('td', { 'data-label': '创建时间' }, fullTime(c.created_at)),
        h('td', { 'data-label': '状态' }, h('span', { class: `badge ${label[1]}` }, label[0])),
        h('td', { 'data-label': '操作' }, h('div', { class: 'row-actions' },
          h('button', { class: 'btn btn-outline btn-xs', type: 'button', onclick: () => toggleInvite(c) }, icon('power', 13), c.disabled ? '启用' : '停用'),
          h('button', { class: 'btn btn-danger btn-xs', type: 'button', onclick: () => deleteInvite(c) }, icon('trash', 13), '删除'),
        )),
      );
    }

    async function toggleInvite(c) {
      try {
        await api('POST', `/api/admin/invite_codes/${encodeURIComponent(c.code)}/disable`, { disabled: !c.disabled });
        toast(c.disabled ? '邀请码已启用' : '邀请码已停用');
        loadPane();
      } catch (err) {
        toast(errText(err), 'error');
      }
    }

    async function deleteInvite(c) {
      const ok = await confirmDialog({
        title: '删除邀请码',
        message: `确定删除邀请码 ${c.code} 吗？已使用该邀请码注册的用户不受影响。`,
        confirmText: '删除',
        danger: true,
      });
      if (!ok) return;
      try {
        await api('DELETE', `/api/admin/invite_codes/${encodeURIComponent(c.code)}`);
        toast('邀请码已删除');
        loadPane();
      } catch (err) {
        toast(errText(err), 'error');
      }
    }
  }

  async function loadAnnouncementsTab(gen) {
    const data = await api('GET', '/api/admin/announcements');
    if (gen !== paneGen) return;
    const items = Array.isArray(data?.items) ? data.items : Array.isArray(data?.announcements) ? data.announcements : [];
    const title = h('input', { class: 'input', maxlength: '120', placeholder: '公告标题' });
    const message = h('textarea', { class: 'input', maxlength: '2000', rows: '4', placeholder: '公告内容' });
    const publish = h('button', { class: 'btn btn-primary btn-sm', type: 'button' }, icon('plus', 14), '发布公告');
    publish.onclick = async () => {
      if (!title.value.trim() || !message.value.trim()) { toast('请填写公告标题和内容', 'error'); return; }
      publish.disabled = true;
      try {
        const reply = await api('POST', '/api/admin/announcements', { title: title.value.trim(), message: message.value.trim(), request_id: crypto.randomUUID() });
        if (!reply || reply.ok === false) throw new Error('服务端未确认公告发布');
        toast('公告已由服务端确认发布');
        await loadPane();
      } catch (err) { toast(errText(err), 'error'); }
      finally { publish.disabled = false; }
    };
    const list = items.length ? items.map((item) => h('article', { class: 'mm-device' },
      h('div', { class: 'mm-line' }, h('strong', { class: 'mm-grow' }, item.title || '公告'), h('span', { class: 'cell-sub' }, fullTime(item.created_at || item.at))),
      h('p', { class: 'mm-note' }, item.message || item.body || '服务端未提供正文'))) : [h('div', { class: 'table-empty' }, '暂无公告')];
    pane.replaceChildren(
      h('div', { class: 'card card-pad', style: { marginBottom: '14px' } }, h('div', { class: 'form-grid' },
        h('div', { class: 'field' }, h('label', { class: 'field-label' }, '标题'), title),
        h('div', { class: 'field', style: { gridColumn: '1 / -1' } }, h('label', { class: 'field-label' }, '内容'), message),
        h('div', { class: 'form-actions', style: { gridColumn: '1 / -1' } }, publish))),
      h('div', { class: 'mm-stack' }, list),
    );
  }

  renderTabs();
  await loadPane();
}

async function renderConnections(root) {
  document.title = '连接记录 · 沐木远控控制台';
  const { content } = buildShell(root);
  const refresh = h('button', { type: 'button', class: 'btn btn-outline btn-sm', onclick: () => load() },
    icon('refresh', 15), '刷新');
  const clear = h('button', { type: 'button', class: 'btn btn-outline btn-sm', disabled: true,
    onclick: async () => {
      if (!await confirmDialog({ title: '清空网页记录', message: '将删除这个账号的全部网页记录，包括筛选以外的记录。本机副本保留。',
        confirmText: '清空', danger: true }) || !content.isConnected) return;
      await load('DELETE');
    } }, '清空网页记录');
  const pane = h('div', { class: 'connection-pane' });
  content.append(pageHead('连接记录', '仅显示 Windows 客户端手动上传的已结束记录，最多保留最近 200 条。', [refresh, clear]), pane);
  const kinds = { desktop: '远程桌面', terminal: '远程终端', file: '文件传输', rdp: 'RDP', forward: '端口转发', camera: '远程摄像头' };
  const select = (name, choices) => h('select', { class: 'input', 'aria-label': name },
    choices.map(([value, label]) => h('option', { value }, label)));
  const period = select('时间范围', [['0', '全部时间'], ['1', '近 24 小时'], ['7', '近 7 天'], ['30', '近 30 天']]);
  const route = select('连接方式', [['', '全部线路'], ['true', '直连'], ['false', '中转'], ['null', '未知线路']]);
  const kind = select('会话类型', [['', '全部类型'], ...Object.entries(kinds)]);
  const query = h('input', { type: 'search', class: 'input', 'aria-label': '搜索尾号', placeholder: '搜索设备 ID 末四位', maxlength: 4 });
  const filters = h('div', { class: 'connection-filters' }, period, route, kind, query);
  const output = h('div', { class: 'connection-output' });
  function duration(s) {
    if (s < 60) return s + ' 秒';
    if (s < 3600) return Math.floor(s / 60) + ' 分 ' + s % 60 + ' 秒';
    return Math.floor(s / 3600) + ' 小时 ' + Math.floor(s / 60) % 60 + ' 分';
  }
  function draw(records) {
    const now = new Date();
    const from = period.value === '0' ? 0 : now.getTime() - Number(period.value) * 86400000;
    const entries = records.filter((r) => r.started >= from &&
      (!route.value || String(r.direct) === route.value) && (!kind.value || r.kind === kind.value) &&
      r.tail.toLowerCase().includes(query.value.trim().toLowerCase()));
    if (!entries.length) {
      output.replaceChildren(h('div', { class: 'card empty-state' }, '没有符合筛选条件的记录'));
      return;
    }
    const metric = (label, amount, note) => h('div', { class: 'card dashboard-metric' },
      h('span', {}, label), h('strong', {}, amount), h('small', {}, note));
    const direct = entries.filter((e) => e.direct === true).length;
    const relay = entries.filter((e) => e.direct === false).length;
    const outgoing = entries.filter((e) => !e.incoming).length;
    const metrics = h('div', { class: 'device-overview' },
      metric('连接次数', entries.length + ' 次', '主控 ' + outgoing + ' 次 · 被控 ' + (entries.length - outgoing) + ' 次'),
      metric('累计连接时长', duration(entries.reduce((n, item) => n + item.seconds, 0)), '按每条记录的时长合计'),
      metric('连接方式', '直连 ' + direct + ' 次', '中转 ' + relay + ' 次 · 未知 ' + (entries.length - relay - direct) + ' 次'));
    const days = Array.from({ length: 7 }, (_, i) => {
      const day = new Date(now.getFullYear(), now.getMonth(), now.getDate() - 6 + i);
      const next = new Date(day.getFullYear(), day.getMonth(), day.getDate() + 1);
      return { label: (day.getMonth() + 1) + '/' + day.getDate(),
        count: entries.filter((r) => r.started >= day && r.started < next).length };
    });
    const peak = Math.max(1, ...days.map((d) => d.count));
    const chart = sectionCard({ icon: 'clock', title: '近 7 日连接次数', subtitle: '按筛选结果和本地开始日期统计',
      children: h('div', { class: 'connection-bars' }, days.map(({ label, count }) =>
        h('div', { class: 'connection-day' }, h('strong', {}, String(count)),
          h('div', { class: 'connection-track' }, h('div', { style: { height: (100 * count / peak) + '%' } })),
          h('span', {}, label)))) });
    const fields = ['开始时间', '设备尾号', '方向', '会话类型', '连接方式', '时长'];
    const rows = entries.map((r) => {
      const values = [fullTime(r.started / 1000), r.tail ? '•••• ' + r.tail : '已隐藏',
        r.incoming ? '被控' : '主控', kinds[r.kind], r.direct == null ? '未知' : r.direct ? '直连' : '中转', duration(r.seconds)];
      return h('tr', {}, values.map((v, i) => h('td', { 'data-label': fields[i] },
        i === 4 ? h('span', { class: 'connection-route route-' + r.direct }, v) : v)));
    });
    output.replaceChildren(metrics, chart, h('div', { class: 'card connection-list' },
      h('table', { class: 'data-table' }, h('thead', {}, h('tr', {}, fields.map((v) => h('th', {}, v)))), h('tbody', {}, rows))));
  }
  async function load(method = 'GET') {
    if (refresh.disabled) return;
    refresh.disabled = clear.disabled = true;
    pane.replaceChildren(loadingBlock('正在读取连接记录…'));
    try {
      const { records } = await api(method, '/api/console/connections');
      if (!pane.isConnected) return;
      if (!Array.isArray(records)) throw new Error('无法确认连接记录');
      if (!records.length) {
        pane.replaceChildren(h('div', { class: 'card empty-state' },
          h('h3', { class: 'empty-title' }, '暂无网页记录'),
          h('p', { class: 'empty-text' }, '在 Windows 客户端打开「连接记录」，筛选后点击上传图标。')));
        return;
      }
      clear.disabled = false;
      pane.replaceChildren(filters, output);
      filters.oninput = () => draw(records);
      draw(records);
    } catch (err) { pane.replaceChildren(errorBlock(errText(err), () => load())); }
    finally { refresh.disabled = false; }
  }
  await load();
}

/* ------------------------------------------------------------------ contributor and points pages */

function contributorStatusLabel(data) {
  const state = String(data?.effective || data?.status || 'unknown');
  return ({ online: '在线', starting: '正在上线', stopping: '正在停止', stopped: '已停止',
    offline: '离线', limited: '受限', frozen: '已冻结', unknown: '状态未知' })[state] || '状态未知';
}

async function renderContributor(root) {
  document.title = '贡献节点 · 沐木远控控制台';
  const { content } = buildShell(root);
  const refresh = h('button', { class: 'btn btn-outline btn-sm', type: 'button' }, icon('refresh', 15), '刷新');
  content.append(pageHead('贡献节点', '自愿贡献闲置上行，服务端确认后才会进入官方目录。', [refresh]));
  const body = h('div');
  content.append(body);
  let state = null;

  function metric(label, value, note) {
    return h('div', { class: 'card dashboard-metric' }, h('span', {}, label), h('strong', {}, value), h('small', {}, note));
  }
  function render(data) {
    state = data;
    const enabled = data?.enabled === true;
    const online = String(data?.effective || data?.status) === 'online';
    const status = contributorStatusLabel(data);
    const number = (...keys) => {
      for (const key of keys) {
        const value = data?.[key];
        if (typeof value === 'number' && Number.isFinite(value)) return value;
      }
      return null;
    };
    const lastHeartbeat = data?.last_heartbeat_at ?? data?.last_heartbeat ?? data?.heartbeat_at;
    const error = data?.error_code ? h('div', { class: 'alert alert-error' }, icon('alert', 16), h('span', {}, `服务端原因：${data.error_code}`)) : null;
    const toggle = h('input', { type: 'checkbox', class: 'switch-input', checked: enabled, 'aria-label': '开启贡献节点' });
    const save = h('button', { class: 'btn btn-primary btn-sm', type: 'button' }, icon('check', 15), '保存设置');
    const upload = h('input', { class: 'input', type: 'number', min: '0', max: '100000', step: '1', value: String(data?.upload_limit_mbps ?? data?.limits?.upload_limit_mbps ?? 0) });
    const monthly = h('input', { class: 'input', type: 'number', min: '0', step: '1', value: String(data?.monthly_limit_bytes ?? data?.limits?.monthly_limit_bytes ?? 0) });
    const cpu = h('input', { class: 'input', type: 'number', min: '0', max: '100', step: '1', value: String(data?.cpu_limit_percent ?? data?.limits?.cpu_limit_percent ?? 0) });
    const note = h('div', { class: 'muted-note' }, '0 表示使用服务端允许的上限。关闭后必须收到服务端停止回执，页面才会显示已停止。');
    const controls = h('div', { class: 'contributor-controls' },
      h('label', { class: 'switch-row' }, toggle, h('span', {}, '允许本机成为贡献节点')),
      h('span', { class: `badge ${online ? 'badge-ok' : enabled ? 'badge-warn' : ''}` }, status),
      h('span', { class: 'cell-sub' }, lastHeartbeat ? `最近心跳 ${relTime(lastHeartbeat)}` : '尚未收到心跳回执'),
    );
    save.onclick = async () => {
      if (save.disabled) return;
      setButtonBusy(save, true, '保存设置', '提交中…', 'check');
      try {
        const response = await api('PUT', '/api/contributor/me', {
          enabled: toggle.checked,
          upload_limit_mbps: Number(upload.value) || 0,
          monthly_limit_bytes: Number(monthly.value) || 0,
          cpu_limit_percent: Number(cpu.value) || 0,
          schedule: data?.schedule || { windows: [] },
          revision: Number.isInteger(data?.revision) ? data.revision : undefined,
          request_id: crypto.randomUUID(),
        }, { withStatus: true });
        if (![200, 202].includes(response.status) || !response.data || typeof response.data !== 'object') throw new Error('服务端未返回贡献配置回执');
        render(response.data);
        toast(response.status === 202 ? '设置已提交，等待服务端上线确认' : '贡献设置已保存');
      } catch (err) {
        toast(err.status === 409 ? '配置已被其他会话修改，请刷新后再保存' : errText(err), 'error');
      } finally { setButtonBusy(save, false, '保存设置', undefined, 'check'); }
    };
    const selfTest = h('button', { class: 'btn btn-outline btn-sm', type: 'button', disabled: !enabled }, icon('globe', 14), '发起真实自检');
    selfTest.onclick = () => toast('真实带宽自检由 Windows 贡献节点发起，网页不会伪造 loopback 数字。', 'info');
    body.replaceChildren(
      ...(error ? [error] : []),
      h('div', { class: 'card card-pad contributor-hero' },
        h('div', { class: 'card-head' }, h('div', { class: 'card-head-icon' }, icon('globe', 18)), h('div', {}, h('h3', { class: 'card-title' }, '贡献节点状态'), h('p', { class: 'card-sub' }, '只显示服务端回执，开启并不等于已经在线。'))),
        controls,
        h('div', { class: 'form-grid contributor-form' },
          h('div', { class: 'field' }, h('label', { class: 'field-label' }, '上行带宽上限（Mbps）'), upload),
          h('div', { class: 'field' }, h('label', { class: 'field-label' }, '每月流量上限（字节）'), monthly),
          h('div', { class: 'field' }, h('label', { class: 'field-label' }, 'CPU 上限（百分比）'), cpu),
          h('div', { class: 'field contributor-actions' }, note, h('div', { class: 'form-actions' }, selfTest, save)),
        ),
      ),
      h('div', { class: 'device-overview' },
        metric('今日贡献流量', number('today_bytes', 'today_transferred_bytes') == null ? '未知' : `${number('today_bytes', 'today_transferred_bytes').toLocaleString()} B`, '服务端计量'),
        metric('本月贡献流量', number('month_bytes', 'month_transferred_bytes', 'transferred') == null ? '未知' : `${number('month_bytes', 'month_transferred_bytes', 'transferred').toLocaleString()} B`, '服务端计量'),
        metric('今日赚取积分', number('today_points', 'points_today') == null ? '未知' : `${number('today_points', 'points_today').toLocaleString()} 分`, '服务端账本'),
        metric('当前使用人数', number('active_users', 'active_count') == null ? '未知' : String(number('active_users', 'active_count')), '仅显示数量，不显示身份'),
      ),
    );
  }
  async function load() {
    refresh.disabled = true;
    body.replaceChildren(loadingBlock('正在读取贡献节点状态…'));
    try {
      const data = await api('GET', '/api/contributor/me');
      if (!data || typeof data !== 'object') throw new Error('服务端未返回贡献节点状态');
      render(data);
    } catch (err) { body.replaceChildren(errorBlock(errText(err), load)); }
    finally { refresh.disabled = false; }
  }
  refresh.onclick = load;
  await load();
}

async function renderPoints(root) {
  document.title = '积分中心 · 沐木远控控制台';
  const { content } = buildShell(root);
  const refresh = h('button', { class: 'btn btn-outline btn-sm', type: 'button' }, icon('refresh', 15), '刷新');
  content.append(pageHead('积分中心', '余额、服务端账本和可兑换产品均以生产接口回执为准。', [refresh]));
  const body = h('div');
  content.append(body);
  async function load() {
    refresh.disabled = true;
    body.replaceChildren(loadingBlock('正在读取积分账本…'));
    try {
      const [rawBalance, rawLedger, rawProducts] = await Promise.all([
        api('GET', '/api/points/balance'),
        api('GET', '/api/points/ledger'),
        api('GET', '/api/points/products').catch(() => null),
      ]);
      const balance = rawBalance && typeof rawBalance === 'object'
        ? { ...rawBalance,
            balance_points: rawBalance.balance_points ?? rawBalance.balance ??
              rawBalance.points ?? rawBalance.available_points,
            reserved_points: rawBalance.reserved_points ?? rawBalance.reserved ?? 0,
            rules_revision: rawBalance.rules_revision ?? rawBalance.rule_version ??
              rawBalance.revision }
        : rawBalance;
      const ledger = rawLedger && typeof rawLedger === 'object'
        ? { ...rawLedger, items: rawLedger.items ?? rawLedger.ledger ?? rawLedger.entries,
            observed_at: rawLedger.observed_at ?? rawLedger.at }
        : rawLedger;
      if (ledger && !Array.isArray(ledger.items) && Array.isArray(ledger.data)) {
        ledger.items = ledger.data;
      }
      const products = rawProducts && typeof rawProducts === 'object'
        ? (Array.isArray(rawProducts.products) ? rawProducts.products :
          Array.isArray(rawProducts.items) ? rawProducts.items :
            Array.isArray(rawProducts.data) ? rawProducts.data : [])
        : [];
      if (!balance || typeof balance !== 'object' || !Array.isArray(ledger?.items)) throw new Error('服务端未返回完整积分回执');
      const items = ledger.items;
      const rows = items.length ? items.map((row) => h('tr', {},
        h('td', { 'data-label': '时间' }, fullTime(row.at || row.created_at)),
        h('td', { 'data-label': '连接' }, row.connection_id || row.ledger_id || '—'),
        h('td', { 'data-label': '方向' }, displayLedgerText(row.kind, '异常')),
        h('td', { 'data-label': '积分' }, formatPoints(row.points)),
        h('td', { 'data-label': '路线' }, displayLedgerText(row.route)),
        h('td', { 'data-label': '状态' }, displayLedgerText(row.status)),
      )) : [h('tr', {}, h('td', { colspan: '6' }, h('div', { class: 'table-empty' }, '暂无积分流水')))];
      const value = balance.balance_points == null ? '状态未知' : `${formatPoints(balance.balance_points)} 分`;
      body.replaceChildren(
        h('div', { class: 'device-overview' },
          h('div', { class: 'card dashboard-metric points-primary' }, h('span', {}, '可用余额'), h('strong', {}, value), h('small', {}, balance.observed_at ? `回读于 ${fullTime(balance.observed_at)}` : '服务端未提供时间')),
          h('div', { class: 'card dashboard-metric' }, h('span', {}, '冻结中'), h('strong', {}, balance.reserved_points == null ? '未知' : `${formatPoints(balance.reserved_points)} 分`), h('small', {}, '服务端保留积分')),
          h('div', { class: 'card dashboard-metric' }, h('span', {}, '规则版本'), h('strong', {}, balance.rules_revision ?? '未知'), h('small', {}, '由服务端决定汇率')),
        ),
        h('div', { class: 'card card-pad' }, h('div', { class: 'card-head' }, h('div', { class: 'card-head-icon' }, icon('stars', 18)), h('div', {}, h('h3', { class: 'card-title' }, '积分流水'), h('p', { class: 'card-sub' }, `服务端回执 ${items.length} 条，连接引用使用不透明 ID。`))), h('div', { class: 'table-wrap' }, h('table', { class: 'data-table' }, h('thead', {}, h('tr', {}, ['时间', '连接', '方向', '积分', '路线', '状态'].map((x) => h('th', {}, x)))), h('tbody', {}, rows)))),
        h('div', { class: 'card card-pad points-products' }, h('div', { class: 'card-head' }, h('div', { class: 'card-head-icon' }, icon('gift', 18)), h('div', {}, h('h3', { class: 'card-title' }, '可兑换流量'), h('p', { class: 'card-sub' }, rawProducts ? '商品和价格来自服务端回执。' : '服务端未返回兑换商品。'))), products.length ? h('div', { class: 'product-grid' }, products.map((p) => h('div', { class: 'product-card' }, h('strong', {}, p.name || p.title || p.id || '服务端商品'), h('span', {}, `${Number(p.cost_points ?? p.points ?? 0).toLocaleString()} 分 · ${Number(p.grant?.traffic_bytes ?? p.traffic_bytes ?? 0).toLocaleString()} B`)))) : h('div', { class: 'table-empty' }, '暂无可兑换商品')),
      );
    } catch (err) { body.replaceChildren(errorBlock(errText(err), load)); }
    finally { refresh.disabled = false; }
  }
  refresh.onclick = load;
  await load();
}

async function renderRelays(root) {
  document.title = '共享中转 · 沐木远控控制台';
  const { content } = buildShell(root);
  const admin = session.user.is_admin;
  const pane = h('div', { class: 'relay-pane' });
  const refresh = h('button', { class: 'btn btn-outline btn-sm', type: 'button', onclick: load }, icon('refresh', 15), '刷新');
  const add = h('button', { class: 'btn btn-primary btn-sm', type: 'button', onclick: submit }, icon('plus', 15), '贡献节点');
  content.append(pageHead('共享中转', '直连失败后，双方均允许共享中转时才会尝试已核准的节点。', [refresh, add]), pane);
  const labels = { pending: '待审核', approved: '已核准', paused: '已暂停', withdrawn: '已撤回' };

  function submit() {
    const label = h('input', { class: 'input', maxlength: 40, placeholder: '节点名称', 'aria-label': '节点名称' });
    const endpoint = h('input', { class: 'input', placeholder: '公网 IPv4:端口', 'aria-label': '中转地址' });
    const alert = h('div', { class: 'alert alert-error', hidden: true });
    const save = h('button', { class: 'btn btn-primary', type: 'button' }, '提交审核');
    const modal = openModal({
      title: '贡献自己的中转', icon: 'globe',
      subtitle: '请确保你有权共享此地址与带宽。核准并开始上报后，节点地址将对客户端公开。',
      body: h('div', { class: 'relay-pane' }, label, endpoint, alert),
      footer: [save],
    });
    save.onclick = async () => {
      save.disabled = true;
      try {
        const data = await api('POST', '/api/console/relays', { label: label.value.trim(), endpoint: endpoint.value.trim() });
        if (!content.isConnected) return;
        if (!data.report_token || !data.id) throw new Error('服务器未返回节点上报凭证');
        modal.close();
        const info = openModal({
          title: '节点已登记，等待审核', icon: 'key',
          subtitle: '上报凭证仅显示一次，请在节点上单独保存。不要把账号密码或设备密钥交给节点。',
          body: h('div', { class: 'relay-pane' },
            h('span', {}, '节点编号 ' + data.id),
            h('input', { class: 'input', readonly: true, value: data.report_token, 'aria-label': '节点上报凭证' })),
        });
        addCleanup(info.close);
        await load();
      } catch (err) { showAlert(alert, errText(err)); }
      finally { save.disabled = false; }
    };
    addCleanup(modal.close);
  }

  async function change(node, status) {
    const revoke = status === 'withdrawn';
    const action = revoke ? '撤回' : status === 'approved' ? '核准' : '暂停';
    if (!await confirmDialog({ title: action + '节点', confirmText: action, danger: revoke,
      message: node.label + ' · ' + node.endpoint + (revoke ? '。撤回后上报凭证也会失效。'
        : status === 'approved' ? '。请先核实所有权、网络地址与中转配置。' : '。新连接将停止选用此节点。') })) return;
    if (!content.isConnected) return;
    try {
      const data = revoke ? await api('DELETE', '/api/console/relays/' + node.id)
        : await api('POST', '/api/admin/relays/' + node.id + '/status', { status });
      if (!data.ok) throw new Error('服务器未确认操作');
      await load();
    } catch (err) { toast(errText(err), 'error'); }
  }

  function table(data, review) {
    const fields = ['节点名称', '中转地址', '审批状态', '本机中转端口', '上次上报', '累计转发', '操作'];
    const rows = data.nodes.map((node) => {
      const active = node.status === 'approved';
      const status = review ? (active ? 'paused' : 'approved') : 'withdrawn';
      const button = node.status === 'withdrawn' ? '—' : h('button', {
        class: 'btn btn-outline btn-xs', type: 'button', onclick: () => change(node, status),
      }, review ? (active ? '暂停' : '核准') : '撤回');
      const health = node.status === 'withdrawn' || node.hbbr_reachable == null ? '未检测'
        : data.server_time - node.last_report > 90 ? '上报过期'
        : node.hbbr_reachable === 1 ? '可连接' : '连接失败';
      const values = [node.label, node.endpoint, labels[node.status] || '未知', health,
        node.last_report ? fullTime(node.last_report) : '暂无上报',
        node.last_report ? Number(node.transferred).toLocaleString() + ' B' : '—', button];
      return h('tr', {}, values.map((v, i) => h('td', { 'data-label': fields[i] }, v)));
    });
    return sectionCard({
      icon: review ? 'shield' : 'globe', title: review ? '节点审核' : '我的贡献',
      subtitle: '端口状态为本次刷新时节点自报的本机 TCP 检测结果。公网可用性需由客户端实测。',
      children: rows.length ? h('div', { class: 'table-wrap' }, h('table', { class: 'data-table' },
        h('thead', {}, h('tr', {}, fields.map((v) => h('th', {}, v)))), h('tbody', {}, rows)))
        : h('p', { class: 'page-sub' }, review ? '暂无节点登记' : '还没有贡献节点'),
    });
  }

  async function load() {
    if (refresh.disabled || !content.isConnected) return;
    refresh.disabled = true;
    try {
      const data = await api('GET', '/api/console/relays');
      const review = admin ? await api('GET', '/api/admin/relays') : null;
      if (!content.isConnected) return;
      pane.replaceChildren(sectionCard({
        icon: 'shield', title: '官方中转', subtitle: '客户端按实际 TCP 建连耗时选路。这里列出控制台已配置的地址。',
        children: h('div', { class: 'chip-row' }, data.official.length
          ? data.official.map((ip) => h('span', { class: 'stat-chip' }, ip))
          : h('span', { class: 'page-sub' }, '控制台未下发地址，客户端使用内置中转。')),
      }), table(data, false));
      if (review) pane.append(table(review, true));
    } catch (err) { pane.replaceChildren(errorBlock(errText(err), load)); }
    finally { refresh.disabled = false; }
  }
  pane.append(loadingBlock('正在加载中转节点…'));
  await load();
}

/* ------------------------------------------------------------------ routing */

// Some deployments serve the console's history fallback at /remote/.
// Mount the standalone entry point without accepting another SPA fallback.
async function renderRemote(root, { seq }) {
  const response = await fetch(`/remote/index.html?v=${REMOTE_ASSET_VERSION}`, { cache: 'no-store', redirect: 'error' });
  if (!response.ok || !/^text\/html(?:;|$)/i.test(response.headers.get('Content-Type') || '')) {
    throw new Error('远程桌面入口不可用，请检查 /remote/index.html 的部署和文件类型。');
  }
  const entry = new DOMParser().parseFromString(await response.text(), 'text/html');
  const mount = entry.querySelector('main#remote-app');
  if (!mount || entry.getElementById('app')) throw new Error('远程桌面入口返回了其他页面，请检查 /remote/ 路由。');
  if (seq !== renderSeq) return;

  const styles = document.querySelectorAll('link[rel="stylesheet"][href^="/css/"]');
  const css = h('link', { rel: 'stylesheet', href: `/remote/remote.css?v=${REMOTE_ASSET_VERSION}` });
  addCleanup(() => {
    css.remove();
    styles.forEach(link => { link.disabled = false; });
  });
  await new Promise((resolve, reject) => {
    css.onerror = () => reject(new Error('远程桌面样式加载失败，请检查 /remote/remote.css。'));
    css.onload = () => css.sheet?.cssRules.length ? resolve() : css.onerror();
    document.head.append(css);
  });
  if (seq !== renderSeq) return;
  document.title = entry.title;
  const remote = document.importNode(mount, true);
  root.replaceChildren(remote);
  try {
    const { mountRemote } = await import(`/remote/src/page.js?v=${REMOTE_ASSET_VERSION}`);
    if (seq !== renderSeq) return;
    addCleanup(mountRemote(remote));
  } catch (err) {
    throw new Error('远程桌面模块加载失败，请检查 /remote/src/page.js 及其依赖。', { cause: err });
  }
  styles.forEach(link => { link.disabled = true; });
}

const ROUTES = {
  '/login': { render: renderLogin, public: true },
  '/register': { render: renderRegister, public: true },
  '/': { render: renderDevices },
  '/devices': { render: renderDevices },
  '/remote': { render: renderRemote },
  '/connections': { render: renderConnections },
  '/contributor': { render: renderContributor },
  '/points': { render: renderPoints },
  '/relays': { render: renderRelays },
  '/ab': { render: renderAddressBook },
  '/account': { render: renderAccount },
  '/admin': { render: renderAdmin, admin: true },
};

async function render() {
  const seq = ++renderSeq;
  runCleanup();
  const path = normalizePath(location.pathname);
  const route = ROUTES[path];

  if (!route) {
    navigate(session.user ? '/' : '/login', { replace: true });
    return;
  }
  if (!session.user && !route.public) {
    navigate(loginTarget(), { replace: true });
    return;
  }
  if (session.user && route.public) {
    afterLogin(true);
    return;
  }
  if (route.admin && !(session.user && session.user.is_admin)) {
    toast('没有管理员权限', 'error');
    navigate('/', { replace: true });
    return;
  }

  try {
    await route.render(appEl, { seq });
  } catch (err) {
    if (seq !== renderSeq) return;
    console.error(err);
    appEl.replaceChildren(h('div', { class: 'fatal-error' }, `页面加载失败：${(err && err.message) || err}`));
  }
}

async function boot() {
  try {
    session.config = await api('GET', '/api/config', undefined, { auth: false });
  } catch (_) {
    session.config = {
      site_name: '沐木远控',
      public_url: 'https://desk.521015.xyz',
      dev_mode: false,
      turnstile_site_key: '',
      turnstile_required: false,
      register_domains: ['gmail.com', 'qq.com'],
      password_min_length: 8,
    };
  }
  if (session.token) {
    try {
      session.user = await api('POST', '/api/currentUser', { id: '', uuid: '' }, { skipUnauthorized: true });
    } catch (err) {
      if (err && (err.status === 401 || err.status === 400)) clearToken();
      session.user = null;
    }
  }
  render();
}

onUnauthorized(() => {
  session.user = null;
  if (normalizePath(location.pathname) !== '/login') {
    toast('登录状态已失效，请重新登录', 'error');
    navigate(loginTarget(), { replace: true });
  }
});

boot();
