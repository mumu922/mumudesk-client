/* Web remote session orchestration.
 * The gateway contract is deliberately narrow: the browser asks for a one-time
 * ticket, then uses WSS for signaling and, when direct WebRTC is unavailable,
 * for a separately authorized encrypted byte-stream relay. Only the peer
 * protocol handles device authentication. The gateway never receives proofs.
 */
import { createRtc } from './rtc.js';
import { createVideo } from './video.js';
import { attachInput } from './input.js';

const DEFAULT_TICKET_PATH = '/api/web/sessions';
const DEFAULT_RELAY_AUTH_PATH = '/api/relay/authorize';
const DEFAULT_USAGE_PATH = '/api/relay/sessions';
const DEFAULT_ACCOUNT_USAGE_PATH = '/api/account/usage-heartbeat';
const TICKET_TIMEOUT_MS = 30000;
const MAX_HANDSHAKE_RETRIES = 3;

async function jsonFetch(path, body, {
  fetchImpl = globalThis.fetch, token = '', timeout = TICKET_TIMEOUT_MS,
  requireSession = true, signal, keepalive = false,
} = {}) {
  if (typeof fetchImpl !== 'function') throw new Error('浏览器不支持 fetch');
  if (Object.prototype.hasOwnProperty.call(body || {}, 'password') ||
      Object.prototype.hasOwnProperty.call(body || {}, 'password_proof')) {
    throw new Error('禁止向网关发送设备密码或可复用证明');
  }
  const controller = new AbortController();
  const abort = () => controller.abort();
  const timer = setTimeout(abort, timeout);
  signal?.addEventListener('abort', abort, { once: true });
  try {
    signal?.throwIfAborted();
    const headers = { Accept: 'application/json', 'Content-Type': 'application/json' };
    if (token) headers.Authorization = `Bearer ${token}`;
    const response = await fetchImpl(path, {
      method: 'POST', headers, body: JSON.stringify(body), signal: controller.signal,
      mode: 'same-origin', redirect: 'error', keepalive,
    });
    const text = await response.text();
    let data;
    try { data = text ? JSON.parse(text) : {}; } catch (_) { data = null; }
    if (!response.ok) {
      const gatewayEndpoint = path === DEFAULT_TICKET_PATH
        || path === DEFAULT_RELAY_AUTH_PATH
        || path.startsWith('/api/web/sessions/');
      const errorText = typeof data?.error === 'string' ? data.error.trim() : '';
      const missingEndpoint = gatewayEndpoint && response.status === 404
        && (!errorText || ['接口不存在', 'Not Found', 'not found'].includes(errorText));
      const message = missingEndpoint
        ? '生产 Web 远控网关未配置，无法连接。请联系管理员部署 Gateway。'
        : errorText || `请求失败（HTTP ${response.status}）`;
      throw new Error(message);
    }
    if (!data || typeof data !== 'object' || Array.isArray(data)) throw new Error('网关响应格式错误');
    if (!requireSession) return data;
    const ticket = data.signal_ticket || data.ticket;
    const sessionId = data.session_id || data.id || '';
    const signalUrl = data.signal_url || data.ws_url || '';
    if (typeof ticket !== 'string' || !ticket || (!signalUrl && !sessionId)) throw new Error('网关未返回一次性票据或会话 ID');
    // Keep aliases for the old isolated gateway while making the gateway contract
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
  } finally {
    clearTimeout(timer);
    signal?.removeEventListener('abort', abort);
  }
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
    this.onReady = onReady;
    this.onFrame = onFrame;
    this.onError = onError;
    this.onClose = onClose;
    this.closed = false;
    this.ready = false;
    ws.binaryType = 'arraybuffer';
    ws.onopen = () => {
      if (this.closed || this.sentTicket) return;
      this.sentTicket = true;
      try { onSocketOpen(); } catch (error) { this.onError(error); }
    };
    ws.onerror = () => { if (!this.closed) this.onError(Error('WSS 中继连接失败')); };
    ws.onclose = () => { if (!this.closed) this.onClose(); };
    ws.onmessage = (event) => this._message(event.data);
  }

  async _message(raw) {
    if (this.closed) return;
    try {
      if (typeof raw === 'string') {
        const message = JSON.parse(raw);
        if (message.type === 'error') throw Error(message.message || 'WSS 中继被拒绝');
        if (message.type === 'closed' || message.type === 'ended') throw Error('WSS 中继已结束');
        if (message.type === 'ready' || message.type === 'opened') {
          if (!this.sentTicket) throw Error('WSS 中继票据尚未发送');
          if (this.ready) return;
          this.ready = true;
          this.onReady({ ...message.payload, ...message });
          return;
        }
        if (message.type === 'data' || message.type === 'frame') {
          if (!this.ready) throw Error('WSS 中继尚未确认');
          const bytes = fromBase64(message.data || message.payload);
          if (!bytes) throw Error('WSS 中继数据格式错误');
          this.onFrame(bytes);
        }
        return;
      }
      if (!this.ready) throw Error('WSS 中继尚未确认');
      if (typeof Blob !== 'undefined' && raw instanceof Blob) raw = await raw.arrayBuffer();
      if (this.closed) return;
      const bytes = asBytes(raw);
      if (!bytes) throw Error('WSS 中继只接受二进制帧');
      this.onFrame(bytes);
    } catch (error) { if (!this.closed) this.onError(error); }
  }

  send(value) {
    if (this.closed || !this.ready || this.ws.readyState !== undefined && this.ws.readyState !== 1) throw Error('WSS 中继未连接');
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
  const origin = new URL(globalThis.location?.href || 'https://desk.521015.xyz/');
  const invalid = () => new Error('信令和中继必须使用同源 WSS，地址不能带凭据、查询参数或片段');
  if (typeof value !== 'string' || !value || origin.protocol !== 'https:') throw invalid();
  origin.protocol = 'wss:';
  let url;
  try { url = new URL(value, origin); } catch { throw invalid(); }
  if (url.origin !== origin.origin || url.protocol !== 'wss:' || url.username || url.password || /[?#]/.test(url.href)) throw invalid();
  return url.toString();
}

function directOnly(auth) {
  const allowed = auth.allowed === undefined ? auth.direct_only === false : auth.allowed === true;
  return !allowed || auth.direct_only === true || auth.route === 'direct_only' || auth.degrade === 'direct_only';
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
    fetchImpl = globalThis.fetch?.bind(globalThis),
    WebSocketImpl = globalThis.WebSocket,
    rtcFactory = createRtc,
    videoFactory = createVideo,
    inputFactory = attachInput,
    encodeMessage,
    decodeMessage,
    peerProtocol,
    externalMedia = false,
    onState = () => {},
    onStats = () => {},
    onNotice = () => {},
    maxHandshakeRetries = MAX_HANDSHAKE_RETRIES,
  } = {}) {
    if (!deviceId) throw new TypeError('deviceId is required');
    if (peerProtocol && !['open', 'send', 'receive', 'close'].every(key => typeof peerProtocol[key] === 'function')) {
      throw new TypeError('peerProtocol must provide open/send/receive/close');
    }
    if (!peerProtocol && (typeof encodeMessage !== 'function' || typeof decodeMessage !== 'function')) {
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
    this.peerProtocol = peerProtocol;
    this.externalMedia = externalMedia;
    this.onState = onState;
    this.onStats = onStats;
    this.onNotice = onNotice;
    this.state = 'idle';
    this.route = 'unknown';
    this._usageRoute = null;
    this._usageNodeId = null;
    this.ws = null;
    this.transport = null;
    this.video = null;
    this.input = null;
    this.ticket = null;
    this.authorization = null;
    this._closed = false;
    this._messageListeners = new Set();
    this._frameListeners = new Set();
    this._retryCount = 0;
    this.maxHandshakeRetries = Math.max(0, Math.trunc(maxHandshakeRetries));
    this._retrying = false;
    this._startUi = {};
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

  async start({ canvas, video, surface, keyboard, iceServers } = {}) {
    if (!this._closed && this.state !== 'idle') throw new Error('远控会话已启动');
    this._startUi = { canvas, video, surface, keyboard, iceServers };
    if (!this._retrying) this._retryCount = 0;
    this._retrying = false;
    this._closed = false;
    this._attempt = new AbortController();
    const { signal } = this._attempt;
    this._startedAt = null;
    this._seq = 0;
    this._opening = false;
    this._relaySwitching = false;
    this.route = 'unknown';
    this._usageRoute = null;
    this._usageNodeId = null;
    this._txBytes = 0;
    this._rxBytes = 0;
    this._usageSeq = 0;
    const ui = { canvas, video, surface, keyboard, iceServers };
    this.setState('requesting-ticket');
    const ticketBody = {
      peer_id: this.deviceId,
      login_method: this.loginMethod,
      requested_caps: this.requestedCaps,
      client_codecs: this.clientCodecs,
    };
    const options = { fetchImpl: this.fetchImpl, token: this.token, signal };
    try {
      const auth = await jsonFetch(this.relayAuthorizePath, {
        peer_id: this.deviceId,
        requested_route: 'auto',
      }, { ...options, requireSession: false });
      if (signal.aborted) return;
      this.authorization = auth;
      // Metering uses the server's accounting route names.  `relay` is a
      // transport label used by the browser UI, not an accepted settlement
      // route.  Keep the authorization response as the source of truth and
      // fall back to official for the legacy auto-authorize response.
      this._usageRoute = ['official', 'contributor', 'direct'].includes(auth.route)
        ? auth.route : 'official';
      if (directOnly(auth)) {
        this.onStats({ direct_only: true });
        this.onNotice(`${auth.message || '未获中转授权'}，仅允许打洞直连，中转不会尝试。`);
      }
      const ticket = await jsonFetch(this.ticketPath, ticketBody, options);
      if (signal.aborted) {
        await this._closeGatewaySession(ticket.session_id);
        return;
      }
      this.ticket = ticket;
      this._usageRole = ticket.role === 'contributor' ? 'contributor' : 'consumer';
      const url = ticket.signal_url || `/api/web/sessions/${encodeURIComponent(ticket.session_id)}/signal`;
      const ws = new this.WebSocketImpl(wsUrl(url));
      this.ws = ws;
      this._waitForGateway('WSS 信令连接超时');
      ws.onopen = () => {
        if (signal.aborted || this._seq) return;
        try { this.sendSignal('open', { signal_ticket: ticket.signal_ticket }); }
        catch (error) { this.fail(error.message); }
      };
      ws.onerror = () => { if (!signal.aborted) this.fail('WSS 信令连接失败'); };
      ws.onclose = () => { if (!signal.aborted) this.fail('WSS 信令已关闭'); };
      ws.onmessage = (event) => { if (!signal.aborted) return this._signal(event.data, ui); };
      this.setState('signaling');
      return this;
    } catch (error) {
      if (signal.aborted) return;
      if (this._retryOrFail(error?.message || '申请会话失败')) return this;
      this.fail(error?.message || '申请会话失败');
      throw error;
    }
  }

  _waitForGateway(reason, onTimeout = null) {
    clearTimeout(this._gatewayTimer);
    this._gatewayTimer = setTimeout(() => {
      if (typeof onTimeout === 'function' && !this._closed && this.state === 'signaling' && !this._relaySwitching) {
        void onTimeout(reason);
      } else {
        this.fail(reason);
      }
    }, TICKET_TIMEOUT_MS);
  }

  _retryOrFail(reason) {
    if (this._closed || this.state === 'connected') return false;
    // Retry only failures that can be repaired by obtaining a fresh ticket or
    // reopening the transport. Policy, identity and URL validation failures
    // are deterministic and must be surfaced immediately.
    const retryable = /超时|WSS 信令连接失败|WSS 信令已关闭|WSS 中继启动失败|WSS 中继已关闭|申请会话失败|请求失败/.test(String(reason));
    if (!retryable) return false;
    if (this._retryCount >= this.maxHandshakeRetries) return false;
    this._retryCount += 1;
    const ui = this._startUi;
    const oldSessionId = this.ticket?.session_id;
    clearTimeout(this._gatewayTimer);
    this._attempt?.abort();
    for (const resource of [this.transport, this.ws]) {
      try { resource?.close?.(); } catch (error) { this.onNotice(`重试时释放连接失败：${error.message}`); }
    }
    this.transport = this.ws = null;
    this.ticket = this.authorization = null;
    this._usageRoute = null;
    this._usageNodeId = null;
    this.route = 'unknown';
    this._opening = false;
    this._relaySwitching = false;
    this._seq = 0;
    this._retrying = true;
    this.setState('retrying', `${reason}，正在重试（${this._retryCount}/${this.maxHandshakeRetries}）`);
    void this._closeGatewaySession(oldSessionId).finally(() => {
      if (this._closed) return;
      this.state = 'idle';
      this.start(ui).catch(error => this.fail(error?.message || '重试失败'));
    });
    return true;
  }

  async _signal(raw, ui) {
    const { signal } = this._attempt;
    let message;
    try { message = typeof raw === 'string' ? JSON.parse(raw) : raw; } catch (_) { this.fail('WSS 信令格式错误'); return; }
    try {
      if (typeof message?.payload === 'string') {
        const payload = JSON.parse(message.payload);
        message = { ...payload, ...message, payload };
      } else if (message?.payload && typeof message.payload === 'object') {
        message = { ...message.payload, ...message };
      }
      if (message.session_id && message.session_id !== this.ticket.session_id) throw new Error('网关会话不匹配');
      if (['error', 'closed', 'ended', 'revoked', 'rejected'].includes(message.type)) {
        throw new Error(message.message || '网关会话被拒绝或已结束');
      }
      if (message.signed_id_pk && ['ready', 'offer', 'answer'].includes(message.type)) {
        this.ticket.signed_id_pk = message.signed_id_pk;
      }
      if (message.type === 'answer') {
        if (!this._relaySwitching) await this.transport?.setAnswer(message.sdp);
        return;
      }
      if (message.type === 'candidate' || message.type === 'ice_candidate') {
        if (!this._relaySwitching) await this.transport?.addCandidate(message.candidate);
        return;
      }
      if (message.type === 'offer' || message.type === 'ready') {
        await this.openTransport(message, ui);
        return;
      }
      if (message.type === 'relay_required' || message.type === 'relay') {
        await this._switchToRelay(ui, message.reason || '网关要求中继');
      }
    } catch (error) {
      if (!signal.aborted) this.fail(error?.message || String(error));
    }
  }

  async _ensureMedia({ canvas, video, surface, keyboard }) {
    if (this.externalMedia) return;
    const { signal } = this._attempt;
    if (!this.video) {
      const decoder = await this.videoFactory({
        canvas, video,
        send: (misc) => { if (!signal.aborted) this.sendMessage(misc); },
        paint: (stats) => {
          if (signal.aborted) return;
          this.markPresented();
          this.onStats({ ...stats, route: this.route });
        },
        notice: this.onNotice,
        fail: (reason) => { if (!signal.aborted) this.fail(`视频解码失败：${reason}`); },
      });
      if (signal.aborted) { decoder.close?.(); return; }
      this.video = decoder;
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

  markPresented() {
    if (this._closed || this.state !== 'transport-open') return;
    this._startedAt = performance.now();
    this.setState('connected', '已显示远端首帧');
  }

  _openPeer(transport, details) {
    if (this._closed || this.state !== 'signaling') return;
    const { signal } = this._attempt;
    try {
      this.peerProtocol?.open({
        ticket: this.ticket, transport, remoteFingerprint: details.remoteFingerprint || '',
        sendRaw: bytes => {
          if (signal.aborted) throw new Error('远控已断开');
          this._sendRaw(bytes);
        },
        fail: reason => { if (!signal.aborted) this.fail(reason); },
      });
      if (!signal.aborted) this.setState('transport-open', '传输已建立，等待授权后的首帧');
    } catch (error) {
      this.fail(`设备身份验证失败：${error?.message || error}`);
    }
  }

  async _requestRelay() {
    if (!this.authorization || directOnly(this.authorization)) {
      throw new Error('未获中转授权，仅允许打洞直连');
    }
    const allowed = this.ticket?.allowed_transports;
    if (Array.isArray(allowed) && !allowed.some((value) =>
      ['websocket-relay', 'wss-relay', 'relay'].includes(String(value)))) {
      throw new Error('网关未允许 WSS 中继');
    }
    if (!this.peerProtocol) throw new Error('缺少端到端认证，无法安全使用 WSS 中继');
    if (!this.ticket.session_id) throw new Error('缺少中继会话 ID');
    const path = `/api/web/sessions/${encodeURIComponent(this.ticket.session_id)}/relay`;
    return jsonFetch(path, {}, {
      fetchImpl: this.fetchImpl,
      token: this.token,
      requireSession: false,
      signal: this._attempt.signal,
    });
  }

  async _openRelay(ui, reason) {
    const { signal } = this._attempt;
    const relay = await this._requestRelay();
    if (signal.aborted) return;
    if (typeof relay.relay_ticket !== 'string' || !relay.relay_ticket) throw Error('缺少一次性中继票据');
    const url = relay.relay_url || relay.ws_url ||
      `/api/web/sessions/${encodeURIComponent(this.ticket.session_id)}/relay`;
    const endpoint = wsUrl(url);
    this._waitForGateway('WSS 中继连接超时');
    await (this._mediaReady ??= this._ensureMedia(ui));
    if (signal.aborted) return;
    this.sendSignal('relay_required', {});
    const ws = new this.WebSocketImpl(endpoint);
    const transport = new WebSocketRelayTransport({
      ws,
      onSocketOpen: () => {
        ws.send(JSON.stringify({ type: 'open', seq: 1, payload: { relay_ticket: relay.relay_ticket } }));
      },
      onReady: details => {
        clearTimeout(this._gatewayTimer);
        if (details.session_id && details.session_id !== this.ticket.session_id) throw Error('中继会话不匹配');
        if (details.signed_id_pk) this.ticket.signed_id_pk = details.signed_id_pk;
        if (details.node_id || relay.node_id || details.relay_id || relay.relay_id) {
          this._usageNodeId = details.node_id || relay.node_id || details.relay_id || relay.relay_id;
        }
        this.route = 'relay';
        this.onStats({
          route: 'relay', transport: 'websocket-relay', relay: this._usageNodeId,
          directory_revision: this.ticket.directory_revision ?? null,
        });
        this._openPeer('relay', {});
      },
      onFrame: (bytes) => this._message(bytes),
      onError: (error) => this.fail(error?.message || String(error)),
      onClose: () => { if (!this._closed) this.fail('WSS 中继已关闭'); },
    });
    this.transport = transport;
    this._usageNodeId = relay.node_id || relay.relay_id || null;
    if (ws.readyState === 1) ws.onopen();
    if (!signal.aborted) this.onNotice(`已申请 WSS 中继${reason ? `：${reason}` : ''}，等待网关确认。`);
  }

  async _switchToRelay(ui, reason) {
    if (this._closed || this._relaySwitching) return;
    if (directOnly(this.authorization)) {
      this.fail('当前仅允许打洞直连，已拒绝中继线路');
      return;
    }
    if (this.state !== 'signaling') {
      this.fail('已建立的 WebRTC 通道中断，请重新连接并确认授权');
      return;
    }
    const { signal } = this._attempt;
    this._relaySwitching = true;
    clearTimeout(this._gatewayTimer);
    try {
      this.transport?.close?.();
      this.transport = null;
      await this._openRelay(ui, reason);
    } catch (error) {
      if (!signal.aborted) this.fail(`WSS 中继启动失败：${error?.message || error}`);
    }
  }

  async openTransport(_message, ui) {
    if (this._opening || this._relaySwitching || this._closed) return;
    this._opening = true;
    const { signal } = this._attempt;
    const active = () => !signal.aborted && !this._relaySwitching;
    const iceServers = Array.isArray(ui.iceServers) ? ui.iceServers : (this.ticket?.ice_servers || []);
    const onlyDirect = directOnly(this.authorization);
    let candidateCount = 0;
    clearTimeout(this._candidateWatch);
    this._waitForGateway('WebRTC 通道建立超时', timeoutReason => this._switchToRelay(ui, timeoutReason));
    await (this._mediaReady ??= this._ensureMedia(ui));
    if (!active()) return;
    try {
      const rtc = await this.rtcFactory({
        iceServers: onlyDirect ? iceServers.filter(server =>
          [server.urls].flat().every(url => /^stuns?:/i.test(url))) : iceServers,
        onCandidate: candidate => {
          candidateCount += 1;
          if (active()) this.sendSignal('ice_candidate', { candidate });
        },
        onFallback: reason => { if (active()) void this._switchToRelay(ui, reason); },
        onRoute: (route, details = {}) => {
          if (!active()) return;
          if (onlyDirect && route === 'relay') { this.fail('当前仅允许打洞直连，已拒绝中继线路'); return; }
          this.route = route;
          this.onStats({ route, ...details, relay: route === 'relay' ? this.ticket.relay || null : null, directory_revision: this.ticket.directory_revision ?? null });
        },
        onOpen: (details = {}) => {
          if (!active()) return;
          clearTimeout(this._gatewayTimer);
          clearTimeout(this._candidateWatch);
          this._openPeer('webrtc', details);
        },
        onFrame: bytes => { if (active()) this._message(bytes); },
      });
      if (!active()) { rtc.close(); return; }
      this.transport = rtc;
      this.sendSignal('offer', { sdp: rtc.offer, session_key: rtc.sessionKey });
      // Some Windows WebView/network stacks emit no ICE candidate at all. Do
      // not wait for the 30s gateway deadline in that case. A short grace
      // period preserves normal direct candidates while moving promptly to the
      // already-authorized WSS relay when gathering is impossible.
      if (!onlyDirect) {
        this._candidateWatch = setTimeout(() => {
          if (active() && candidateCount === 0) {
            this.onNotice('未收到 ICE 候选，自动切换 WSS 中继');
            void this._switchToRelay(ui, '未收到 ICE 候选');
          }
        }, 5000);
      }
    } catch (error) {
      if (active()) await this._switchToRelay(ui, error?.message || 'WebRTC 不可用');
    }
  }

  sendSignal(type, payload) {
    if (!this.ws || this.ws.readyState !== undefined && this.ws.readyState !== 1) return;
    this.ws.send(JSON.stringify({ type, seq: ++this._seq, payload }));
  }

  _message(bytes) {
    if (this._closed) return;
    const raw = asBytes(bytes);
    if (raw) this._rxBytes += raw.byteLength;
    let message;
    try { message = this.peerProtocol ? this.peerProtocol.receive(bytes) : this.decodeMessage(bytes); }
    catch (error) { this.fail(`协议消息解析失败：${error?.message || error}`); return; }
    if (this._closed || message == null) return;
    for (const listener of this._messageListeners) {
      try { listener(message); } catch (error) { this.onNotice(`协议消息处理失败：${error?.message || error}`); }
    }
    const frame = message?.video_frame || message?.videoFrame ||
      (message?.union?.$case === 'video_frame' ? message.union.video_frame : null);
    if (frame) {
      this.video?.push?.(frame);
      for (const listener of this._frameListeners) {
        try { listener(frame); } catch (error) { this.onNotice(`视频帧回调失败：${error?.message || error}`); }
      }
    }
    if (message?.union?.$case === 'misc' && message.union.misc?.union?.$case === 'video_received') {
      this.onStats({ videoReceived: true, route: this.route });
    }
  }

  sendMessage(message) {
    if (!this.transport || !['transport-open', 'connected'].includes(this.state)) throw new Error('远控尚未连接');
    if (this.peerProtocol) return this.peerProtocol.send(message);
    this._sendRaw(this.encodeMessage(message));
  }

  _sendRaw(data) {
    const raw = asBytes(data);
    if (!raw || !this.transport) throw new Error('远控通道无法发送二进制帧');
    this.transport.send(raw);
    this._txBytes += raw.byteLength;
  }

  async _reportUsage() {
    if (!this.ticket?.session_id || this.route !== 'relay' || typeof this.fetchImpl !== 'function') return;
    const path = `${this.usagePath.replace(/\/$/, '')}/${encodeURIComponent(this.ticket.session_id)}/usage`;
    const seq = ++this._usageSeq;
    try {
      const receipt = await jsonFetch(path, {
        role: this._usageRole || 'consumer',
        seq,
        tx_bytes: this._txBytes,
        rx_bytes: this._rxBytes,
        route: this._usageRoute || 'official',
        ...(this._usageNodeId ? { node_id: this._usageNodeId } : {}),
        observed_at: Math.floor(Date.now() / 1000),
      }, { fetchImpl: this.fetchImpl, token: this.token, requireSession: false, keepalive: true });
      const status = receipt.status || receipt.state;
      if (receipt.anomaly || ['abnormal', 'anomaly', 'mismatch', 'rejected'].includes(status)) {
        this.onNotice(`流量对账异常，未结算：${receipt.message || status || '请查看积分流水'}`);
      }
    } catch (error) {
      this.onNotice(`流量计量回执未确认：${error?.message || error}`);
    }
  }

  async _closeGatewaySession(sessionId) {
    if (!sessionId || typeof this.fetchImpl !== 'function') return;
    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), TICKET_TIMEOUT_MS);
    try {
      const headers = { Accept: 'application/json' };
      if (this.token) headers.Authorization = `Bearer ${this.token}`;
      const response = await this.fetchImpl(`/api/web/sessions/${encodeURIComponent(sessionId)}`, {
        method: 'DELETE', headers, signal: controller.signal, keepalive: true, mode: 'same-origin', redirect: 'error',
      });
      if (!response?.ok && response?.status !== 404 && response?.status !== 410) {
        this.onNotice(`网关会话关闭未确认（HTTP ${response?.status ?? '未知'}）`);
      }
    } catch (error) {
      this.onNotice(`网关会话关闭未确认：${error?.message || error}`);
    } finally { clearTimeout(timer); }
  }

  async _reportAccountUsage() {
    if (this._startedAt == null || !this.ticket?.session_id) return;
    const activeSeconds = Math.floor((performance.now() - this._startedAt) / 1000);
    if (activeSeconds < 1) return;
    try {
      await jsonFetch(this.accountUsagePath, {
        session_id: this.ticket.session_id, active_seconds: activeSeconds, observed_at: Math.floor(Date.now() / 1000),
      }, { fetchImpl: this.fetchImpl, token: this.token, requireSession: false, keepalive: true });
    } catch (error) { this.onNotice(`使用时长回执未确认：${error?.message || error}`); }
  }

  fail(reason) {
    if (this._closed) return;
    if (this._retryOrFail(reason)) return;
    this.setState('failed', reason);
    this.onNotice(reason);
    this.close();
  }

  close() {
    if (this._closed) return this._closing;
    this._closed = true;
    clearTimeout(this._gatewayTimer);
    clearTimeout(this._candidateWatch);
    try { this.input?.dispose?.(); } catch (error) { this.onNotice(`释放输入失败：${error.message}`); }
    this._attempt?.abort();
    for (const resource of [this.video, this.peerProtocol, this.transport, this.ws]) {
      try { resource?.close?.(); } catch (error) { this.onNotice(`关闭会话组件失败：${error.message}`); }
    }
    this._closing = Promise.all([
      this._reportUsage(), this._reportAccountUsage(), this._closeGatewaySession(this.ticket?.session_id),
    ]);
    this._mediaReady = this.input = this.video = this.transport = this.ws = null;
    this.ticket = this.authorization = null;
    this._usageRoute = null;
    this._usageNodeId = null;
    this.route = 'unknown';
    this._frameListeners.clear();
    this._messageListeners.clear();
    if (this.state !== 'failed') this.setState('closed');
    return this._closing;
  }
}

export { jsonFetch, wsUrl };




