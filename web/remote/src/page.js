import { api, clearToken, session as account } from '/js/api.js';
import { createVideo } from './video.js';
import { attachInput } from './input.js';
import { createClipboard } from './clipboard.js';
import { createFilePanel } from './file-panel.js';
import { createWebGatewayConnect } from './gateway.js';
import { decompress } from './zstd.js';
import { firstFrameRecovery } from './first-frame-recovery.js';
import { createRemoteDiagnostics } from './feedback.js';

const states = {
  'requesting-ticket': '正在申请连接',
  signaling: '等待被控端接入',
  'transport-open': '验证设备身份',
  approval: '等待授权',
  authorized: '等待首帧',
};
const defaultInfo = '密码仅用于本次端到端验证。';
const clipInfo = '授权后可双向传送文本。';

function login(device) {
  const next = '/remote/' + (device ? '?device=' + encodeURIComponent(device) : '');
  location.replace('/login?next=' + encodeURIComponent(next));
}

export function mountRemote(root) {
  const find = selector => root.querySelector(selector);
  const byId = id => find('#' + id);
  const text = (id, value) => { byId(id).textContent = value; };
  const tell = value => text('notice', value);
  const pressed = (id, value) => byId(id).setAttribute('aria-pressed', String(value));
  const surface = find('.surface-wrap'), canvas = find('canvas'), video = find('video');
  const keyboard = byId('remote-keyboard'), id = byId('device-id'), password = byId('device-password');
  const empty = find('.surface-empty');
  const display = byId('display'), quality = byId('quality');
  const signal = new AbortController();
  const query = new URLSearchParams(location.search);
  id.value = (query.get('device') || query.get('device_id') || '').trim();
  const build = globalThis.MUMUDESK_BUILD_INFO || {};
  const diagnostics = createRemoteDiagnostics({
    deviceId: id.value,
    version: build.version || document.documentElement.dataset.version || 'unknown',
    channel: build.channel || document.documentElement.dataset.channel || 'stable',
    buildCommit: build.commit || '',
    token: account.token,
  });
  let active, lastDevice = '', ready = false, closing;
  const fit = () => byId('view-mode').value === 'fit';
  function status(state, title, detail) {
    diagnostics.record('status', { state, title, detail });
    find('.status').dataset.state = state;
    text('status-text', title);
    if (state === 'connected') return;
    text('empty-title', state === 'idle' ? '准备连接你的设备' : title);
    text('empty-detail', detail || '输入对方的设备 ID，等待对方接受连接。');
  }
  const gateway = createWebGatewayConnect({
    token: account.token,
    fetchImpl: async (url, options) => {
      const result = await fetch(url, options);
      if (result.status === 401 && !signal.signal.aborted) {
        clearToken();
        login(id.value.trim());
      }
      return result;
    },
  });
  const files = createFilePanel({
    openSession: () => {
      if (!active?.painted || !active.permissions[4]) throw Error('未获得文件权限');
      return gateway(active.id, { fileTransfer: true, notice: tell });
    },
    notice: tell,
  });
  root.append(files.element);

  function controls() {
    const ctx = active?.painted ? active : null;
    const permissions = ctx?.permissions;
    id.disabled = password.disabled = byId('connect').disabled = !ready || !!active;
    byId('disconnect').disabled = !active;
    byId('reconnect').disabled = !ready || !!active || !lastDevice;
    byId('file').disabled = !permissions?.[4];
    byId('paste').disabled = !permissions?.[2];
    byId('copy').disabled = !permissions?.[2] || ctx.remoteText == null;
    byId('relative').disabled = byId('keyboard').disabled = !permissions?.[0];
    byId('cad').disabled = !permissions?.[0] || !ctx?.peer?.sas_enabled;
    // Windows sends a negative snapshot for restart/privacy and explicit updates on changes.
    byId('restart').disabled = !ctx || permissions[5] === false;
    byId('privacy').disabled = !ctx?.peer?.features?.privacy_mode || permissions[8] === false;
    byId('game').disabled = !ctx?.peer?.features?.game_feedback;
    quality.disabled = !ctx;
    display.disabled = !ctx || display.options.length < 2;
    text('permission', !ctx ? '—' : permissions[0] ? '已允许' : permissions[0] === false ? '未允许' : '待确认');
    ctx?.input.setEnabled(!!permissions[0]);
  }
  function finish(reason = '') {
    if (reason) diagnostics.record('failure', { reason });
    const ctx = active;
    active = null;
    files.close();
    if (ctx) {
      clearInterval(ctx.timer);
      clearTimeout(ctx.deadline);
      ctx.input?.dispose();
      ctx.decoder?.close();
      ctx.clipboard?.close();
      ctx.remoteText = null;
      if (ctx.session) closing = ctx.session.close();
    }
    password.value = '';
    surface.classList.remove('is-video');
    canvas.width = 1280;
    canvas.height = 720;
    empty.hidden = false;
    display.replaceChildren(new Option('显示器'));
    quality.value = '3';
    for (const key of ['game', 'relative', 'privacy']) pressed(key, false);
    for (const key of ['fps', 'latency', 'rate', 'format', 'revision', 'relay']) text(key, '—');
    text('route-pill', '线路待确认');
    text('clip-status', clipInfo);
    byId('policy').hidden = true;
    controls();
    status(reason ? 'error' : 'idle', reason?.includes('Web 远控网关未配置') ? '网关未配置' : reason ? '连接已结束' : '未连接', reason);
    tell(reason || defaultInfo);
  }
  function send(message) {
    // Subscription and authentication messages must be sent after PeerInfo but
    // before the first frame is painted.  Gating all sends on `painted` dropped
    // the initial capture request and left the remote surface black forever.
    if (!active?.session) return;
    try { active.session.send(message); }
    catch (error) { tell(error.message); }
  }
  function changeQuality(game) {
    const ctx = active;
    if (!ctx?.painted) return;
    const target = game ? 30 : 20;
    const level = Number(quality.value);
    if (!ctx.peer.features?.game_feedback) {
      send({ misc: { option: { image_quality: level, custom_fps: target } } });
      tell('已请求调整画质，对方版本不提供画质回执。');
      return;
    }
    ctx.request = { id: ++ctx.seq, game };
    send({ misc: { game_request: { id: ctx.seq, video: { quality: level, fps: target, lock_fps: false } } } });
    tell('已请求调整画质和帧率上限，等待对方确认。');
  }
  function applyPermissions(ctx, { permission, enabled }) {
    if (!enabled && permission === 0) ctx.input.setEnabled(false);
    ctx.permissions[permission] = enabled;
    if (permission === 2 && !enabled) {
      ctx.remoteText = null;
      text('clip-status', '对方未允许剪贴板。');
    } else if (permission === 2) text('clip-status', '可手动发送文本，收到文本后可复制到本机。');
    if (permission === 4 && !enabled) files.close();
    controls();
  }
  function receive(ctx, message) {
    const u = message.union, misc = u?.misc?.union;
    if (misc?.permission_info) applyPermissions(ctx, misc.permission_info);
    const peer = u?.login_response?.union?.peer_info;
    if (peer) {
      ctx.peer = peer;
      display.replaceChildren(...peer.displays.map((d, i) => new Option('屏幕 ' + (i + 1), i)));
      display.value = String(peer.current_display);
      ctx.monitor = peer.displays[peer.current_display];
      if (!display.options.length) display.add(new Option('显示器'));
      // Native clients request the initial monitor subscription immediately after
      // PeerInfo.  The Web client previously only populated the selector, so the
      // remote video service never started and the session stayed black forever.
      if (!ctx.initialDisplayRequested) {
        const index = Number.isInteger(peer.current_display) ? peer.current_display : 0;
        ctx.initialDisplayRequested = true;
        try {
          // This runs before the first frame, so the normal input guard in
          // send() must not suppress the capture subscription bootstrap.
          ctx.session.send({ misc: { switch_display: { display: index } } });
          ctx.session.send({ misc: { capture_displays: { set: [index] } } });
          tell('已请求远端屏幕，等待首帧。');
        } catch (error) {
          ctx.initialDisplayRequested = false;
          tell('无法启动远程画面采集：' + (error.message || '发送显示器订阅失败'));
        }
      }
      controls();
    }
    if (misc?.switch_display) {
      ctx.monitor = misc.switch_display;
      display.value = String(ctx.monitor.display);
      ctx.input.setDisplay({ ...ctx.monitor, fit: fit() });
    }
    if (ctx.permissions[2] && (u?.clipboard || u?.multi_clipboards)) ctx.clipboard.receive(message);
    const result = misc?.game_result;
    if (result && ctx.request?.id === result.id) {
      if (result.status === 1) {
        pressed('game', ctx.request.game);
        tell('对方确认帧率上限 ' + result.fps + ' FPS，当前编码目标 ' + result.encoder_target + ' FPS。');
      } else tell('对方未应用画质请求，状态码 ' + result.status + '。');
      ctx.request = null;
    }
    const privacy = misc?.back_notification?.union?.privacy_mode_state;
    if (privacy !== undefined) {
      if ([4, 8, 9].includes(privacy)) pressed('privacy', privacy === 4);
      tell(({ 2: '隐私屏正在被其他会话使用', 3: '对方不支持隐私屏', 4: '对方已确认开启隐私屏',
        5: '对方未允许开启隐私屏', 8: '对方已确认关闭隐私屏', 9: '对方已关闭隐私屏' })[privacy]
        || '隐私屏状态未确认，回执码 ' + privacy);
    }
  }
  function stats(value) {
    diagnostics.record('stats', value);
    if (value.direct_only) {
      text('policy', '当前仅允许直连，不使用中转。');
      byId('policy').hidden = false;
    }
    if ('latency_ms' in value) {
      text('latency', Number.isFinite(value.latency_ms) ? Math.round(value.latency_ms) : '—');
    }
    if (value.route) {
      text('route-pill', value.route === 'direct' ? 'WebRTC 直连' :
        value.route === 'relay' ? value.transport === 'websocket-relay' ? 'WSS 中转' : 'WebRTC 中转' : '线路待确认');
      text('relay', value.route === 'relay' ? value.relay || '网关未返回节点' : '—');
    }
    if (value.directory_revision != null) text('revision', value.directory_revision);
  }

  function paint(ctx, { width, height, renderer, codec }) {
    diagnostics.record('frame', { width, height, renderer, codec, frame: ctx.frames + 1 });
    surface.classList.toggle('is-video', renderer === 'video');
    ctx.input.setDisplay({ ...ctx.monitor, width, height, fit: fit() });
    const format = width + ' × ' + height + '  ' + codec.toUpperCase();
    if (ctx.format !== format) text('format', ctx.format = format);
    ctx.frames++;
    if (ctx.painted) return;
    clearTimeout(ctx.deadline);
    ctx.painted = true;
    ctx.session.markPresented();
    empty.hidden = true;
    status('connected', '已连接');
    tell('点击远程画面使用键鼠。');
    setTimeout(() => {
      if (active === ctx && byId('notice').textContent === '点击远程画面使用键鼠。') tell('');
    }, 2400);
    controls();
    let last = performance.now();
    ctx.timer = setInterval(() => {
      const now = performance.now(), elapsed = now - last;
      text('fps', (ctx.frames * 1000 / elapsed).toFixed(1));
      text('rate', Math.round(ctx.bytes * 8 / elapsed));
      ctx.frames = ctx.bytes = 0;
      last = now;
    }, 1000);
  }

  async function connect(firstFrameAttempt = 0) {
    const target = id.value.trim();
    if (!target || active || !ready) return;
    lastDevice = target;
    const ctx = active = { id: target, frames: 0, bytes: 0, seq: 0, permissions: {}, firstFrameAttempt };
    let secret = password.value;
    password.value = '';
    controls();
    status('connecting', '正在准备连接', '正在检查浏览器的视频解码能力。');
    const notice = value => { if (active === ctx || !active && lastDevice === ctx.id) tell(value); };
    const fail = reason => { if (active === ctx) finish(reason); };
    try {
      const decoder = await createVideo({
        canvas, video, notice, send,
        paint: frame => { if (active === ctx) paint(ctx, frame); },
        fail: reason => fail('视频解码失败 · ' + reason),
      });
      if (active !== ctx) return decoder.close();
      ctx.decoder = decoder;
      await closing;
      if (active !== ctx) return;
      const session = await gateway(target, { password: secret, decoding: decoder.decoding, notice });
      secret = '';
      if (active !== ctx) return session.close();
      ctx.session = session;
      ctx.input = attachInput({
        surface, keyboard, notice,
        enabled: () => ctx.painted && ctx.permissions[0],
        onRelativeChange: on => pressed('relative', on),
        send: message => {
          diagnostics.record('input', { kind: Object.keys(message || {})[0] || 'unknown' });
          try { session.send(message); } catch (error) { if (active === ctx) notice(error.message); }
        },
      });
      ctx.input.setEnabled(false);
      ctx.clipboard = createClipboard({
        send: message => {
          if (active !== ctx || !ctx.painted || !ctx.permissions[2]) throw Error('剪贴板权限不可用');
          diagnostics.record('clipboard-send', { kind: message?.clipboard ? 'clipboard' : 'message' });
          session.send(message);
        },
        decompress, notice,
        onText: value => {
          diagnostics.record('clipboard-receive', { length: typeof value === 'string' ? value.length : 0 });
          ctx.remoteText = value;
          text('clip-status', '收到对方文本，点击“复制到本机”写入剪贴板。');
          controls();
        },
      });
      session.onState(({ state, detail }) => {
        if (active !== ctx) return;
        diagnostics.record('session-state', { state, detail });
        if (state === 'failed' || state === 'closed') return finish(detail || '连接已断开');
        if (state === 'authorized') {
          ctx.deadline = setTimeout(() => {
            if (active !== ctx || ctx.painted) return;
            const reason = '首帧超时：直连已建立但未收到视频数据';
            if (firstFrameRecovery(ctx.firstFrameAttempt) === 'retry') {
              const nextAttempt = ctx.firstFrameAttempt + 1;
              finish(`${reason}，正在自动重新连接`);
              tell(`${reason}，正在自动重试（${nextAttempt}/1）`);
              setTimeout(() => {
                if (!active && lastDevice === ctx.id) void connect(nextAttempt);
              }, 0);
            } else {
              fail(`${reason}。已自动重试 1 次仍失败，请检查被控端采集/编码，并改用中转后重试。`);
            }
          }, 30000);
        }
        if (states[state] && !ctx.painted) {
          status('connecting', states[state], detail || '正在通过同源网关协商连接。');
          text('revision', session.directory_revision ?? '—');
          if (detail) tell(detail);
        }
      });
      session.addMessageListener(message => { if (active === ctx) receive(ctx, message); });
      session.onFrame(frame => {
        if (active !== ctx) return;
        for (const f of frame.union?.[frame.union.$case]?.frames || []) ctx.bytes += f.data?.byteLength || 0;
        decoder.push(frame);
      });
      session.onStats(value => { if (active === ctx) stats(value); });
      await session.start({});
    } catch (error) {
      diagnostics.autoUploadFailure(error);
      fail(error.message || '连接失败');
    }
    finally { secret = ''; }
  }

  byId('connection').onsubmit = event => { event.preventDefault(); void connect(); };
  byId('disconnect').onclick = () => finish();
  byId('reconnect').onclick = () => { id.value = lastDevice; void connect(); };
  byId('view-mode').onchange = () => {
    surface.classList.toggle('native', !fit());
    active?.input?.setDisplay({ fit: fit() });
  };
  byId('fullscreen').onclick = async () => {
    try {
      if (document.fullscreenElement) await document.exitFullscreen();
      else await find('.viewer').requestFullscreen();
    } catch { tell('当前浏览器未允许全屏显示。'); }
  };
  document.addEventListener('fullscreenchange', () => {
    text('fullscreen', document.fullscreenElement ? '退出全屏' : '全屏');
  }, { signal: signal.signal });
  byId('keyboard').onclick = () => keyboard.focus({ preventScroll: true });
  byId('relative').onclick = () => active.input.toggleRelative();
  byId('cad').onclick = () => send({ key_event: { down: true, control_key: 100 } });
  byId('file').onclick = () => files.open();
  byId('game').onclick = () => changeQuality(byId('game').getAttribute('aria-pressed') !== 'true');
  quality.onchange = () => changeQuality(byId('game').getAttribute('aria-pressed') === 'true');
  display.onchange = () => {
    const index = Number(display.value);
    display.value = String(active.monitor?.display ?? active.peer.current_display);
    send({ misc: { switch_display: { display: index } } });
    send({ misc: { capture_displays: { set: [index] } } });
  };
  byId('privacy').onclick = () => {
    const on = byId('privacy').getAttribute('aria-pressed') !== 'true';
    if (on && !confirm('开启隐私屏会遮住对方的本地画面，并可能断开其他会话。确定开启？')) return;
    send({ misc: { toggle_privacy_mode: { on } } });
    tell('等待隐私屏状态回执。');
  };
  byId('restart').onclick = () => {
    if (!confirm('重启设备 ' + active.id + ' 将中断连接，未保存的内容可能丢失。确定重启？')) return;
    send({ misc: { restart_remote_device: true } });
    tell('已请求重启，等待对方设备响应。');
  };
  byId('paste').onclick = async () => {
    const ctx = active;
    try {
      await ctx.clipboard.readTextAndSend();
      if (ctx === active) text('clip-status', '文本已发出，对方写入结果未知。');
    } catch (error) { if (active === ctx) text('clip-status', error.message); }
  };
  byId('copy').onclick = async () => {
    const ctx = active;
    try {
      if (!navigator.clipboard?.writeText) throw Error('浏览器未允许写入剪贴板。');
      await navigator.clipboard.writeText(ctx.remoteText);
      if (ctx === active) text('clip-status', '已复制到本机剪贴板。');
    } catch (error) { if (ctx === active) text('clip-status', error.message); }
  };
  byId('feedback').onclick = async () => {
    const send = confirm('将上传已脱敏的 Web 诊断日志。确定上传？\n选择“取消”可导出文件。');
    try {
      if (send) {
        await diagnostics.upload('/api/feedback', '用户主动反馈');
        tell('诊断反馈已上传。');
      } else {
        diagnostics.exportFile();
        tell('诊断文件已导出。');
      }
    } catch (error) { tell(error.message || '反馈上传失败，可重试或导出文件。'); }
  };

  const dispose = () => {
    signal.abort();
    finish();
    files.element.remove();
  };
  window.addEventListener('pagehide', () => finish(), { signal: signal.signal });
  window.addEventListener('storage', event => {
    if ((event.key == null || event.key === 'mumudesk_console_token') && event.newValue !== account.token) {
      dispose();
      location.reload();
    }
  }, { signal: signal.signal });
  async function verify() {
    if (!account.token) return login(id.value);
    try {
      account.user ??= await api('POST', '/api/currentUser', { id: '', uuid: '' }, { skipUnauthorized: true });
      if (signal.signal.aborted) return;
      if (!account.user || typeof account.user !== 'object') throw Error('控制台未返回有效的登录信息。');
      ready = true;
      finish();
      if (id.value && !signal.signal.aborted) void connect();
    } catch (error) {
      if (signal.signal.aborted) return;
      if (error.status === 401 || error.status === 400) {
        clearToken();
        return login(id.value);
      }
      status('error', '暂时无法验证登录', error.message);
      tell('请检查网络后刷新页面。');
    }
  }
  void verify();
  return dispose;
}

if (!document.getElementById('app')) mountRemote(document.getElementById('remote-app'));
