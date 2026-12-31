import { api, session } from './api.js';

const actions = {
  freeze: ['冻结', '提交冻结策略。ID 服务器确认后才会限制上线和新连接。'],
  ban: ['封禁', '提交封禁策略。ID 服务器确认后才会限制注册、改名和新连接。'],
  unfreeze: ['解冻', '恢复此设备注册和建立新连接的资格。'],
  unban: ['解除封禁', '恢复此设备注册和建立新连接的资格。'],
  unbind: ['解绑', '仅移除账号绑定，已有冻结或封禁不会解除。'],
  'force-offline': ['强制下线', '请求结束当前连接并移除在线注册。不会永久禁止重连。'],
};
const labels = { active: '正常', frozen: '冻结策略', banned: '封禁策略' };
const policies = { freeze: 'frozen', ban: 'banned', unfreeze: 'active', unban: 'active' };
const devicesUrl = '/api/admin/devices';
const relayUrl = '/api/admin/relays';
const validRef = value => typeof value === 'string' && /^[a-zA-Z0-9_-]{1,128}$/.test(value);
const version = value => Number.isSafeInteger(value) && value >= 0;

function deviceRows(data) {
  if (!Array.isArray(data?.devices)) throw new Error('无法读取设备列表。');
  const seen = new Set();
  return data.devices.map(row => {
    const id = row?.id;
    // The local schema uses an opaque reference and a versioned policy. A
    // malformed versioned record must never fall back to the ID-only contract.
    const strict = data.schema === 2 || (row?.status == null && row?.policy != null);
    const ref = strict ? row?.device_ref : row?.device_ref ?? id;
    if (!validRef(ref) || seen.has(ref) || !id || (strict && (!version(row.revision) ||
        !Object.hasOwn(labels, row.policy) || !row.uuid || ![true, false, null].includes(row.online)))) {
      throw new Error('设备管理数据不完整，不能执行管理操作。');
    }
    seen.add(ref);
    const policy = strict ? row.policy : row.status === 'normal' ? 'active' :
      ['frozen', 'banned'].includes(row.status) ? row.status : null;
    const account = row.email || row.username || (row.email === null && row.username === null ? '未绑定' : '未知');
    return { ...row, strict, policy, account, device_ref: ref, online: typeof row.online === 'boolean' ? row.online : null };
  });
}

function matchesTarget(result, device, action, requestId) {
  if (!result || !(result.device_ref || result.id || result.device_id)) return false;
  if ((result.id != null && result.id !== device.id) || (result.device_id != null && result.device_id !== device.id) ||
      (result.uuid != null && device.uuid && result.uuid !== device.uuid)) return false;
  const fields = { device_ref: device.device_ref, action, request_id: requestId };
  return Object.entries(fields).every(([key, value]) =>
    (!device.strict && !Object.hasOwn(result, key)) || result[key] === value);
}

function validEndpoint(endpoint) {
  const match = /^((?:\d{1,3}\.){3}\d{1,3})(?::(\d{4,5}))?$/.exec(endpoint);
  if (!match) return false;
  const octets = match[1].split('.').map(Number);
  const [a, b, c] = octets;
  const port = Number(match[2] || 21117);
  if (octets.some(n => n > 255) || octets.join('.') !== match[1] ||
      port < 1024 || port > 65535 || (match[2] && String(port) !== match[2])) return false;
  if (a === 0 || a === 127 || a >= 224 || (a === 100 && b >= 64 && b <= 127) ||
      (a === 169 && b === 254) || (a === 192 && ((b === 0 && [0, 2].includes(c)) || (b === 88 && c === 99))) ||
      (a === 198 && ([18, 19].includes(b) || (b === 51 && c === 100))) ||
      (a === 203 && b === 0 && c === 113)) return false;
  const privateIP = a === 10 || (a === 172 && b >= 16 && b <= 31) || (a === 192 && b === 168);
  return privateIP === (session.config?.dev_mode === true);
}

export function adminDirectory({ h, icon, openModal, toast, errText, formatId, fullTime, pane, reload, current }) {
  const identity = session.token;
  const live = () => current() && pane.isConnected && identity && identity === session.token && session.user?.is_admin;
  const button = (text, fn, style = 'outline') =>
    h('button', { class: 'btn btn-sm btn-' + style, type: 'button', onclick: fn }, text);
  const chip = (value, type = '') => h('span', { class: 'mm-chip ' + type }, value);
  const note = value => h('div', { class: 'mm-note' }, value);
  const refresh = () => button('刷新', reload);
  const item = (label, value) => h('div', { class: 'mm-info' }, h('small', {}, label), h('span', {}, value || '—'));
  const box = (name, type = 'text', value = '') =>
    h('input', { class: 'input', type, placeholder: name, 'aria-label': name, value, required: true, autocomplete: 'off' });

  function heading(title, subtitle, ...tools) {
    return h('div', { class: 'mm-bar' }, h('img', { src: '/assets/mumu-cat.svg', alt: '' }),
      h('div', { class: 'mm-grow' }, h('strong', {}, title), note(subtitle)), ...tools);
  }

  function formDialog(title, subtitle, fields, submit, danger = false) {
    const error = h('div', { class: 'alert alert-error', hidden: true, role: 'alert' });
    const form = h('form', { class: 'mm-form', onsubmit: save }, fields, error);
    const apply = button('确认' + title, () => form.requestSubmit(), danger ? 'danger' : 'primary');
    const modal = openModal({ title, subtitle, body: form, icon: 'shield', maxWidth: 530,
      footer: [button('取消', () => modal.close()), apply] });
    async function save(e) {
      e.preventDefault();
      if (!live() || apply.disabled) return;
      apply.disabled = true;
      error.hidden = true;
      try {
        const result = await submit();
        modal.close();
        if (!live()) return;
        toast(result.text, result.ok ? 'ok' : 'info');
        await reload();
      } catch (e) {
        if (!live()) { modal.close(); return; }
        error.textContent = e.status === 409 ? '数据已改变，请取消并刷新后重试。' : errText(e);
        error.hidden = false;
        apply.disabled = e.status === 409 || e.status === 403;
      }
    }
  }

  function deviceAction(device, action) {
    const [title, help] = actions[action];
    const reason = box('填写操作原因');
    reason.maxLength = 160;
    const requestId = crypto.randomUUID();
    formDialog(title, formatId(device.id) + ' · ' + help, [
      item('设备 UUID', device.uuid), item('绑定账号', device.account),
      h('label', {}, '原因（写入管理员审计）', reason),
    ], async () => {
      const text = reason.value.trim();
      if (!text) throw new Error('请填写操作原因');
      const { status, data: result } = await api('POST', devicesUrl + '/' + encodeURIComponent(device.device_ref) + '/' + action,
        { revision: device.revision, reason: text, request_id: requestId }, { withStatus: true });
      if (status === 202) return { text: '操作已排队，尚未确认生效。' };
      if (!matchesTarget(result, device, action, requestId)) {
        throw new Error('设备操作回执不匹配，请刷新核对。');
      }
      if (result.state === 'failed' || result.ok === false || result.error) throw new Error('服务端未执行该操作，请核对设备状态。');
      if (Object.hasOwn(policies, action) && result.hbbs_enforced === false) {
        return { text: '尚未确认生效，ID 服务器尚未强制执行。' };
      }
      const expected = policies[action] === 'active' ? 'normal' : policies[action];
      const confirmed = device.strict
        ? result.state === 'applied' && result.applied_at && version(result.revision) && result.revision > device.revision
        : (!Object.hasOwn(result, 'state') || result.state === 'applied') &&
          (expected ? result.status === expected : action === 'force-offline' || result.unbound === true || result.state === 'applied');
      if (status !== 200 || !confirmed ||
          (action === 'force-offline' && result.sessions_ended !== true) ||
          (action !== 'unbind' && result.hbbs_enforced !== true)) {
        return { text: '尚未确认生效，请稍后刷新设备状态。' };
      }
      if (!live()) return {};
      const data = await api('GET', devicesUrl);
      const row = deviceRows(data).find(d => d.device_ref === device.device_ref);
      const ok = row && row.id === device.id && (!device.uuid || row.uuid === device.uuid) &&
        row.strict === device.strict && (!device.strict || row.revision === result.revision) &&
        (action === 'force-offline' ? row.online === false &&
            (row.strict || (row.hbbs_registered === false && row.hbbs_enforced === true)) :
          action === 'unbind' ? row.username === null && row.email === null && row.user_id == null && row.policy === device.policy :
          row.policy === policies[action] && row.hbbs_enforced === true);
      return { ok, text: ok ? title + '已生效' : '设备回读与操作回执不一致，请核对。' };
    }, !['unfreeze', 'unban'].includes(action));
  }

  async function history(device) {
    try {
      const result = Array.isArray(device.events) ? device :
        await api('GET', devicesUrl + '/' + encodeURIComponent(device.device_ref) + '/history');
      if (!live()) return;
      if (!Array.isArray(result?.events)) throw new Error('无法读取注册和改名记录');
      openModal({ title: '注册与改名记录', subtitle: device.uuid, icon: 'clock', maxWidth: 560,
        body: h('div', { class: 'mm-stack' }, result.events.length ? result.events.map(e =>
          h('div', { class: 'mm-history' },
            chip(({ register: '注册', rename: '改名' })[e.event] || '其他'),
            h('strong', {}, [e.old_id, e.id].filter(Boolean).map(formatId).join(' → ') ||
              (typeof e.detail === 'string' ? e.detail : e.event)),
            note([fullTime(e.at ?? e.created_at), e.actor, e.source_ip, e.result].filter(v => v != null).join(' · ')),
          )) : note('没有相关记录')) });
    } catch (e) { if (live()) toast(errText(e), 'error'); }
  }

  function devices(data, state) {
    const rows = deviceRows(data);
    const search = box('搜索 ID、UUID、账号或来源 IP', 'search', state.deviceSearch);
    const list = h('div', { class: 'mm-stack' });
    function paint() {
      state.deviceSearch = search.value;
      const query = search.value.trim().toLowerCase();
      const selected = rows.filter(d => [d.hostname, d.id, d.uuid, d.email, d.username, d.source_ip]
        .some(v => String(v || '').toLowerCase().includes(query)));
      list.replaceChildren(...selected.map(d => {
        const verbs = !d.policy ? [] : d.policy === 'banned' ? ['unban'] : [d.policy === 'frozen' ? 'unfreeze' : 'freeze', 'ban'];
        if (d.policy && (d.email || d.username)) verbs.push('unbind');
        if (d.policy && (d.strict ? d.online !== false : d.online === true || d.hbbs_registered === true)) verbs.push('force-offline');
        return h('article', { class: 'mm-device' },
          h('div', { class: 'mm-line' }, h('span', { class: 'mm-symbol' }, icon('monitor', 19)),
            h('strong', { class: 'mm-grow' }, d.hostname || '未命名设备'),
            chip(d.online === null ? '在线状态未知' : d.online ? '在线' : '离线', d.online ? 'ok' : ''),
            chip(labels[d.policy] || '策略未知', d.policy !== 'active' ? 'warn' : ''),
            d.policy && d.policy !== 'active' ? chip(d.hbbs_enforced === true ? 'ID 服务器已执行' :
              d.hbbs_enforced === false ? 'ID 服务器尚未强制执行' : '强制执行状态未知', 'warn') : null),
          h('div', { class: 'mm-fields' }, item('设备 ID', formatId(d.id)), item('绑定账号', d.account),
            item('来源 IP', d.source_ip), item('UUID', d.uuid), item('最近心跳', fullTime(d.last_seen)),
            item('ID 服务器注册', d.hbbs_registered === true ? '已注册' : d.hbbs_registered === false ? '未注册' : '未知'),
            d.policy === 'active' ? item('ID 服务器策略', d.hbbs_enforced === true ? '已执行' :
              d.hbbs_enforced === false ? '尚未执行' : '未知') : null,
            d.cpu ? item('CPU', d.cpu) : null, d.memory ? item('内存', d.memory) : null),
          h('div', { class: 'mm-line' }, button('注册与改名记录', () => history(d)),
            h('span', { class: 'mm-grow' }), ...verbs.map(v =>
              button(actions[v][0], () => deviceAction(d, v), v === 'ban' ? 'danger' : 'outline'))));
      }));
      if (!selected.length) list.append(note(query ? '没有匹配的设备' : '暂无登记设备'));
    }
    search.addEventListener('input', paint);
    pane.replaceChildren(heading('设备管理', '共 ' + rows.length + ' 台 · 在线、注册与限制状态分别显示', refresh()), search, list);
    paint();
  }

  async function relays() {
    const data = await api('GET', relayUrl + '?schema=2');
    if (!live()) return;
    if (!version(data?.revision) || !Array.isArray(data.items)) {
      throw new Error('当前服务未提供签名目录管理接口。');
    }
    const entries = data.items;
    const grid = h('div', { class: 'mm-stack' });
    const more = button('加载更多', async () => {
      more.disabled = true;
      try {
        const page = await api('GET', relayUrl + '?schema=2&cursor=' + encodeURIComponent(data.next_cursor));
        if (!live()) return;
        if (page?.revision !== data.revision || !Array.isArray(page.items)) throw new Error('目录已变化，请刷新。');
        entries.push(...page.items);
        data.next_cursor = page.next_cursor;
        paint();
      } catch (e) { if (live()) toast(errText(e), 'error'); }
      finally { more.disabled = false; }
    });
    function paint() {
      more.hidden = !data.next_cursor;
      grid.replaceChildren(...entries.map(n => {
        const official = n.kind === 'official';
        const canEdit = official && typeof n.enabled === 'boolean' && validRef(n.id) && version(n.config_revision);
        return h('article', { class: 'mm-device' },
          h('div', { class: 'mm-line' }, h('span', { class: 'mm-symbol' }, icon('globe', 18)),
            h('strong', { class: 'mm-grow' }, n.name || n.id),
            chip(official ? '官方中转' : n.kind === 'contributor' ? '贡献节点' : '未知类型'),
            chip(typeof n.enabled !== 'boolean' ? '启用状态未知' : !n.enabled ? '已停用' :
              n.healthy === true ? '可用' : n.healthy === false ? '不可达' : '未探测',
              n.enabled === true && n.healthy === true ? 'ok' : '')),
          h('div', { class: 'mm-fields' }, item('地址', n.endpoint), item('地区 · 运营商', [n.region, n.carrier].filter(Boolean).join(' · ')),
            item('可用上行', n.bandwidth_mbps ? n.bandwidth_mbps + ' Mbps' : '未知'), item('权重', String(n.weight ?? '—')),
            item('节点编号', n.id)),
          canEdit ? h('div', { class: 'mm-line' }, button('编辑节点', () => editor(n)),
            n.enabled ? button('停用', () => editor(n, true), 'danger') : null) : null);
      }));
      if (!entries.length) grid.append(note('目录内暂无节点。'));
    }
    pane.replaceChildren(heading('中转目录 · v' + data.revision, '保存后由服务器签名发布，客户端自动刷新。',
      refresh(), button('新增官方中转', () => editor(), 'primary')), grid, more);
    paint();

    function editor(node, disable = false) {
      const fields = {
        name: box('节点名称'), endpoint: box('IPv4:端口'), region: box('地区'), carrier: box('运营商'),
        bandwidth_mbps: box('上行带宽（Mbps）', 'number'), weight: box('权重（1–100）', 'number', 50),
        public_key: box('节点业务公钥（Base64）'),
      };
      const enabled = h('input', { type: 'checkbox', checked: !node || node.enabled === true });
      const reason = box('变更原因');
      const inputs = Object.entries(fields).map(([key, input]) => {
        if (node) input.value = node[key] ?? '';
        if (input.type === 'number') input.min = '1';
        return h('label', {}, input.placeholder, input);
      });
      fields.weight.max = '100';
      const form = disable ? [item('即将停用', node.name + ' · ' + node.endpoint)] :
        [...inputs, h('label', { class: 'mm-line' }, enabled, '启用节点')];
      if (node) form.push(h('label', {}, '变更原因', reason));
      formDialog(disable ? '停用节点' : node ? '编辑节点' : '新增官方中转', '仅限管理员操作，不能填入签名私钥。', form, async () => {
        const changes = Object.fromEntries(Object.entries(fields).map(([k, el]) =>
          [k, el.type === 'number' ? el.valueAsNumber : el.value.trim()]));
        changes.enabled = enabled.checked;
        if (!disable) {
          if (!Object.values(changes).every(v => v !== '')) throw new Error('请填写完整节点信息。');
          if (!validEndpoint(changes.endpoint)) {
            throw new Error(session.config?.dev_mode ? '隔离测试请填写有效的内网 IPv4 和端口。' :
              '请填写有效的公网 IPv4，端口范围为 1024–65535。');
          }
          if (!/^[A-Za-z0-9+/]{43}=$/.test(changes.public_key) || btoa(atob(changes.public_key)) !== changes.public_key) {
            throw new Error('请填写标准 Base64 编码的 32 字节公钥。');
          }
        }
        if (node && !reason.value.trim()) throw new Error('请填写变更原因');
        const path = node ? relayUrl + '/' + encodeURIComponent(node.id) + (disable ? '/disable' : '') : relayUrl;
        const payload = node ? { config_revision: node.config_revision, reason: reason.value.trim(),
          ...(disable ? {} : { changes }) } : { ...changes, kind: 'official' };
        const { status, data: reply } = await api(node && !disable ? 'PATCH' : 'POST', path, payload, { withStatus: true });
        if (status === 202) return { text: '变更已排队，尚未确认发布。' };
        if (status !== (node ? 200 : 201) || (node && reply?.config_revision <= node.config_revision) ||
            !validRef(reply?.id) || (node && reply.id !== node.id) || !reply.published_at ||
            !version(reply.revision) || reply.revision <= data.revision || !version(reply.config_revision)) {
          return { text: '未收到新目录的发布回执，请刷新核对。' };
        }
        if (!live()) return {};
        const snapshot = await api('GET', relayUrl + '?schema=2');
        const saved = snapshot?.items?.find(entry => entry.id === reply.id);
        if (snapshot?.revision !== reply.revision || saved?.config_revision !== reply.config_revision ||
            (disable ? saved.enabled !== false : !Object.entries(changes).every(([key, v]) => saved[key] === v))) {
          return { text: '目录未能回读相同变更，请核对版本和节点状态。' };
        }
        return { ok: true, text: '目录 v' + reply.revision + ' 已发布，客户端尚待刷新。' };
      }, disable);
    }
  }
  return { devices, relays };
}
