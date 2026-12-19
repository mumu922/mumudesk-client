/* Web remote session orchestration.
 * The gateway contract is deliberately narrow: the browser asks for a one-time
 * ticket, then uses WSS only for signaling. Device passwords never leave the
 * browser and are cleared by the caller after the ticket exchange.
 *
 * This module does not invent a protocol when the gateway is unavailable. The
 * message codec is injected by the deployment that owns the protobuf bundle.
 */
import { createRtc } from './rtc.js';
import { createVideo } from './video.js';
import { attachInput } from './input.js';

const DEFAULT_TICKET_PATH = '/api/web/sessions';
const TICKET_TIMEOUT_MS = 15000;

async function jsonFetch(path, body, { fetchImpl = globalThis.fetch, token = '', timeout = TICKET_TIMEOUT_MS } = {}) {
  if (typeof fetchImpl !== 'function') throw new Error('浏览器不支持 fetch');
  if (Object.prototype.hasOwnProperty.call(body || {}, 'password')) throw new Error('禁止向网关发送明文设备密码');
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
    const ticket = data.signal_ticket || data.ticket;
    const sessionId = data.session_id || data.id || '';
    const signalUrl = data.signal_url || data.ws_url || '';
    if (!ticket || (!signalUrl && !sessionId)) throw new Error('网关未返回一次性票据或会话 ID');
    // Keep aliases for the old isolated gateway while making the Lux contract
    // explicit to callers. The ticket is sent in the first WSS frame, never URL.
    return { ...data, signal_ticket: ticket, ticket, session_id: sessionId, signal_url: signalUrl };
  } catch (error) {
    if (error?.name === 'AbortError') throw new Error('票据请求超时');
    throw error;
  } finally { clearTimeout(timer); }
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
    this._closed = false;
    this._startedAt = 0;
    this._seq = 0;
  }

  setState(state, detail = '') { this.state = state; this.onState({ state, detail }); }

  async start({ canvas, video, surface, keyboard, iceServers, passwordProof } = {}) {
    if (this.state !== 'idle' && this.state !== 'closed') throw new Error('远控会话已启动');
    this._closed = false;
    this.setState('requesting-ticket');
    const ticketBody = {
      peer_id: this.deviceId,
      login_method: this.loginMethod,
      requested_caps: this.requestedCaps,
      client_codecs: this.clientCodecs,
    };
    // A proof may be supplied by the browser-side challenge flow. Never put a
    // plaintext device password in this object or in a URL.
    if (passwordProof) ticketBody.password_proof = passwordProof;
    this.ticket = await jsonFetch(this.ticketPath, ticketBody, { fetchImpl: this.fetchImpl, token: this.token });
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
      if (message.type === 'candidate') {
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
      }
    } catch (error) { this.fail(error?.message || String(error)); }
  }

  async openTransport(signal, { canvas, video, surface, keyboard, iceServers }) {
    if (this.transport) return;
    const sendSignal = (type, payload) => this.sendSignal(type, payload);
    const selectedIceServers = Array.isArray(iceServers) ? iceServers : (this.ticket?.ice_servers || []);
    const rtc = await this.rtcFactory({
      iceServers: selectedIceServers,
      onCandidate: (candidate) => sendSignal('ice_candidate', { candidate }),
      onFallback: (reason) => this.onNotice(`WebRTC 直连失败，等待 WSS 中转：${reason}`),
      onRoute: (route) => {
        this.route = route;
        this.onStats({ route, relay: this.ticket?.relay || null });
      },
      onOpen: () => {
        this.setState('connected');
        this._startedAt = performance.now?.() || Date.now();
      },
      onFrame: (bytes) => this._message(bytes),
    });
    this.transport = rtc;
    this.video = await this.videoFactory({
      canvas, video,
      send: (misc) => this.sendMessage(misc),
      paint: (stats) => this.onStats({ ...stats, route: this.route }),
      notice: this.onNotice,
      fail: (reason) => this.onNotice(`视频解码失败：${reason}`),
    });
    if (surface && keyboard) {
      this.input = this.inputFactory({
        surface, keyboard,
        send: (message) => this.sendMessage(message),
        enabled: () => this.state === 'connected',
        notice: this.onNotice,
      });
    }
    sendSignal('offer', { sdp: rtc.offer, session_key: rtc.sessionKey });
  }

  sendSignal(type, payload) {
    if (!this.ws || this.ws.readyState !== undefined && this.ws.readyState !== 1) return;
    this.ws.send(JSON.stringify({ type, seq: ++this._seq, payload }));
  }

  _message(bytes) {
    let message;
    try { message = this.decodeMessage(bytes); } catch (error) { this.fail(`协议消息解析失败：${error?.message || error}`); return; }
    const frame = message?.video_frame || message?.videoFrame ||
      (message?.union?.$case === 'video_frame' ? message.union.video_frame : null);
    if (frame) this.video?.push(frame);
    if (message?.route) this.onStats(message.route);
    if (message?.union?.$case === 'misc' && message.union.misc?.union?.$case === 'video_received') {
      this.onStats({ videoReceived: true, route: this.route });
    }
  }

  sendMessage(message) {
    if (!this.transport) throw new Error('远控尚未连接');
    const data = this.encodeMessage(message);
    this.transport.send(data);
  }

  fail(reason) { if (!this._closed) { this.setState('failed', reason); this.onNotice(reason); this.close(); } }

  close() {
    if (this._closed) return;
    this._closed = true;
    this.input?.dispose?.();
    this.video?.close?.();
    this.transport?.close?.();
    try { this.ws?.close?.(); } catch (_) {}
    this.input = this.video = this.transport = this.ws = null;
    if (this.state !== 'failed') this.setState('closed');
  }
}

export { jsonFetch, wsUrl };




