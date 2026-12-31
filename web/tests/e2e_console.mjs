#!/usr/bin/env node
// MuMuDesk console end-to-end UI flow + screenshots, driven through headless
// Chrome's DevTools protocol (no npm dependencies; Node 22+ / Node 26).
//
// Usage (against a fresh dev server started with MUMUDESK_DEV_MODE=1):
//   node tests/e2e_console.mjs --base http://127.0.0.1:8787 \
//        --db <path to dev.db> --out docs/screenshots \
//        --admin-email admin@mumudesk.test --admin-password admin-password
//
// The script registers a user through the UI (email code shown in dev mode),
// logs in, simulates device heartbeats, adds/deletes address book entries,
// changes the password, visits every admin tab and captures desktop + mobile
// screenshots. Exits non-zero if any step fails.

import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawn } from 'node:child_process';
import { DatabaseSync } from 'node:sqlite';

const args = {};
for (let i = 2; i < process.argv.length; i++) {
  const a = process.argv[i];
  if (a.startsWith('--')) {
    const key = a.slice(2);
    const next = process.argv[i + 1];
    if (next === undefined || next.startsWith('--')) args[key] = true;
    else { args[key] = next; i++; }
  }
}
const BASE = (args.base || 'http://127.0.0.1:8787').replace(/\/$/, '');
const OUT_DIR = path.resolve(args.out || path.join(import.meta.dirname, '..', 'docs', 'screenshots'));
const DB_PATH = args.db || '';
const ADMIN_EMAIL = args['admin-email'] || 'admin@mumudesk.test';
const ADMIN_PASSWORD = args['admin-password'] || 'admin-password';
const TEST_EMAIL = args['test-email'] || 'mumudesk.test1@gmail.com';
const TEST_PASSWORD = args['test-password'] || 'test-password';
const NEW_PASSWORD = args['new-password'] || 'E2ePassNew5678';

fs.mkdirSync(OUT_DIR, { recursive: true });

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

const shots = [];
const failures = [];
const checks = [];
function check(cond, message) {
  if (cond) {
    checks.push(message);
    console.log('  [ok]', message);
  } else {
    failures.push(message);
    console.log('  [FAIL]', message);
  }
}

/* -------------------------------------------------------------- Chrome + CDP */

function findChrome() {
  const candidates = [
    args.chrome,
    'C:/Program Files/Google/Chrome/Application/chrome.exe',
    'C:/Program Files (x86)/Google/Chrome/Application/chrome.exe',
    'C:/Program Files (x86)/Microsoft/Edge/Application/msedge.exe',
    '/usr/bin/google-chrome',
    '/usr/bin/chromium',
    '/usr/bin/chromium-browser',
  ].filter(Boolean);
  for (const c of candidates) {
    if (fs.existsSync(c)) return c;
  }
  throw new Error('Chrome/Edge not found; pass --chrome <path>');
}

class CDP {
  constructor(wsUrl) {
    this.wsUrl = wsUrl;
    this.nextId = 1;
    this.pending = new Map();
  }
  open() {
    return new Promise((resolve, reject) => {
      this.ws = new WebSocket(this.wsUrl);
      this.ws.onopen = () => resolve();
      this.ws.onerror = () => reject(new Error('CDP websocket error'));
      this.ws.onmessage = (ev) => {
        let msg;
        try { msg = JSON.parse(typeof ev.data === 'string' ? ev.data : Buffer.from(ev.data).toString('utf8')); } catch { return; }
        if (msg.id && this.pending.has(msg.id)) {
          const { resolve: res, reject: rej } = this.pending.get(msg.id);
          this.pending.delete(msg.id);
          if (msg.error) rej(new Error(msg.error.message || JSON.stringify(msg.error)));
          else res(msg.result);
        }
      };
    });
  }
  send(method, params = {}, timeoutMs = 30000) {
    const id = this.nextId++;
    return new Promise((resolve, reject) => {
      const timer = setTimeout(() => {
        if (this.pending.has(id)) {
          this.pending.delete(id);
          reject(new Error(`CDP timeout: ${method}`));
        }
      }, timeoutMs);
      this.pending.set(id, {
        resolve: (v) => { clearTimeout(timer); resolve(v); },
        reject: (e) => { clearTimeout(timer); reject(e); },
      });
      this.ws.send(JSON.stringify({ id, method, params }));
    });
  }
  close() {
    try { this.ws.close(); } catch { /* ignore */ }
  }
}

async function launchBrowser() {
  const chromePath = findChrome();
  const profile = fs.mkdtempSync(path.join(os.tmpdir(), 'mumudesk-e2e-chrome-'));
  const child = spawn(chromePath, [
    '--headless=new',
    '--disable-gpu',
    '--hide-scrollbars',
    '--no-first-run',
    '--no-default-browser-check',
    '--disable-extensions',
    '--remote-debugging-port=0',
    `--user-data-dir=${profile}`,
    '--window-size=1440,1000',
    'about:blank',
  ], { stdio: 'ignore' });
  const portFile = path.join(profile, 'DevToolsActivePort');
  let port = null;
  for (let i = 0; i < 150; i++) {
    if (fs.existsSync(portFile)) {
      const lines = fs.readFileSync(portFile, 'utf8').split(/\r?\n/);
      if (lines[0]) { port = Number(lines[0]); break; }
    }
    await sleep(100);
  }
  if (!port) throw new Error('Chrome DevTools port not found');
  let targets = [];
  for (let i = 0; i < 60; i++) {
    try {
      const res = await fetch(`http://127.0.0.1:${port}/json/list`);
      targets = await res.json();
      if (targets.some((t) => t.type === 'page')) break;
    } catch { /* retry */ }
    await sleep(150);
  }
  const page = targets.find((t) => t.type === 'page');
  if (!page) throw new Error('No page target');
  const cdp = new CDP(page.webSocketDebuggerUrl);
  await cdp.open();
  await cdp.send('Page.enable');
  await cdp.send('Runtime.enable');
  return { child, cdp, profile };
}

/* -------------------------------------------------------------- page helpers */

function makePage(cdp) {
  async function evaluate(expression) {
    const res = await cdp.send('Runtime.evaluate', {
      expression,
      awaitPromise: true,
      returnByValue: true,
      userGesture: true,
    });
    if (res.exceptionDetails) {
      const ex = res.exceptionDetails.exception;
      const desc = (ex && ex.description) || res.exceptionDetails.text || 'evaluation failed';
      throw new Error(`page error: ${desc} | expr: ${expression.slice(0, 160)}`);
    }
    return res.result ? res.result.value : undefined;
  }

  async function waitFor(expression, label = expression, timeout = 12000) {
    const start = Date.now();
    while (Date.now() - start < timeout) {
      try {
        const ok = await evaluate(`Boolean(${expression})`);
        if (ok) return true;
      } catch { /* page may be navigating */ }
      await sleep(120);
    }
    throw new Error(`waitFor timeout: ${label}`);
  }

  async function navigate(url) {
    await cdp.send('Page.navigate', { url });
    await sleep(150);
    await waitFor("document.readyState === 'complete'", 'document ready', 15000);
    await sleep(200);
  }

  async function setViewport(width, height, mobile = false) {
    await cdp.send('Emulation.setDeviceMetricsOverride', {
      width,
      height,
      deviceScaleFactor: 1,
      mobile,
      screenWidth: width,
      screenHeight: height,
    });
    await sleep(250);
  }

  async function screenshot(name, { fullPage = false } = {}) {
    let params = { format: 'png' };
    if (fullPage) {
      const metrics = await cdp.send('Page.getLayoutMetrics');
      const size = metrics.cssContentSize || metrics.contentSize;
      params = {
        format: 'png',
        captureBeyondViewport: true,
        clip: { x: 0, y: 0, width: Math.ceil(size.width), height: Math.ceil(size.height), scale: 1 },
      };
    }
    const res = await cdp.send('Page.captureScreenshot', params);
    fs.writeFileSync(path.join(OUT_DIR, name), Buffer.from(res.data, 'base64'));
    shots.push(name);
    console.log('  [shot]', name);
  }

  async function click(selector) {
    const ok = await evaluate(`(() => { const el = document.querySelector(${JSON.stringify(selector)}); if (!el) return false; el.click(); return true; })()`);
    if (!ok) throw new Error(`click: selector not found: ${selector}`);
  }

  async function clickByText(text, selector = 'button') {
    const needle = text.replace(/\s+/g, '');
    const ok = await evaluate(`(() => {
      const els = [...document.querySelectorAll(${JSON.stringify(selector)})];
      const el = els.find((e) => (e.textContent || '').replace(/\\s+/g, '').includes(${JSON.stringify(needle)}));
      if (!el) return false;
      el.click();
      return true;
    })()`);
    if (!ok) throw new Error(`clickByText: not found "${text}" in ${selector}`);
  }

  async function typeInto(selector, value) {
    const ok = await evaluate(`(() => {
      const el = document.querySelector(${JSON.stringify(selector)});
      if (!el) return false;
      const proto = el instanceof HTMLSelectElement ? HTMLSelectElement.prototype
        : el instanceof HTMLTextAreaElement ? HTMLTextAreaElement.prototype : HTMLInputElement.prototype;
      const setter = Object.getOwnPropertyDescriptor(proto, 'value').set;
      setter.call(el, ${JSON.stringify(value)});
      el.dispatchEvent(new Event('input', { bubbles: true }));
      el.dispatchEvent(new Event('change', { bubbles: true }));
      return true;
    })()`);
    if (!ok) throw new Error(`typeInto: selector not found: ${selector}`);
  }

  async function textOf(selector) {
    return evaluate(`(document.querySelector(${JSON.stringify(selector)}) || {}).textContent || ''`);
  }

  async function pathIs(pathname) {
    return evaluate(`location.pathname === ${JSON.stringify(pathname)}`);
  }

  async function assertNoOverflow(label) {
    const res = await evaluate(`({ sw: document.documentElement.scrollWidth, bsw: document.body.scrollWidth, iw: window.innerWidth })`);
    check(res.sw <= res.iw + 1 && res.bsw <= res.iw + 1, `${label}: 无横向滚动 (scrollWidth=${res.sw}, innerWidth=${res.iw})`);
  }

  return { evaluate, waitFor, navigate, setViewport, screenshot, click, clickByText, typeInto, textOf, pathIs, assertNoOverflow };
}

/* -------------------------------------------------------------- API helpers */

async function apiCall(method, pathname, body, token) {
  const headers = { Accept: 'application/json' };
  if (body !== undefined) headers['Content-Type'] = 'application/json';
  if (token) headers.Authorization = `Bearer ${token}`;
  const res = await fetch(BASE + pathname, {
    method,
    headers,
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  const text = await res.text();
  let data = null;
  try { data = JSON.parse(text); } catch { /* not json */ }
  if (!res.ok) throw new Error(`API ${method} ${pathname} -> ${res.status}: ${text}`);
  return data;
}

function backdateDevice(deviceId, ageSeconds) {
  if (!DB_PATH) return false;
  const db = new DatabaseSync(DB_PATH);
  try {
    const stmt = db.prepare('UPDATE devices SET last_seen = ?, last_sysinfo = ? WHERE id = ?');
    const ts = Math.floor(Date.now() / 1000) - ageSeconds;
    stmt.run(ts, ts, deviceId);
    return true;
  } finally {
    db.close();
  }
}

/* -------------------------------------------------------------- main flow */

async function main() {
  console.log(`MuMuDesk console e2e against ${BASE}`);
  console.log(`screenshots -> ${OUT_DIR}`);

  // 0) Admin-side setup through the API (same endpoints the console uses).
  const adminLogin = await apiCall('POST', '/api/login', {
    username: ADMIN_EMAIL, password: ADMIN_PASSWORD, type: 'account', autoLogin: true,
  });
  const adminToken = adminLogin.access_token;
  if (!adminToken) throw new Error('admin login failed (check --admin-email/--admin-password)');
  const userList0 = await apiCall('GET', '/api/admin/users', undefined, adminToken);
  if (userList0.users.some((u) => u.email === TEST_EMAIL.toLowerCase())) {
    throw new Error(`test user ${TEST_EMAIL} already exists; run against a fresh dev database`);
  }
  const inviteResp = await apiCall('POST', '/api/admin/invite_codes', {
    note: 'e2e 注册邀请码', max_uses: 1, owner_user_id: adminLogin.user.id,
  }, adminToken);
  const inviteCode = inviteResp.codes[0].code;
  console.log('  invite code for registration:', inviteCode);

  const { child, cdp, profile } = await launchBrowser();
  const page = makePage(cdp);

  try {
    await page.setViewport(1440, 1000, false);

    // 1) Login page
    await page.navigate(`${BASE}/login`);
    await page.waitFor("document.querySelector('.auth-card')", 'login card');
    await page.screenshot('01-login-desktop.png');

    // 2) Register page
    await page.clickByText('立即注册', 'a');
    await page.waitFor("location.pathname === '/register' && document.querySelector('#reg-email')", 'register page');
    await page.screenshot('02-register-desktop.png');

    // 3) Registration flow (email code + invite code)
    await page.typeInto('#reg-email', TEST_EMAIL);
    await page.clickByText('获取验证码', 'button');
    await page.waitFor("document.querySelector('.dev-hint') && !document.querySelector('.dev-hint').hidden", 'dev hint with code', 15000);
    const devHintText = await page.textOf('.dev-hint');
    const codeMatch = devHintText.match(/(\d{6})/);
    if (!codeMatch) throw new Error(`could not read dev code from: ${devHintText}`);
    const emailCode = codeMatch[1];
    console.log('  dev email code:', emailCode);
    await page.screenshot('03-register-code-sent.png');

    await page.typeInto('#reg-code', emailCode);
    await page.typeInto('#reg-password', TEST_PASSWORD);
    await page.typeInto('#reg-confirm', TEST_PASSWORD);
    await page.typeInto('#reg-invite', inviteCode);
    await page.clickByText('注册', 'button[type=submit]');
    await page.waitFor("location.pathname === '/login'", 'redirect to login after register', 15000);
    await page.waitFor("document.querySelector('#login-email') && document.querySelector('#login-email').value.length > 0", 'prefilled email');
    await page.screenshot('04-after-register-login.png');

    // 4) Login through the UI
    await page.typeInto('#login-password', TEST_PASSWORD);
    await page.clickByText('登录', 'button[type=submit]');
    await page.waitFor("location.pathname === '/' && document.querySelector('.page-title')", 'dashboard after login', 15000);
    await page.waitFor("document.querySelector('.empty-state, .device-grid')", 'dashboard content');
    await page.screenshot('05-dashboard-empty.png');

    // 5) Simulate the MuMuDesk client reporter (Bearer sysinfo + heartbeat)
    const simResult = await page.evaluate(`(async () => {
      const token = localStorage.getItem('mumudesk_console_token');
      const headers = { 'Content-Type': 'application/json', Authorization: 'Bearer ' + token };
      const sysinfo = await fetch('/api/sysinfo', { method: 'POST', headers, body: JSON.stringify({
        id: '998877665', uuid: 'ZTJlLXV1aWQtMQ==', version: '1.0.0', hostname: 'MuMu-Studio-Desktop',
        os: 'Windows 11', cpu: 'x64', memory: 16,
      }) }).then((r) => r.text());
      const hb1 = await fetch('/api/heartbeat', { method: 'POST', headers, body: JSON.stringify({
        id: '998877665', uuid: 'ZTJlLXV1aWQtMQ==', ver: 1000000000, modified_at: 0,
      }) }).then((r) => r.status);
      const sysinfo2 = await fetch('/api/sysinfo', { method: 'POST', headers, body: JSON.stringify({
        id: '112233445', uuid: 'ZTJlLXV1aWQtMg==', version: '1.0.0', hostname: 'Home-Laptop',
        os: 'Windows 10', cpu: 'x64', memory: 8,
      }) }).then((r) => r.text());
      const hb2 = await fetch('/api/heartbeat', { method: 'POST', headers, body: JSON.stringify({
        id: '112233445', uuid: 'ZTJlLXV1aWQtMg==', ver: 1000000000, modified_at: 0,
      }) }).then((r) => r.status);
      return { sysinfo, hb1, sysinfo2, hb2 };
    })()`);
    check(simResult.sysinfo === 'SYSINFO_UPDATED', '客户端上报 /api/sysinfo 返回 SYSINFO_UPDATED');
    check(simResult.hb1 === 200 && simResult.hb2 === 200, '客户端心跳 /api/heartbeat 返回 200');
    const backdated = backdateDevice('112233445', 7200);
    console.log('  backdated second device:', backdated);
    await page.navigate(`${BASE}/`);
    await page.waitFor("document.querySelectorAll('.device-card').length === 2", 'two device cards', 15000);
    await page.screenshot('06-dashboard-devices.png');
    await page.typeInto('.device-tools input', '112 233');
    check(await page.evaluate("document.querySelectorAll('.device-card').length === 1 && document.querySelector('.id-mono').textContent.replaceAll(' ', '') === '112233445'"), '按带空格的 ID 筛选设备');
    await page.typeInto('.device-tools input', '');
    const reports = "[...document.querySelectorAll('.status-pill')].map(p => p.textContent.trim()).join(',')";
    check(await page.evaluate(reports) === '近期上报,上报超时', '设备卡片按最近上报区分状态');
    await cdp.send('Network.enable');
    await cdp.send('Network.setBlockedURLs', { urls: ['*/api/console/devices'] });
    try {
      await page.clickByText('刷新', 'button');
      await page.waitFor("!document.querySelector('.device-card.is-online')", 'stale status cleared');
      check(await page.evaluate(reports) === '状态未知,状态未知', '刷新失败保留设备并清除上次的绿色标记');
    } finally {
      await cdp.send('Network.setBlockedURLs', { urls: [] });
    }
    await page.clickByText('刷新', 'button');
    await page.waitFor("document.querySelector('.device-card.is-online')", 'device reports recovered');
    check(await page.evaluate(reports) === '近期上报,上报超时', '连接恢复后回读两台设备的上报状态');

    // Device detail modal (copy ID + connection guide)
    await page.click('.device-card');
    await page.waitFor("document.querySelector('.modal .detail-id-value')", 'device detail modal');
    const detailText = await page.textOf('.modal');
    check(detailText.includes('如何连接这台设备') && detailText.includes('复制设备 ID'), '设备详情弹窗包含复制 ID 与连接说明');
    await page.screenshot('07-device-detail-modal.png');
    await page.click('.modal-close');
    await page.waitFor("!document.querySelector('.modal-scrim')", 'modal closed');

    await page.click('a.nav-item[href="/connections"]');
    await page.waitFor("document.querySelector('.connection-pane .empty-state')", 'empty web history');
    const imported = await page.evaluate(`(async () => {
      const records = [true, false, null].map((direct, i) => ({
        key: String(i + 1).repeat(32), tail: ['7665','3445',''][i], direct,
        started: Date.now() - (i * 86400000 + 3600000), seconds: 60 * (i + 1),
        incoming: i === 2, kind: ['desktop','file','terminal'][i],
      }));
      const r = await fetch('/api/console/connections', { method: 'POST',
        headers: { 'Content-Type': 'application/json', Authorization: 'Bearer ' + localStorage.getItem('mumudesk_console_token') },
        body: JSON.stringify({ records }) });
      return r.ok && (await r.json()).records.length === 3;
    })()`);
    check(imported, '上传的三条连接记录可由同一账号读取');
    await page.clickByText('刷新', 'button');
    await page.waitFor("document.querySelectorAll('.connection-list tbody tr').length === 3", 'three connections');
    check((await page.textOf('.connection-output')).includes('未知 1 次'), '未报告的线路不计入直连或中转');
    await page.waitFor("!document.querySelector('#toasts .toast')", 'device refresh notices have expired');
    await page.screenshot('connections-desktop.png');
    await page.typeInto('.connection-filters input', '3445');
    check((await page.textOf('.connection-list')).includes('文件传输') &&
      !(await page.textOf('.connection-list')).includes('远程桌面'), '按设备尾号过滤记录');
    await page.click('a.nav-item[href="/relays"]');
    await page.waitFor("document.querySelector('.relay-pane .card')", 'relay page');
    await page.clickByText('贡献节点');
    await page.typeInto('input[aria-label="节点名称"]', '测试节点');
    await page.typeInto('input[aria-label="中转地址"]', '192.168.64.128:32117');
    await page.clickByText('提交审核', '.modal button');
    await page.waitFor("document.querySelector('input[aria-label=\"节点上报凭证\"]')", 'node registration confirmed');
    await page.click('.modal-close');
    await page.waitFor("document.querySelector('.relay-pane').textContent.includes('待审核')", 'pending relay');
    check(!await page.evaluate("document.querySelector('.relay-pane').textContent.includes('已核准')"), '待审核中转不会显示为已核准');
    check(await page.evaluate("document.querySelector('.relay-pane').textContent.includes('未检测')"), '没有本机端口上报时中转显示未检测');
    await page.waitFor("!document.querySelector('#toasts .toast')", 'previous notices have expired');
    await page.screenshot('relay-pending.png');
    await page.clickByText('撤回', '.relay-pane button');
    await page.waitFor("document.querySelector('.modal .btn-danger-solid')", 'withdraw confirmation');
    await page.click('.modal .btn-danger-solid');
    await page.waitFor("document.querySelector('.relay-pane').textContent.includes('已撤回')", 'relay withdrawn');
    check(true, '贡献者可撤回自己的中转节点');

    // 6) Address book: empty state, add two devices, delete one
    await page.navigate(`${BASE}/ab`);
    await page.waitFor("document.querySelector('.empty-state, .peer-grid')", 'address book page');
    check(await page.evaluate("document.querySelectorAll('.ab-pending .peer-title').length === 2 && !document.querySelector('.peer-card')"),
      '两台账号设备待同步，云端地址簿仍为空');
    await page.screenshot('08-ab-empty.png');

    await page.clickByText('添加第一台设备', 'button');
    await page.waitFor("document.querySelector('#ab-peer-id')", 'add device modal');
    await page.typeInto('#ab-peer-id', '123456789');
    await page.typeInto('#ab-peer-alias', '公司电脑');
    await page.clickByText('保存设备', 'button');
    await page.waitFor("document.querySelectorAll('.peer-card').length === 1", 'first peer card');
    await page.screenshot('09-ab-added-first.png');

    await page.evaluate(`(async () => {
      const { api } = await import('/js/api.js');
      const { etag } = await api('POST', '/api/ab/get', {}, { withETag: true });
      await api('POST', '/api/ab', { data: JSON.stringify({ peers: [{ id: '123456789', alias: '工作电脑' }] }) }, { ifMatch: etag });
    })()`);
    await page.clickByText('全部同步到地址簿', '.ab-pending button');
    await page.waitFor("document.querySelector('.peer-card .peer-name')?.textContent === '工作电脑'", 'address book conflict refresh');
    check(await page.evaluate("document.querySelectorAll('.peer-card').length === 1"), '同步版本冲突时保留另一端备注，不覆盖或自动重试');
    await page.click('.ab-pending .peer-title + button');
    await page.waitFor("document.querySelectorAll('.peer-card').length === 2", 'second peer card');
    await page.screenshot('10-ab-two-devices.png');

    // Verify client-compatible /api/ab/get returns the peers
    const abCheck = await page.evaluate(`(async () => {
      const token = localStorage.getItem('mumudesk_console_token');
      const resp = await fetch('/api/ab/get', { method: 'POST', headers: { 'Content-Type': 'application/json', Authorization: 'Bearer ' + token }, body: '{}' });
      const json = await resp.json();
      const data = typeof json.data === 'string' ? JSON.parse(json.data) : json.data;
      return { status: resp.status, peers: (data && data.peers || []).map((p) => p.id + ':' + p.alias) };
    })()`);
    check(abCheck.status === 200 && abCheck.peers.length === 2 && abCheck.peers.includes('123456789:工作电脑') && abCheck.peers.includes('998877665:MuMu-Studio-Desktop'),
      `地址簿通过 /api/ab/get 可被客户端读取 (${abCheck.peers.join(', ')})`);

    await page.clickByText('新建分组');
    await page.typeInto('#ab-group-name', '工作');
    await page.clickByText('保存分组');
    await page.waitFor("document.querySelector('#ab-group-filter')?.textContent.includes('工作')", 'group created');
    await page.typeInto('.peer-card .ab-group', '工作');
    await page.waitFor("document.querySelector('.peer-card .ab-group')?.value === '工作'", 'peer moved');
    await page.typeInto('#ab-group-filter', '工作');
    check(await page.evaluate("document.querySelectorAll('.peer-card').length === 1 && document.querySelector('.peer-name').textContent === '工作电脑'"), '分组只显示已移入的设备');
    await page.clickByText('重命名分组');
    await page.typeInto('#ab-group-name', '办公');
    await page.clickByText('保存分组');
    await page.waitFor("document.querySelector('#ab-group-filter')?.value === '办公'", 'group renamed');
    await page.navigate(`${BASE}/ab`);
    await page.waitFor("document.querySelectorAll('.peer-card').length === 2", 'groups after reload');
    check(await page.evaluate("document.querySelector('.peer-card .ab-group').value === '办公'"), '重命名分组并刷新后保留设备归属');
    await page.typeInto('.peer-card .ab-group', '未分组');
    await page.waitFor("document.querySelector('.peer-card .ab-group')?.value === '未分组'", 'peer unassigned');
    await page.typeInto('.peer-card:last-child .ab-group', '办公');
    await page.waitFor("document.querySelector('.peer-card:last-child .ab-group')?.value === '办公'", 'second peer moved');

    // Delete second device through the confirmation dialog
    const deleteClicked = await page.evaluate(`(() => {
      const cards = [...document.querySelectorAll('.peer-card')];
      const card = cards.find((c) => c.textContent.includes('MuMu-Studio-Desktop'));
      if (!card) return false;
      const btn = card.querySelector('.icon-btn.danger');
      if (!btn) return false;
      btn.click();
      return true;
    })()`);
    check(deleteClicked, '地址簿卡片上点击了删除按钮');
    await page.waitFor("document.querySelector('.modal .btn-danger-solid')", 'delete confirm dialog');
    await page.screenshot('11-ab-delete-confirm.png');
    await page.click('.modal .btn-danger-solid');
    await page.waitFor("document.querySelectorAll('.peer-card').length === 1", 'peer deleted');
    await page.navigate(`${BASE}/ab`);
    await page.waitFor("document.querySelector('.peer-card')", 'address book after delete and reload');
    check(await page.evaluate("document.querySelectorAll('.peer-card').length === 1 && document.querySelectorAll('.ab-pending .peer-title').length === 2"),
      '已移除的账号设备刷新后仅在待同步区显示');
    await page.screenshot('12-ab-after-delete.png');
    const abCheck2 = await page.evaluate(`(async () => {
      const token = localStorage.getItem('mumudesk_console_token');
      const resp = await fetch('/api/ab/get', { method: 'POST', headers: { 'Content-Type': 'application/json', Authorization: 'Bearer ' + token }, body: '{}' });
      const json = await resp.json();
      const data = typeof json.data === 'string' ? JSON.parse(json.data) : json.data;
      return (data && data.peers || []).map((p) => p.id);
    })()`);
    check(abCheck2.length === 1 && abCheck2[0] === '123456789', '删除地址簿设备后服务端仅保留 1 台设备');
    await page.typeInto('.peer-card .ab-group', '办公');
    await page.waitFor("document.querySelector('.peer-card .ab-group')?.value === '办公'", 'move after peer deletion');
    await page.typeInto('#ab-group-filter', '办公');
    await page.clickByText('删除分组');
    await page.click('.modal .btn-danger-solid');
    await page.waitFor("document.querySelector('#ab-group-filter')?.options.length === 2", 'group removed');
    check(await page.evaluate("document.querySelector('.peer-card .ab-group').value === '未分组'"), '删除分组保留原设备并恢复未分组');
    const otherWrite = await page.evaluate(`(async () => {
      const { api } = await import('/js/api.js');
      const { revision } = await api('POST', '/api/ab/groups/get', {});
      const saved = await api('POST', '/api/ab/groups', { revision, groups: { '另一端': ['123456789'] } });
      return saved.revision === revision + 1;
    })()`);
    check(otherWrite, '另一端已先行修改分组');
    await page.clickByText('新建分组');
    await page.typeInto('#ab-group-name', '过期写入');
    await page.clickByText('保存分组');
    await page.waitFor("document.querySelector('.peer-card .ab-group')?.value === '另一端'", 'group conflict refresh');
    check(!(await page.textOf('#ab-group-filter')).includes('过期写入'), '分组冲突时自动重读并保留另一端的修改');

    // 7) Account page: profile, invite code, password change
    const userList1 = await apiCall('GET', '/api/admin/users', undefined, adminToken);
    const testUser = userList1.users.find((u) => u.email === TEST_EMAIL.toLowerCase());
    if (!testUser) throw new Error('registered test user missing in admin users list');
    await apiCall('POST', '/api/admin/invite_codes', {
      note: '给测试用户的邀请码', max_uses: 2, owner_user_id: testUser.id,
    }, adminToken);
    await page.navigate(`${BASE}/account`);
    await page.waitFor("document.querySelector('.profile-hero') && document.querySelectorAll('.invite-item').length >= 1", 'account page with invite code');
    await page.screenshot('13-account-desktop.png');
    check((await page.textOf('.profile-hero')).includes(TEST_EMAIL), '账户页显示用户邮箱与资料');

    // Update display name through UI
    await page.typeInto('#acc-display-name', '测试用户小木');
    await page.clickByText('保存资料', 'button');
    await page.waitFor("document.querySelector('.profile-name') && document.querySelector('.profile-name').textContent.includes('测试用户小木')", 'display name updated');
    check(true, '账户页昵称保存成功');

    // Change password through UI
    await page.typeInto('#acc-old-pw', TEST_PASSWORD);
    await page.typeInto('#acc-new-pw', NEW_PASSWORD);
    await page.typeInto('#acc-confirm-pw', NEW_PASSWORD);
    await page.clickByText('修改密码', 'button');
    await page.waitFor("document.querySelector('#toasts').textContent.includes('密码已修改')", 'password changed toast', 15000);
    check(true, '账户页修改密码成功');
    await page.screenshot('14-account-password-changed.png');

    // Logout -> login with new password
    await page.click('.sidebar-logout');
    await page.waitFor("document.querySelector('.modal .btn-danger-solid')", 'logout confirm');
    await page.click('.modal .btn-danger-solid');
    await page.waitFor("location.pathname === '/login'", 'logout lands on login');
    await page.typeInto('#login-email', TEST_EMAIL);
    await page.typeInto('#login-password', NEW_PASSWORD);
    await page.clickByText('登录', 'button[type=submit]');
    await page.waitFor("location.pathname === '/' && document.querySelector('.device-grid')", 'login with new password', 15000);
    check(true, '修改密码后可用新密码重新登录');

    // Capture test user's fresh token (used later for mobile screenshots)
    const userLogin = await apiCall('POST', '/api/login', { username: TEST_EMAIL, password: NEW_PASSWORD, type: 'account' });
    const userToken = userLogin.access_token;

    // 8) Admin flow (login as admin, visit tabs, create/disable/delete invite through UI)
    await page.navigate(`${BASE}/account`);
    await page.waitFor("document.querySelector('.sidebar-logout')", 'account page for logout');
    await page.click('.sidebar-logout');
    await page.waitFor("document.querySelector('.modal .btn-danger-solid')", 'logout confirm 2');
    await page.click('.modal .btn-danger-solid');
    await page.waitFor("location.pathname === '/login'", 'logout 2 lands on login');
    await page.typeInto('#login-email', ADMIN_EMAIL);
    await page.typeInto('#login-password', ADMIN_PASSWORD);
    await page.clickByText('登录', 'button[type=submit]');
    await page.waitFor("location.pathname === '/' && document.querySelector('.page-title')", 'admin logged in', 15000);
    await page.waitFor("document.querySelector('a.nav-item[href=\"/admin\"]')", 'admin nav item visible');
    await page.click('a.nav-item[href="/admin"]');
    await page.waitFor("location.pathname === '/admin' && document.querySelector('.data-table tbody tr')", 'admin users tab', 15000);
    await page.screenshot('15-admin-users.png');
    check((await page.textOf('.tab-pane')).includes(TEST_EMAIL), '管理员用户列表包含新注册用户');

    // Devices tab
    await page.clickByText('设备总览', '.tab-btn');
    await page.waitFor("document.querySelector('.tab-btn.active').textContent.includes('设备总览') && document.querySelector('.tab-pane').textContent.includes('所属用户')", 'admin devices tab', 15000);
    await page.waitFor("document.querySelector('.data-table tbody tr')", 'device rows');
    await page.screenshot('16-admin-devices.png');
    const deviceTabText = await page.textOf('.tab-pane');
    check(deviceTabText.includes('查询时间') && deviceTabText.includes('最后上报') &&
      deviceTabText.includes('上报超时'), '管理员可区分查询时间和最后上报时间');
    check(deviceTabText.includes('MuMu-Studio-Desktop') && deviceTabText.includes(TEST_EMAIL), '管理员设备总览显示设备与所属用户');

    // Invites tab
    await page.clickByText('邀请码管理', '.tab-btn');
    await page.waitFor("document.querySelector('.invite-form')", 'admin invites tab', 15000);
    await page.screenshot('17-admin-invites.png');

    // Create an invite code through the form
    await page.typeInto('.invite-form input[type=text]', 'ui 创建的邀请码');
    await page.typeInto('#invite-max-uses', '3');
    await page.evaluate(`(() => { const sel = document.querySelector('.invite-form select'); sel.value = ${JSON.stringify(String(testUser.id))}; sel.dispatchEvent(new Event('change', { bubbles: true })); return sel.value; })()`);
    await page.clickByText('生成邀请码', '.invite-form button');
    await page.waitFor("document.querySelector('#toasts').textContent.includes('已生成邀请码')", 'invite created toast', 15000);
    await page.waitFor("document.querySelector('.tab-pane').textContent.includes('ui 创建的邀请码')", 'invite row appears');
    await page.screenshot('18-admin-invite-created.png');
    const invList = await apiCall('GET', '/api/admin/invite_codes', undefined, adminToken);
    const uiInvite = invList.codes.find((c) => c.note === 'ui 创建的邀请码');
    check(Boolean(uiInvite) && uiInvite.max_uses === 3 && uiInvite.owner_username === testUser.username,
      `管理员页面创建邀请码成功（归属 ${testUser.username}，次数 3）`);

    // Disable then delete that invite through row buttons
    if (uiInvite) {
      const rowAction = async (buttonText) => {
        const ok = await page.evaluate(`(() => {
          const rows = [...document.querySelectorAll('.data-table tbody tr')];
          const row = rows.find((r) => r.textContent.includes(${JSON.stringify(uiInvite.code)}));
          if (!row) return false;
          const btn = [...row.querySelectorAll('button')].find((b) => b.textContent.replace(/\\s+/g, '').includes(${JSON.stringify(buttonText)}));
          if (!btn) return false;
          btn.click();
          return true;
        })()`);
        if (!ok) throw new Error(`row action not found: ${buttonText}`);
      };
      await rowAction('停用');
      await page.waitFor("document.querySelector('#toasts').textContent.includes('邀请码已停用')", 'invite disabled toast', 15000);
      await page.waitFor(`document.querySelector('.tab-pane').textContent.includes('已停用')`, 'disabled badge');
      const afterDisable = await apiCall('GET', '/api/admin/invite_codes', undefined, adminToken);
      check(afterDisable.codes.find((c) => c.code === uiInvite.code).disabled === true, '管理员页面停用邀请码成功');
      await page.screenshot('19-admin-invite-disabled.png');

      await rowAction('删除');
      await page.waitFor("document.querySelector('.modal .btn-danger-solid')", 'delete invite confirm');
      await page.click('.modal .btn-danger-solid');
      await page.waitFor("document.querySelector('#toasts').textContent.includes('邀请码已删除')", 'invite deleted toast', 15000);
      const afterDelete = await apiCall('GET', '/api/admin/invite_codes', undefined, adminToken);
      check(!afterDelete.codes.some((c) => c.code === uiInvite.code), '管理员页面删除邀请码成功');
    }

    // 9) Mobile responsiveness (390x844)
    await page.setViewport(390, 844, true);
    await page.evaluate(`localStorage.setItem('mumudesk_console_token', ${JSON.stringify(userToken)})`);
    await page.navigate(`${BASE}/`);
    await page.waitFor("document.querySelectorAll('.device-card').length === 2", 'mobile dashboard devices', 15000);
    await page.screenshot('20-mobile-dashboard.png');
    await page.assertNoOverflow('移动端 我的设备');

    await page.navigate(`${BASE}/connections`);
    await page.waitFor("document.querySelectorAll('.connection-list tbody tr').length === 3", 'mobile history');
    await page.assertNoOverflow('移动端 连接记录');
    await page.screenshot('connections-mobile.png');

    await page.navigate(`${BASE}/ab`);
    await page.waitFor("document.querySelectorAll('.peer-card').length === 1", 'mobile ab peer');
    await page.screenshot('21-mobile-addressbook.png');
    await page.assertNoOverflow('移动端 地址簿');

    await page.navigate(`${BASE}/account`);
    await page.waitFor("document.querySelector('.profile-hero') && document.querySelectorAll('.invite-item').length >= 1", 'mobile account');
    await page.screenshot('22-mobile-account.png');
    await page.assertNoOverflow('移动端 账户');

    await page.evaluate(`localStorage.setItem('mumudesk_console_token', ${JSON.stringify(adminToken)})`);
    await page.navigate(`${BASE}/admin`);
    await page.waitFor("document.querySelector('.data-table tbody tr')", 'mobile admin users', 15000);
    await page.screenshot('23-mobile-admin-users.png');
    await page.assertNoOverflow('移动端 管理员-用户列表');

    await page.clickByText('邀请码管理', '.tab-btn');
    await page.waitFor("document.querySelector('.invite-form')", 'mobile admin invites', 15000);
    await page.screenshot('24-mobile-admin-invites.png');
    await page.assertNoOverflow('移动端 管理员-邀请码管理');

    await page.evaluate('localStorage.removeItem("mumudesk_console_token")');
    await page.navigate(`${BASE}/login`);
    await page.waitFor("document.querySelector('.auth-card')", 'mobile login');
    await page.screenshot('25-mobile-login.png');
    await page.assertNoOverflow('移动端 登录页');

    await page.navigate(`${BASE}/register`);
    await page.waitFor("document.querySelector('#reg-email')", 'mobile register');
    await page.screenshot('26-mobile-register.png');
    await page.assertNoOverflow('移动端 注册页');

    // Non-admin cannot open the admin page (route guard)
    await page.evaluate(`localStorage.setItem('mumudesk_console_token', ${JSON.stringify(userToken)})`);
    await page.navigate(`${BASE}/admin`);
    await page.waitFor("location.pathname === '/'", 'non-admin redirected from /admin', 10000);
    check(true, '普通用户访问 /admin 会被重定向到首页');
  } finally {
    try { cdp.close(); } catch { /* ignore */ }
    try { child.kill(); } catch { /* ignore */ }
    try { fs.rmSync(profile, { recursive: true, force: true }); } catch { /* ignore */ }
  }

  console.log('\n================ summary ================');
  console.log(`checks passed: ${checks.length}, failures: ${failures.length}`);
  console.log(`screenshots: ${shots.length}`);
  if (failures.length) {
    console.log('failures:');
    failures.forEach((f) => console.log('  -', f));
    process.exitCode = 1;
  } else {
    console.log('ALL CHECKS PASSED');
  }
}

main().catch((err) => {
  console.error('E2E FAILED:', err);
  process.exitCode = 1;
});
