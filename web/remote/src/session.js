/* Web remote session orchestration.
 * The gateway contract is deliberately narrow: the browser asks for a one-time
 * ticket, then uses WSS for signaling and, when direct WebRTC is unavailable,
 * for a separately authorized encrypted byte-stream relay. Device passwords
 * never leave the browser and are cleared by the caller after the ticket
 * exchange.
 *
 * This module does not invent a protocol when the gateway is unavailable. The
 * message codec is injected by the deployment that owns the protobuf bundle.
 */
import { createRtc } from './rtc.js';
import { createVideo } from './video.js';
import { attachInput } from './input.js';

const DEFAULT_TICKET_PATH = '/api/web/sessions';
const DEFAULT_RELAY_AUTH_PATH = '/api/relay/authorize';
const DEFAULT_USAGE_PATH = '/api/relay/sessions';
const DEFAULT_ACCOUNT_USAGE_PATH = '/api/account/usage-heartbeat';
const TICKET_TIMEOUT_MS = 15000;

async function jsonFetch(path, body, { fetchImpl = globalThis.fetch, token = '', timeout = TICKET_TIMEOUT_MS, requireSession = true } = {}) {
  if (typeof fetchImpl !== 'function') throw new Error('浏览器不支持 fetch');
  if (Object.prototype.hasOwnProperty.call(body || {}, 'password') ||
      Object.prototype.hasOwnProperty.call(body || {}, 'password_proof')) {
    throw new Error('禁止向网关发送设备密码或可复用证明');
  }
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), timeout);
  try {
    const headers = { Accept: 'application/json', 'Content-Type': 'application/json' };
    if (token) headers.Authorization = `Bearer ${token}`;
    const response = await fetchImpl(path, { method: 'POST', headers, body: JSON.stringify(body), signal: controller.signal });
    const text = await response.text();
    let data;
    try { data = text ? JSON.parse(text) : {}; } catch (_) { data = { error: text }; }
    if (!response.ok) throw new Error(data?.error || `票据请求失败（HTTP ${response.status}）`);
    const ticket = data.signal_ticket || data.relay_ticket || data.ticket;
    const sessionId = data.session_id || data.id || '';
    const signalUrl = data.signal_url || data.ws_url || '';
    if (requireSession && (!ticket || (!signalUrl && !sessionId))) throw new Error('网关未返回一次性票据或会话 ID');
    // Keep aliases for the old isolated gateway while making the Lux contract
    // explicit to callers. The ticket is sent in the first WSS frame, never URL.
    return {
      ...data,
      signal_ticket: data.signal_ticket || ticket,
      relay_ticket: data.relay_ticket || '',
      ticket,
      session_id: sessionId,
      signal_url: signalUrl,
    };
  } catch (error) {
    if (error?.name === 'AbortError') throw new Error('票据请求超时');
    throw error;
  } finally { clearTimeout(timer); }
}

function asBytes(value) {
  if (value instanceof Uint8Array) return value;
  if (value instanceof ArrayBuffer) return new Uint8Array(value);
  if (ArrayBuffer.isView(value)) return new Uint8Array(value.buffer, value.byteOffset, value.byteLength);
  return null;
}

function fromBase64(value) {
  if (typeof value !== 'string') return null;
  try {
    if (typeof atob === 'function') {
      const raw = atob(value);
      const out = new Uint8Array(raw.length);
      for (let i = 0; i < raw.length; i++) out[i] = raw.charCodeAt(i);
      return out;
    }
    return Uint8Array.from(Buffer.from(value, 'base64'));
  } catch (_) { return null; }
}

class WebSocketRelayTransport {
  constructor({ ws, onSocketOpen = () => {}, onReady = () => {}, onFrame = () => {}, onError = () => {}, onClose = () => {} } = {}) {
    this.ws = ws;
    this.onSocketOpen = onSocketOpen;
    this.onReady = onReady;
    this.onFrame = onFrame;
    this.onError = onError;
    this.onClose = onClose;
    this.closed = false;
    ws.binaryType = 'arraybuffer';
    ws.onopen = () => this.onSocketOpen();
    ws.onerror = (event) => this.onError(event instanceof Error ? event : Error('WSS 中继连接失败'));
    ws.onclose = () => { if (!this.closed) this.onClose(); };
    ws.onmessage = (event) => this._message(event.data);
  }

  async _message(raw) {
    try {
      if (typeof raw === 'string') {
        const message = JSON.parse(raw);
        if (message.type === 'error') throw Error(message.message || 'WSS 中继被拒绝');
        if (message.type === 'ready' || message.type === 'opened') { this.onReady(); return; }
        if (message.type === 'data' || message.type === 'frame') {
          const bytes = fromBase64(message.data || message.payload);
          if (!bytes) throw Error('WSS 中继数据格式错误');
          this.onFrame(bytes);
        }
        return;
      }
      if (typeof Blob !== 'undefined' && raw instanceof Blob) raw = await raw.arrayBuffer();
      const bytes = asBytes(raw);
      if (!bytes) throw Error('WSS 中继只接受二进制帧');
      this.onFrame(bytes);
    } catch (error) { this.onError(error); }
  }

  send(value) {
    if (this.closed || this.ws.readyState !== undefined && this.ws.readyState !== 1) throw Error('WSS 中继未连接');
    const bytes = asBytes(value);
    if (!bytes) throw TypeError('WSS 中继需要二进制消息');
    this.ws.send(bytes);
  }

  buffered() { return Number(this.ws.bufferedAmount) || 0; }

  close() {
    if (this.closed) return;
    this.closed = true;
    try { this.ws.close(); } catch (_) {}
  }
}

function wsUrl(value) {
  const url = new URL(value, globalThis.location?.href || 'https://desk.521015.xyz/');
  // The API returns a relative HTTPS path in the usual deployment. Map that
  // same-origin URL to WSS while still rejecting an explicitly supplied WS URL.
  if (!/^[a-z][a-z\d+.-]*:/i.test(String(value)) && url.protocol === 'https:') url.protocol = 'wss:';
  if (url.protocol !== 'wss:') throw new Error('信令地址必须使用 WSS');
  return url.toString();
}

export class WebRemoteSession {
  constructor({
    deviceId,
    token,
    ticketPath = DEFAULT_TICKET_PATH,
    relayAuthorizePath = DEFAULT_RELAY_AUTH_PATH,
    usagePath = DEFAULT_USAGE_PATH,
    accountUsagePath = DEFAULT_ACCOUNT_USAGE_PATH,
    loginMethod = 'request-approval',
    requestedCaps = [],
    clientCodecs = [],
    fetchImpl,
    WebSocketImpl = globalThis.WebSocket,
    rtcFactory = createRtc,
    videoFactory = createVideo,
    inputFactory = attachInput,
    encodeMessage,
    decodeMessage,
    onState = () => {},
    onStats = () => {},
    onNotice = () => {},
  } = {}) {
    if (!deviceId) throw new TypeError('deviceId is required');
    if (typeof encodeMessage !== 'function' || typeof decodeMessage !== 'function') {
      throw new TypeError('protobuf encodeMessage/decodeMessage must be supplied by the deployment');
    }
    this.deviceId = String(deviceId);
    this.token = token || '';
    this.ticketPath = ticketPath;
    this.relayAuthorizePath = relayAuthorizePath;
    this.usagePath = usagePath;
    this.accountUsagePath = accountUsagePath;
    this.loginMethod = loginMethod;
    this.requestedCaps = requestedCaps;
    this.clientCodecs = clientCodecs;
    this.fetchImpl = fetchImpl;
    this.WebSocketImpl = WebSocketImpl;
    this.rtcFactory = rtcFactory;
    this.videoFactory = videoFactory;
    this.inputFactory = inputFactory;
    this.encodeMessage = encodeMessage;
    this.decodeMessage = decodeMessage;
    this.onState = onState;
    this.onStats = onStats;
    this.onNotice = onNotice;
    this.state = 'idle';
    this.route = 'unknown';
    this.ws = null;
    this.transport = null;
    this.video = null;
    this.input = null;
    this.ticket = null;
    this.authorization = null;
    this._closed = false;
    this._startedAt = 0;
    this._seq = 0;
    this._ui = null;
    this._relaySwitching = false;
    this._relayWs = null;
    this._messageListeners = new Set();
    this._frameListeners = new Set();
    this._firstFrame = false;
    this._txBytes = 0;
    this._rxBytes = 0;
    this._usageSeq = 0;
    this._usageReported = false;
  }

  setState(state, detail = '') { this.state = state; this.onState({ state, detail }); }

  addMessageListener(callback) {
    if (typeof callback !== 'function') throw new TypeError('message listener must be a function');
    this._messageListeners.add(callback);
    return () => this._messageListeners.delete(callback);
  }

  onFrame(callback) {
    if (typeof callback !== 'function') throw new TypeError('frame listener must be a function');
    this._frameListeners.add(callback);
    return () => this._frameListeners.delete(callback);
  }

  async start({ canvas, video, surface, keyboard, iceServers, passwordProof } = {}) {
    if (this.state !== 'idle' && this.state !== 'closed') throw new Error('远控会话已启动');
    this._closed = false;
    this._txBytes = 0;
    this._rxBytes = 0;
    this._usageSeq = 0;
    this._usageReported = false;
    this._ui = { canvas, video, surface, keyboard, iceServers };
    this.setState('requesting-ticket');
    const ticketBody = {
      peer_id: this.deviceId,
      login_method: this.loginMethod,
      requested_caps: this.requestedCaps,
      client_codecs: this.clientCodecs,
    };
    const authorization = await jsonFetch(this.relayAuthorizePath, {
      peer_id: this.deviceId,
      requested_route: 'auto',
    }, { fetchImpl: this.fetchImpl, token: this.token, requireSession: false });
    this.authorization = authorization;
    if (authorization.direct_only === true) {
      this.onStats({ route: 'direct-only', relay_authorization: authorization });
      this.onNotice('服务端余额策略要求仅允许打洞直连，中转不会尝试。');
    }
    // Device passwords and derived proofs are exchanged only after the secure
    // peer channel is authorized. They must never be sent to the REST ticket
    // endpoint or placed in a URL.
    this.ticket = await jsonFetch(this.ticketPath, ticketBody, { fetchImpl: this.fetchImpl, token: this.token });
    this._usageRole = this.ticket.role === 'contributor' ? 'contributor' : 'consumer';
    this.setState('signaling');
    const signal = this.ticket.signal_url || this.ticket.ws_url ||
      `/api/web/sessions/${encodeURIComponent(this.ticket.session_id)}/signal`;
    const ws = new this.WebSocketImpl(wsUrl(signal));
    this.ws = ws;
    ws.onopen = () => this.sendSignal('open', { signal_ticket: this.ticket.signal_ticket });
    ws.onerror = () => this.fail('WSS 信令连接失败');
    ws.onclose = () => { if (!this._closed && this.state !== 'connected') this.fail('WSS 信令已关闭'); };
    ws.onmessage = (event) => this._signal(event.data, { canvas, video, surface, keyboard, iceServers });
    return this;
  }

  async _signal(raw, ui) {
    let message;
    try { message = typeof raw === 'string' ? JSON.parse(raw) : raw; } catch (_) { this.fail('WSS 信令格式错误'); return; }
    try {
      if (typeof message?.payload === 'string') {
        const payload = JSON.parse(message.payload);
        message = { ...payload, ...message, payload };
      } else if (message?.payload && typeof message.payload === 'object') {
        message = { ...message.payload, ...message };
      }
      if (message.type === 'error') throw new Error(message.message || '网关拒绝会话');
      if (message.type === 'answer') {
        await this.transport?.setAnswer(message.sdp);
        return;
      }
      if (message.type === 'candidate' || message.type === 'ice_candidate') {
        await this.transport?.addCandidate(message.candidate);
        return;
      }
      if (message.type === 'offer' || message.type === 'ready') {
        await this.openTransport(message, ui);
        return;
      }
      if (message.type === 'route') {
        this.route = message.route === 'relay' ? 'relay' : message.route === 'direct' ? 'direct' : 'unknown';
        this.onStats({ route: this.route, relay: message.relay || null });
        return;
      }
      if (message.type === 'relay_required' || message.type === 'relay') {
        await this._switchToRelay(ui, message.reason || '网关要求中继');
      }
    } catch (error) { this.fail(error?.message || String(error)); }
  }

  async _ensureMedia({ canvas, video, surface, keyboard }) {
    if (!this.video) {
      this.video = await this.videoFactory({
        canvas, video,
        send: (misc) => this.sendMessage(misc),
        paint: (stats) => this.onStats({ ...stats, route: this.route }),
        notice: this.onNotice,
        fail: (reason) => this.onNotice(`视频解码失败：${reason}`),
      });
    }
    if (!this.input && surface && keyboard) {
      this.input = this.inputFactory({
        surface, keyboard,
        send: (message) => this.sendMessage(message),
        enabled: () => this.state === 'connected',
        notice: this.onNotice,
      });
    }
  }

  async _requestRelay() {
    if (this.authorization?.direct_only === true) {
      throw new Error('账户余额不足，服务端要求仅允许打洞直连');
    }
    const allowed = this.ticket?.allowed_transports;
    if (Array.isArray(allowed) && !allowed.some((value) =>
      ['websocket-relay', 'wss-relay', 'relay'].includes(String(value)))) {
      throw new Error('网关未允许 WSS 中继');
    }
    const path = `/api/web/sessions/${encodeURIComponent(this.ticket.session_id)}/relay`;
    return jsonFetch(path, {}, {
      fetchImpl: this.fetchImpl,
      token: this.token,
      requireSession: false,
    });
  }

  async _openRelay(ui, reason) {
    const relay = await this._requestRelay();
    const signal = relay.relay_url || relay.ws_url ||
      `/api/web/sessions/${encodeURIComponent(this.ticket.session_id)}/relay`;
    const ws = new this.WebSocketImpl(wsUrl(signal));
    this._relayWs = ws;
    const transport = new WebSocketRelayTransport({
      ws,
      onSocketOpen: () => {
        ws.send(JSON.stringify({ type: 'open', seq: ++this._seq, payload: { relay_ticket: relay.relay_ticket || relay.ticket } }));
      },
      onReady: () => {
        this.route = 'relay';
        this.onStats({ route: 'relay', relay: relay.relay_id || null, directory_revision: this.ticket.directory_revision || null });
        this.setState('transport-open', 'WSS 中继已建立，等待授权后的首帧');
        this._startedAt = performance.now?.() || Date.now();
      },
      onFrame: (bytes) => this._message(bytes),
      onError: (error) => this.fail(error?.message || String(error)),
      onClose: () => { if (!this._closed) this.fail('WSS 中继已关闭'); },
    });
    this.transport = transport;
    await this._ensureMedia(ui);
    // A test double may already be open. The first frame is still the
    // one-time relay ticket, never a URL query parameter.
    if (ws.readyState === 1) {
      ws.send(JSON.stringify({ type: 'open', seq: ++this._seq, payload: { relay_ticket: relay.relay_ticket || relay.ticket } }));
    }
    this.onNotice(`WebRTC 直连失败，已申请 WSS 中继${reason ? `：${reason}` : ''}，等待网关确认。`);
  }

  async _switchToRelay(ui, reason) {
    if (this._closed || this._relaySwitching || this.route === 'relay') return;
    this._relaySwitching = true;
    try {
      this.transport?.close?.();
      this.transport = null;
      await this._openRelay(ui, reason);
    } catch (error) {
      this.fail(`WSS 中继启动失败：${error?.message || error}`);
    } finally { this._relaySwitching = false; }
  }

  async openTransport(signal, { canvas, video, surface, keyboard, iceServers }) {
    if (this.transport) return;
    const sendSignal = (type, payload) => this.sendSignal(type, payload);
    const selectedIceServers = Array.isArray(iceServers) ? iceServers : (this.ticket?.ice_servers || []);
    try {
      const rtc = await this.rtcFactory({
        iceServers: selectedIceServers,
        onCandidate: (candidate) => sendSignal('ice_candidate', { candidate }),
        onFallback: (reason) => { void this._switchToRelay({ canvas, video, surface, keyboard }, reason); },
        onRoute: (route, details = {}) => {
          this.route = route;
          this.onStats({ route, ...details, relay: this.ticket?.relay || null, directory_revision: this.ticket?.directory_revision || null });
        },
        onOpen: (details = {}) => {
          this.setState('transport-open', 'WebRTC 数据通道已建立，等待授权后的首帧');
          this.onStats({ ...details, route: this.route });
          this._startedAt = performance.now?.() || Date.now();
        },
        onFrame: (bytes) => this._message(bytes),
      });
      this.transport = rtc;
      await this._ensureMedia({ canvas, video, surface, keyboard });
      sendSignal('offer', { sdp: rtc.offer, session_key: rtc.sessionKey });
    } catch (error) {
      await this._switchToRelay({ canvas, video, surface, keyboard }, error?.message || 'WebRTC 不可用');
    }
  }

  sendSignal(type, payload) {
    if (!this.ws || this.ws.readyState !== undefined && this.ws.readyState !== 1) return;
    this.ws.send(JSON.stringify({ type, seq: ++this._seq, payload }));
  }

  _message(bytes) {
    const raw = asBytes(bytes);
    if (raw) this._rxBytes += raw.byteLength;
    let message;
    try { message = this.decodeMessage(bytes); } catch (error) { this.fail(`协议消息解析失败：${error?.message || error}`); return; }
    for (const listener of this._messageListeners) {
      try { listener(message); } catch (error) { this.onNotice(`协议消息处理失败：${error?.message || error}`); }
    }
    const frame = message?.video_frame || message?.videoFrame ||
      (message?.union?.$case === 'video_frame' ? message.union.video_frame : null);
    if (frame) {
      if (!this._firstFrame) {
        this._firstFrame = true;
        this.setState('connected', '已收到真实首帧');
      }
      this.video?.push?.(frame);
      for (const listener of this._frameListeners) {
        try { listener(frame); } catch (error) { this.onNotice(`视频帧回调失败：${error?.message || error}`); }
      }
    }
    if (message?.route) this.onStats(message.route);
    if (message?.union?.$case === 'misc' && message.union.misc?.union?.$case === 'video_received') {
      this.onStats({ videoReceived: true, route: this.route });
    }
  }

  sendMessage(message) {
    if (!this.transport) throw new Error('远控尚未连接');
    const data = this.encodeMessage(message);
    const raw = asBytes(data);
    if (raw) this._txBytes += raw.byteLength;
    this.transport.send(data);
  }

  async _reportUsage() {
    if (this._usageReported || !this.ticket?.session_id || this.route !== 'relay' || typeof this.fetchImpl !== 'function') return;
    this._usageReported = true;
    const path = `${this.usagePath.replace(/\/$/, '')}/${encodeURIComponent(this.ticket.session_id)}/usage`;
    const seq = ++this._usageSeq;
    try {
      await jsonFetch(path, {
        role: this._usageRole || 'consumer',
        seq,
        tx_bytes: this._txBytes,
        rx_bytes: this._rxBytes,
        route: 'relay',
        observed_at: Math.floor(Date.now() / 1000),
      }, { fetchImpl: this.fetchImpl, token: this.token, requireSession: false });
    } catch (error) {
      this.onNotice(`流量计量回执未确认：${error?.message || error}`);
    }
  }

  async _closeGatewaySession() {
    const sessionId = this.ticket?.session_id;
    if (!sessionId || typeof this.fetchImpl !== 'function') return;
    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), TICKET_TIMEOUT_MS);
    try {
      const headers = { Accept: 'application/json' };
      if (this.token) headers.Authorization = `Bearer ${this.token}`;
      const response = await this.fetchImpl(`/api/web/sessions/${encodeURIComponent(sessionId)}`, {
        method: 'DELETE', headers, signal: controller.signal,
      });
      if (!response?.ok && response?.status !== 404 && response?.status !== 410) {
        this.onNotice(`网关会话关闭未确认（HTTP ${response?.status ?? '未知'}）`);
      }
    } catch (error) {
      this.onNotice(`网关会话关闭未确认：${error?.message || error}`);
    } finally { clearTimeout(timer); }
  }

  async _reportAccountUsage() {
    if (!this._firstFrame || !this.ticket?.session_id || typeof this.fetchImpl !== 'function') return;
    const started = Number(this._startedAt);
    const elapsedMs = Number.isFinite(started) && started > 0
      ? Math.max(1, (performance.now?.() || Date.now()) - started)
      : 0;
    const activeSeconds = Math.max(1, Math.floor(elapsedMs / 1000));
    try {
      const controller = new AbortController();
      const timer = setTimeout(() => controller.abort(), TICKET_TIMEOUT_MS);
      try {
        const headers = { Accept: 'application/json', 'Content-Type': 'application/json' };
        if (this.token) headers.Authorization = `Bearer ${this.token}`;
        const response = await this.fetchImpl(this.accountUsagePath, {
          method: 'POST', headers,
          body: JSON.stringify({ session_id: this.ticket.session_id, active_seconds: activeSeconds, observed_at: Math.floor(Date.now() / 1000) }),
          signal: controller.signal,
        });
        if (!response?.ok) this.onNotice(`使用时长回执未确认（HTTP ${response?.status ?? '未知'}）`);
      } finally { clearTimeout(timer); }
    } catch (error) { this.onNotice(`使用时长回执未确认：${error?.message || error}`); }
  }

  fail(reason) { if (!this._closed) { this.setState('failed', reason); this.onNotice(reason); this.close(); } }

  close() {
    if (this._closed) return;
    void this._reportUsage();
    void this._reportAccountUsage();
    void this._closeGatewaySession();
    this._closed = true;
    this.input?.dispose?.();
    this.video?.close?.();
    this.transport?.close?.();
    try { this.ws?.close?.(); } catch (_) {}
    this.input = this.video = this.transport = this.ws = null;
    this._frameListeners.clear();
    this._firstFrame = false;
    if (this.state !== 'failed') this.setState('closed');
  }
}

export { jsonFetch, wsUrl };




