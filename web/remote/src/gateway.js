import { WebRemoteSession } from './session.js';
import { createPeerProtocol } from './peer.js';
import { supportedCodecs } from './video.js';

function requireCodec(codec) {
  if (!codec || typeof codec.encode !== 'function' || typeof codec.decode !== 'function') {
    throw new TypeError('网关未注入 protobuf 编解码器');
  }
  return codec;
}

export function createWebGatewayConnect({
  token = '',
  codec,
  fetchImpl,
  WebSocketImpl,
  rtcFactory,
  WebRemoteSessionImpl = WebRemoteSession,
} = {}) {
  const selectedCodec = codec && requireCodec(codec);
  return async function connect(deviceId, { password = '', decoding, fileTransfer = false, notice } = {}) {
    if (!deviceId) throw new TypeError('deviceId is required');
    if (password && selectedCodec && typeof selectedCodec.authenticate !== 'function') {
      throw new Error('当前网关编解码器未提供端到端设备认证');
    }

    let core;
    let authenticated = false;
    const stats = new Set();
    const state = new Set();
    const notifyStats = value => { for (const listener of stats) listener(value); };
    const notifyState = value => {
      for (const listener of state) listener(value);
      if (value?.state !== 'transport-open' || authenticated || !password) return;
      authenticated = true;
      const secret = password;
      password = '';
      Promise.resolve(selectedCodec.authenticate({
        deviceId: String(deviceId),
        password: secret,
        send: message => core.sendMessage(message),
      })).catch(error => core.fail(`设备端到端认证失败：${error?.message || error}`));
    };

    const loginMethod = password ? 'password' : 'request-approval';
    const peerProtocol = selectedCodec ? undefined : createPeerProtocol({
      deviceId: String(deviceId), password, decoding, fileTransfer, onState: notifyState, onStats: notifyStats,
    });
    if (peerProtocol) password = '';
    core = new WebRemoteSessionImpl({
      deviceId: String(deviceId),
      token,
      fetchImpl,
      WebSocketImpl,
      rtcFactory,
      encodeMessage: selectedCodec?.encode,
      decodeMessage: selectedCodec?.decode,
      peerProtocol,
      externalMedia: true,
      loginMethod,
      requestedCaps: fileTransfer ? ['file'] : ['keyboard', 'clipboard'],
      clientCodecs: fileTransfer ? [] : supportedCodecs(decoding),
      onNotice: notice,
      onStats: notifyStats,
      onState: notifyState,
    });

    return {
      deferredStart: true,
      get route() { return core.route; },
      get directory_revision() { return core.ticket?.directory_revision ?? null; },
      start: ui => core.start(ui),
      markPresented: () => core.markPresented(),
      send: message => core.sendMessage(message),
      onFrame: callback => core.onFrame(callback),
      addMessageListener: callback => core.addMessageListener(callback),
      onStats: callback => { if (typeof callback !== 'function') throw new TypeError('stats listener must be a function'); stats.add(callback); return () => stats.delete(callback); },
      onState: callback => { if (typeof callback !== 'function') throw new TypeError('state listener must be a function'); state.add(callback); return () => state.delete(callback); },
      buffered: () => core.transport?.buffered?.() || 0,
      close: () => { password = ''; return core.close(); },
    };
  };
}

