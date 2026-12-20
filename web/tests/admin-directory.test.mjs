import { strict as assert } from 'node:assert';
import { registerHooks } from 'node:module';
import { test } from 'node:test';

// The console serves unbundled browser modules without a package.json.
const hook = registerHooks({ load(url, context, next) {
  return next(url, url.includes('/frontend/js/') ? { ...context, format: 'module' } : context);
} });
Object.defineProperty(globalThis, 'localStorage', { value: { getItem: () => '' }, configurable: true });
const { session } = await import('../frontend/js/api.js');
const { adminDirectory } = await import('../frontend/js/admin-directory.js');
hook.deregister();
session.user = { is_admin: true };
session.token = 'test-only';

function page(device, schema) {
  let modal, notice;
  const h = (tag, props, ...children) => ({
    tag, ...props, children: children.flat(), addEventListener() {},
    replaceChildren(...nodes) { this.children = nodes; },
    get all() { return [this, ...this.children.flatMap(node => node?.all || [])]; },
    get text() { return this.children.map(node => node?.text ?? node).join(' '); },
  });
  const pane = h('main', { isConnected: true });
  const ui = adminDirectory({ h, icon: () => '', pane, current: () => true, reload: () => {},
    toast: (text, type) => { notice = { text, type }; }, openModal: value => (modal = { ...value, close() {} }),
    errText: e => e.message, formatId: String, fullTime: String });
  ui.devices({ devices: [device], schema }, { deviceSearch: '' });
  return { pane, async act(label, receipt, row, status = 200) {
    const calls = [];
    globalThis.fetch = async (path, options) => {
      const body = options.body && JSON.parse(options.body);
      calls.push({ path, method: options.method, body });
      if (options.method === 'GET') return Response.json({ devices: [row], schema });
      return Response.json(typeof receipt === 'function' ? receipt(body) : receipt, { status });
    };
    pane.all.find(node => node.tag === 'button' && node.text === label).onclick();
    modal.body.all.find(node => node.tag === 'input').value = '本地模拟';
    await modal.body.onsubmit({ preventDefault() {} });
    return { calls, ...notice, error: modal.body.all.find(node => node.role === 'alert').textContent };
  } };
}

const dev = { id: 'Target007', uuid: 'uuid-1', status: 'normal', hbbs_registered: true };
const ban = { device_id: dev.id, status: 'banned', hbbs_enforced: true };
const banned = { ...dev, ...ban };

test('ID-only production list keeps registration distinct from online and checks ban/unban by exact ID', async () => {
  const { pane, act } = page(dev);
  assert.match(pane.text, /在线状态未知/);
  assert.match(pane.text, /已注册/);
  const result = await act('封禁', ban, banned);
  assert.equal(result.type, 'ok');
  assert.deepEqual(result.calls.map(c => c.method + ' ' + c.path),
    ['POST /api/admin/devices/Target007/ban', 'GET /api/admin/devices']);
  assert.equal(result.calls[0].body.revision, undefined);
  const restored = { ...dev, hbbs_enforced: true };
  assert.equal((await page(banned).act('解除封禁', restored, restored)).type, 'ok');
  assert.match(page({ ...dev, status: 'frozen', hbbs_enforced: false }).pane.text, /尚未强制执行/);
  assert.match(page({ ...dev, status: 'unknown' }).pane.text, /策略未知/);
});

test('200 without a matching target, action, hbbs and matching readback never confirms a restriction', async () => {
  for (const reply of [{}, { status: 'banned', hbbs_enforced: true }, { ...ban, device_id: 'target007' },
    { ...ban, action: 'freeze' }, { ...ban, hbbs_enforced: undefined }, { ...ban, status: 'normal' }]) {
    const result = await page(dev).act('封禁', reply, banned);
    assert.ok(result.type === 'info' || result.error);
    assert.equal(result.calls.length, 1);
  }
  for (const row of [dev, { ...banned, uuid: 'other' }, { ...banned, hbbs_enforced: false }]) {
    assert.equal((await page(dev).act('封禁', ban, row)).type, 'info');
  }
  const ended = { device_id: dev.id, hbbs_enforced: true, sessions_ended: true };
  const offline = { ...dev, hbbs_enforced: true, online: false, hbbs_registered: false };
  assert.equal((await page(dev).act('强制下线', ended, offline)).type, 'ok');
  assert.equal((await page(dev).act('强制下线', ended, { ...offline, hbbs_registered: true })).type, 'info');
});

test('local policy contract still requires revision, request ID and applied status', async () => {
  const local = { id: dev.id, uuid: dev.uuid, device_ref: 'opaque', policy: 'active', online: true, revision: 1 };
  const row = { ...local, policy: 'banned', hbbs_enforced: true, revision: 2 };
  const reply = body => ({ device_ref: 'opaque', action: 'ban', request_id: body.request_id,
    revision: 2, state: 'applied', applied_at: 1, hbbs_enforced: true });
  const result = await page(local, 2).act('封禁', reply, row);
  assert.equal(result.type, 'ok');
  assert.equal(result.calls[0].path, '/api/admin/devices/opaque/ban');
  assert.equal(result.calls[0].body.revision, 1);
  assert.ok((await page(local).act('封禁', ban, row)).error);
  assert.equal((await page(local, 2).act('封禁', reply, { ...row, revision: 1 })).type, 'info');
  assert.equal((await page(local).act('强制下线', { state: 'queued' }, local, 202)).type, 'info');
  assert.throws(() => page({ ...local, revision: undefined }, 2), /数据不完整/);
});
