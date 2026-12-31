/* WSS owns tickets and signaling. ICE servers come only from the current session. */
const LABEL = 'bootstrap', MAX_PACKET = 60000, MAX_MESSAGE = 0x3fffffff, MORE = 1, END = 0;
const PREFIX = 'webrtc://';
const noop = () => {};

// Match hbb_common's trickle_endpoint. Candidates travel in individual signaling frames.
function endpoint(type, sdp) {
  const lines = sdp.split(/\r?\n/).filter(line =>
    line && !line.startsWith('a=candidate:') && !line.startsWith('a=end-of-candidates'));
  const json = JSON.stringify({ type, sdp: lines.join('\r\n') + '\r\n', ice_policy: 'all' });
  const data = new TextEncoder().encode(json);
  let raw = '';
  for (let i = 0; i < data.length; i += 0x8000) raw += String.fromCharCode(...data.subarray(i, i + 0x8000));
  return PREFIX + btoa(raw);
}

function answerDescription(answer) {
  if (typeof answer === 'string' && answer.startsWith(PREFIX)) {
    const raw = Uint8Array.from(atob(answer.slice(PREFIX.length)), c => c.charCodeAt(0));
    answer = JSON.parse(new TextDecoder('utf-8', { fatal: true }).decode(raw));
  } else if (typeof answer === 'string') {
    answer = { type: 'answer', sdp: answer };
  }
  if (answer?.type !== 'answer' || typeof answer.sdp !== 'string' || !fingerprint(answer.sdp)) {
    throw new TypeError('Invalid WebRTC answer or missing DTLS fingerprint');
  }
  return { type: 'answer', sdp: answer.sdp };
}

function fingerprint(sdp) {
  let application = true;
  for (const line of (sdp || '').split(/\r?\n/)) {
    if (line.startsWith('m=')) application = line.startsWith('m=application ');
    if (application && line.startsWith('a=fingerprint:')) return line.slice(14).trim();
  }
  return '';
}

function candidateJson(c) {
  const item = c.toJSON?.() ?? c;
  return JSON.stringify({
    candidate: item.candidate,
    sdpMid: item.sdpMid ?? undefined,
    sdpMLineIndex: item.sdpMLineIndex ?? 0,
    usernameFragment: item.usernameFragment ?? undefined,
  });
}

function bytes(value) {
  if (value instanceof Uint8Array) return value;
  if (value instanceof ArrayBuffer) return new Uint8Array(value);
  if (ArrayBuffer.isView(value)) return new Uint8Array(value.buffer, value.byteOffset, value.byteLength);
  throw new TypeError('expected binary frame');
}

function fragments(data) {
  if (!data.length) return [Uint8Array.of(END)];
  const out = [];
  for (let off = 0; off < data.length; off += MAX_PACKET) {
    const end = Math.min(off + MAX_PACKET, data.length);
    const packet = new Uint8Array(end - off + 1);
    packet[0] = end < data.length ? MORE : END;
    packet.set(data.subarray(off, end), 1);
    out.push(packet);
  }
  return out;
}

class Reassembler {
  #parts = [];
  #size = 0;

  push(frame) {
    const f = bytes(frame);
    if (!f.length) throw Error('WebRTC data channel ended');
    const payload = f.subarray(1);
    if (f[0] !== MORE && f[0] !== END) throw Error('invalid WebRTC frame header');
    if (f[0] === MORE && !payload.length) throw Error('empty WebRTC fragment');
    if (payload.length > MAX_PACKET || this.#size + payload.length > MAX_MESSAGE) {
      throw Error('WebRTC frame too large');
    }
    if (f[0] === END && !this.#parts.length) return payload.slice();
    this.#parts.push(payload);
    this.#size += payload.length;
    if (f[0] === MORE) return null;
    const result = new Uint8Array(this.#size);
    let at = 0;
    for (const part of this.#parts) {
      result.set(part, at);
      at += part.length;
    }
    this.#parts = [];
    this.#size = 0;
    return result;
  }
}

function routeStats(report) {
  let pair;
  for (const item of report.values()) {
    if (item.type === 'transport' && item.selectedCandidatePairId) {
      pair = report.get(item.selectedCandidatePairId);
      break;
    }
    // Older browsers expose selected on the pair. Nomination alone is insufficient.
    if (item.type === 'candidate-pair' && item.selected) pair = item;
  }
  if (pair?.type !== 'candidate-pair' || pair.state !== 'succeeded') {
    return { route: 'unknown', pair: null, latency_ms: null };
  }
  const local = report.get(pair.localCandidateId)?.candidateType;
  const remote = report.get(pair.remoteCandidateId)?.candidateType;
  const route = local === 'relay' || remote === 'relay' ? 'relay'
    : local && remote ? 'direct' : 'unknown';
  const rtt = pair.currentRoundTripTime;
  return { route, pair, latency_ms: Number.isFinite(rtt) && rtt >= 0 ? rtt * 1000 : null };
}

export class RtcTransport {
  constructor({ pc, dc, onCandidate = noop, onOpen = noop, onFrame = noop,
    onFallback = noop, onRoute = noop, connectTimeoutMs = 10000 }) {
    this.pc = pc;
    this.dc = dc;
    this.cb = { onFallback, onRoute };
    this.closed = false;
    this.reasm = new Reassembler();
    this.remote = Promise.resolve();
    this.pending = [];
    this.remoteFingerprint = '';
    this.timer = setTimeout(() => this.fail(Error('WebRTC connection timeout')), connectTimeoutMs);
    dc.binaryType = 'arraybuffer';
    dc.bufferedAmountLowThreshold = 262144;
    dc.onmessage = event => {
      if (this.closed) return;
      try {
        const message = this.reasm.push(event.data);
        if (message) onFrame(message);
      } catch (e) { this.fail(e); }
    };
    dc.onopen = () => {
      if (this.closed) return;
      clearTimeout(this.timer);
      onOpen({ localFingerprint: fingerprint(pc.localDescription?.sdp), remoteFingerprint: this.remoteFingerprint });
      this.sample();
    };
    dc.onclose = () => this.fail(Error('WebRTC data channel closed'));
    dc.onerror = event => this.fail(event.error || Error('WebRTC data channel error'));
    pc.onicecandidate = ({ candidate }) => {
      if (!this.closed && candidate?.candidate) onCandidate(candidateJson(candidate));
    };
    pc.onconnectionstatechange = () => {
      if (pc.connectionState === 'failed' || pc.connectionState === 'closed') {
        this.fail(Error('WebRTC ' + pc.connectionState));
      }
    };
  }

  setAnswer(answer) {
    this.remote = this.remote.then(async () => {
      if (this.closed) return;
      const description = answerDescription(answer);
      await this.pc.setRemoteDescription(description);
      if (this.closed) return;
      this.remoteFingerprint = fingerprint(description.sdp);
      for (const candidate of this.pending) {
        if (this.closed) return;
        await this.pc.addIceCandidate(candidate);
      }
      this.pending = [];
    });
    return this.remote;
  }

  addCandidate(value) {
    this.remote = this.remote.then(() => {
      if (this.closed || !value) return;
      const candidate = typeof value === 'string' ? JSON.parse(value) : value;
      if (!candidate?.candidate) throw new TypeError('Invalid ICE candidate');
      if (this.remoteFingerprint) return this.pc.addIceCandidate(candidate);
      if (this.pending.length >= 256) throw Error('Too many pending ICE candidates');
      this.pending.push(candidate);
    });
    return this.remote;
  }

  send(data) {
    if (this.closed || this.dc.readyState !== 'open') throw Error('WebRTC channel is not open');
    const payload = bytes(data);
    if (payload.length > MAX_MESSAGE) throw Error('message too large');
    let sent = false;
    try {
      for (const packet of fragments(payload)) {
        this.dc.send(packet);
        sent = true;
      }
    } catch (error) {
      // A partial message cannot be resumed: the wire format has no sequence number.
      if (sent) this.fail(error);
      throw error;
    }
  }

  buffered() { return this.dc.bufferedAmount; }

  async sample() {
    if (this.closed || !this.pc.getStats) return;
    let stats;
    try { stats = routeStats(await this.pc.getStats()); }
    catch { stats = null; }
    if (this.closed) return;
    const { route, latency_ms } = stats || { route: 'unknown', latency_ms: null };
    const transport = route === 'relay' ? 'webrtc-turn' : route === 'direct' ? 'webrtc-direct' : 'unknown';
    this.cb.onRoute(route, { latency_ms, transport });
    if (!this.closed) this.timer = setTimeout(() => this.sample(), 1000);
  }

  fail(error) {
    if (this.closed) return;
    this.close();
    this.cb.onRoute('unknown', { latency_ms: null, transport: 'unknown' });
    this.cb.onFallback(String(error?.message || error || 'WebRTC unavailable'));
  }

  close() {
    if (this.closed) return;
    this.closed = true;
    clearTimeout(this.timer);
    this.pending = [];
    this.reasm = null;
    this.dc.onopen = this.dc.onmessage = this.dc.onclose = this.dc.onerror = null;
    this.pc.onicecandidate = this.pc.onconnectionstatechange = null;
    try { this.dc.close(); } finally { this.pc.close(); }
  }
}

export async function createRtc({ iceServers, ...options }) {
  if (typeof RTCPeerConnection !== 'function') throw Error('WebRTC unavailable');
  if (!Array.isArray(iceServers)) throw TypeError('iceServers must be an array');
  const pc = new RTCPeerConnection({ iceServers });
  let transport;
  try {
    const dc = pc.createDataChannel(LABEL, { ordered: true });
    // Install ICE listeners before setLocalDescription starts gathering candidates.
    transport = new RtcTransport({ ...options, pc, dc });
    const offer = await pc.createOffer();
    const sessionKey = fingerprint(offer.sdp);
    if (!sessionKey) throw Error('missing DTLS fingerprint');
    await pc.setLocalDescription(offer);
    if (transport.closed) throw Error('WebRTC closed during setup');
    const api = {
      offer: endpoint('offer', offer.sdp), sessionKey, answer: '', candidate: '',
      send: data => transport.send(data),
      close: () => transport.close(),
      buffered: () => transport.buffered(),
      setAnswer: value => {
        api.answer = typeof value === 'string' ? value : value?.sdp || '';
        return transport.setAnswer(value);
      },
      addCandidate: value => transport.addCandidate(value),
    };
    return api;
  } catch (error) {
    if (transport) transport.close();
    else pc.close();
    throw error;
  }
}

export { Reassembler, fragments, fingerprint, routeStats };
