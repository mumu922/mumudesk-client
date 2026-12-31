// Browser implementation of the native identity_handshake and LoginRequest.
// Only the hbbs Ed25519 key authenticates a device, never a key supplied by a relay.
import { nacl, blake2b, sha256 } from './vendor/peer-crypto/index.js';
import { protobuf, decodeIdPk } from './protobuf.js';

const text = new TextEncoder();
const root = 'EmriYtsTPIL2TTKHtjG+AuClg+U9QaNZ2+whDezyfFA=';
function base64(data) {
  if (typeof data !== 'string' || data.length > 4096) throw Error('设备签名无效');
  return Uint8Array.from(atob(data), c => c.charCodeAt(0));
}

function verifyIdentity(envelope, key, deviceId) {
  if (!(envelope instanceof Uint8Array) || envelope.length <= 64 || envelope.length > 3072) {
    throw Error('设备未返回有效签名');
  }
  const payload = nacl.sign.open(envelope, key);
  if (!payload) throw Error('设备签名校验失败，已断开');
  const identity = decodeIdPk(payload);
  if (identity.id !== deviceId || identity.pk.length !== 32) throw Error('设备身份与目标 ID 不匹配');
  return identity;
}

// Match hbb_common::tcp::Encrypt::new_split. Relay directions use separate
// transcript-bound keys. WebRTC already protects records with bound DTLS.
function relayCipher(master, clientPk, peer) {
  const fields = new Uint8Array(9);
  const view = new DataView(fields.buffer);
  view.setUint32(1, peer.kx_version, true);
  view.setUint32(5, 1, true);
  function derive(direction) {
    fields[0] = direction;
    return blake2b.create({ key: master, dkLen: 32 }).update(text.encode('rdkx-spl'))
      .update(fields).update(clientPk).update(peer.pk).digest();
  }
  const outgoing = derive(1), incoming = derive(2);
  let tx = 0n, rx = 0n;
  function nonce(counter) {
    const bytes = new Uint8Array(24);
    new DataView(bytes.buffer).setBigUint64(0, counter, true);
    return bytes;
  }
  return {
    encrypt(data) { return nacl.secretbox(data, nonce(++tx), outgoing); },
    decrypt(bytes) {
      const data = nacl.secretbox.open(bytes, nonce(++rx), incoming);
      if (!data) throw Error('中转数据未通过端到端认证');
      return data;
    },
    destroy() { outgoing.fill(0); incoming.fill(0); },
  };
}

function challengeReply(password, hash) {
  if (!password.length) return new Uint8Array();
  if (!hash?.challenge || !hash?.salt) throw Error('缺少设备认证挑战');
  const salted = sha256.create().update(password).update(text.encode(hash.salt)).digest();
  try {
    return sha256.create().update(salted).update(text.encode(hash.challenge)).digest();
  } finally { salted.fill(0); }
}

export function createPeerProtocol({
  deviceId, password = '', decoding, fileTransfer = false, onState, onStats,
}, trustedRoot = root) {
  const secret = text.encode(password);
  password = '';
  let stage = 'new', channel, identity, cipher, timer;
  const setDeadline = (ms, error) => {
    clearTimeout(timer);
    timer = setTimeout(() => channel?.fail(error), ms);
  };
  function open(context) {
    if (stage !== 'new' || !['webrtc', 'relay'].includes(context.transport)) throw Error('无效的设备通道');
    channel = context;
    const envelope = context.ticket?.signed_id_pk;
    if (!envelope) throw Error('缺少 ID 服务器签发的设备身份证明，未发送登录请求');
    identity = verifyIdentity(base64(envelope), base64(trustedRoot), deviceId);
    stage = 'identity';
    setDeadline(15000, '等待被控端身份握手超时');
  }
  function handshake(bytes) {
    const signed = protobuf.decode(bytes).union?.signed_id;
    const peer = verifyIdentity(signed?.id, identity.pk, deviceId);
    const direct = channel.transport === 'webrtc';
    if (direct && (!peer.dtls_fingerprint || peer.dtls_fingerprint !== channel.remoteFingerprint || peer.kx_version !== 0)) {
      throw Error('WebRTC 证书与签名设备不匹配');
    }
    if (!direct && (peer.kx_version < 1 || peer.dtls_fingerprint)) throw Error('需要支持双向独立密钥的中转协议');
    const ephemeral = nacl.box.keyPair();
    const key = nacl.randomBytes(32);
    try {
      const shared = nacl.scalarMult(ephemeral.secretKey, peer.pk);
      if (!shared.some(Boolean)) throw Error('设备握手公钥无效');
      shared.fill(0);
      const wrapped = nacl.box(key, new Uint8Array(24), peer.pk, ephemeral.secretKey);
      if (!direct) cipher = relayCipher(key, ephemeral.publicKey, peer);
      channel.sendRaw(protobuf.encode({ public_key: {
        asymmetric_value: ephemeral.publicKey, symmetric_value: wrapped, kx_version: direct ? 0 : 1,
      } }));
      stage = 'challenge';
    } finally { key.fill(0); ephemeral.secretKey.fill(0); }
  }

  function write(message) {
    const data = protobuf.encode(message);
    try { channel.sendRaw(cipher ? cipher.encrypt(data) : data); }
    catch (e) { channel?.fail('远控通道发送失败'); throw e; }
  }
  function login(hash) {
    let proof;
    try {
      proof = challengeReply(secret, hash);
      const sessionId = new DataView(nacl.randomBytes(8).buffer).getBigUint64(0, true);
      const request = {
        username: deviceId, password: proof, my_id: 'Web' + sessionId.toString(16),
        my_platform: 'Web', my_name: 'MuMuDesk · 浏览器', session_id: sessionId, version: '1.5.1',
      };
      if (fileTransfer) request.file_transfer = { dir: '', show_hidden: false };
      else {
        request.video_ack_required = true;
        request.option = {
          image_quality: 3, custom_fps: 20, disable_audio: 2, show_remote_cursor: 2,
          supported_decoding: decoding,
        };
      }
      write({ login_request: request });
      stage = 'approval';
      setDeadline(120000, '等待被控端授权超时');
      onState?.({ state: 'approval', detail: proof.length ? '正在验证设备密码' : '请在被控端点普通“接受”' });
    } finally { secret.fill(0); proof?.fill(0); }
  }
  function receive(bytes) {
    if (!channel || stage === 'closed') throw Error('未建立受信通道');
    if (stage === 'identity') { handshake(bytes); return null; }
    const message = protobuf.decode(cipher ? cipher.decrypt(bytes) : bytes);
    const u = message.union;
    if (u?.test_delay) {
      if (!u.test_delay.from_client) {
        write(message);
        if (u.test_delay.last_delay > 0) onStats?.({ latency_ms: u.test_delay.last_delay });
      }
      return null;
    }
    if (u?.misc?.union?.$case === 'close_reason') throw Error(u.misc.union.close_reason || '被控端已断开');
    if (u?.misc?.union?.$case === 'permission_info') return message;
    if (stage === 'challenge' && u?.hash) { login(u.hash); return null; }
    if (u?.login_response) {
      const result = u.login_response.union;
      if (stage === 'approval' && result?.error === 'No Password Access') {
        onState?.({ state: 'approval', detail: '当前设备要求手动接受，正在等待对方确认' });
        return null;
      }
      if (!result?.peer_info) throw Error(result?.error || '被控端未授权');
      if (stage !== 'approval') throw Error('收到意外的登录回执');
      const windows = result.peer_info.windows_sessions;
      if (windows) {
        if (!windows.sessions.some(s => s.sid === windows.current_sid)) throw Error('当前 Windows 桌面不可用');
        // A shared RDP host waits for this before subscribing to the desktop or opening a folder.
        write({ misc: { selected_sid: windows.current_sid } });
      }
      stage = 'authorized';
      clearTimeout(timer);
      onState?.({ state: 'authorized', detail: fileTransfer ? '文件会话已授权' : '对方已接受，等待首帧' });
      return message;
    }
    if (stage !== 'authorized') {
      if (u?.video_frame || u?.clipboard || u?.multi_clipboards || u?.file_response) throw Error('授权前收到业务数据');
      return null;
    }
    if (u?.hash || u?.signed_id || u?.public_key) throw Error('设备要求重新认证，请重新连接');
    return message;
  }
  return {
    open, receive,
    send(message) {
      if (stage !== 'authorized') throw Error('等待被控端授权');
      write(message);
    },
    close() {
      clearTimeout(timer);
      stage = 'closed';
      secret.fill(0);
      cipher?.destroy();
      cipher = identity = channel = null;
    },
  };
}
