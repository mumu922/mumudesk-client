/*
 * Browser video path for MuMuDesk.
 *
 * The wire fields intentionally keep the names used by libs/base/protos/
 * message.proto. The WebCodecs and jMuxer APIs are browser APIs, so this file
 * has no dependency on the desktop bridge and cannot open a camera or record.
 */

const CODECS = Object.freeze([
  ['h264s', 'avc1.640033', 'h264'],
  ['vp9s', 'vp09.00.10.08', 'vp9'],
  ['vp8s', 'vp8', 'vp8'],
  ['av1s', 'av01.0.08M.08', 'av1'],
]);
const MAX_QUEUE = 30;
const STALL_MS = 2500;
const REFRESH_MS = 1000;

function bytes(value) {
  if (value instanceof Uint8Array) return value;
  if (value instanceof ArrayBuffer) return new Uint8Array(value);
  if (ArrayBuffer.isView(value)) return new Uint8Array(value.buffer, value.byteOffset, value.byteLength);
  if (typeof value === 'string') {
    try {
      const raw = atob(value);
      const out = new Uint8Array(raw.length);
      for (let i = 0; i < raw.length; i++) out[i] = raw.charCodeAt(i);
      return out;
    } catch (_) { return null; }
  }
  return null;
}

function unionOf(frame, name) {
  const u = frame?.union;
  if (u?.$case === name) return u[name];
  if (frame?.[name] != null) return frame[name];
  if (u?.[name] != null) return u[name];
  return null;
}

function sendMisc(send, name, value = true) {
  send?.({ misc: { union: { $case: name, [name]: value } } });
}

async function supported() {
  const result = { ability_h264: 0, ability_vp9: 0, ability_vp8: 0, ability_av1: 0,
    ability_h265: 0, prefer: 0, prefer_chroma: 0 };
  if (typeof VideoDecoder === 'undefined' || typeof VideoDecoder.isConfigSupported !== 'function') {
    const ms = globalThis.MediaSource;
    if (ms?.isTypeSupported?.('video/mp4; codecs="avc1.640033"')) result.ability_h264 = 1;
    return result;
  }
  await Promise.all(CODECS.map(async ([, codec, key]) => {
    try {
      const r = await VideoDecoder.isConfigSupported({ codec, optimizeForLatency: true });
      if (r?.supported) result['ability_' + key] = 1;
    } catch (_) {}
  }));
  return result;
}

function frameParts(frame) {
  for (const [name, codec] of CODECS) {
    const group = unionOf(frame, name);
    if (group) return { codec, frames: Array.isArray(group.frames) ? group.frames : [] };
  }
  return null;
}

function codecString(codec) {
  return CODECS.find(([, , name]) => name === codec)?.[1] || '';
}

async function msePlayer(video, notice) {
  try {
    const mod = await import('jmuxer');
    const g = globalThis;
    const JMuxer = mod.default || mod.JMuxer || g.JMuxer;
    if (typeof JMuxer !== 'function') throw new Error('jmuxer constructor unavailable');
    return new JMuxer({ node: video, mode: 'video', flushingTime: 0, clearBuffer: true, fps: 30,
      debug: false, onError: () => notice?.('H.264 播放失败，正在请求关键帧') });
  } catch (e) {
    notice?.('当前浏览器没有可用的 H.264 降级解码器');
    throw e;
  }
}

/**
 * Creates a bounded live decoder. send receives native message.proto-shaped
 * objects. paint is called only after a VideoFrame is actually drawn, or
 * after the MSE video compositor presents a frame.
 */
export async function createVideo({ canvas, video, send, paint, notice, fail } = {}) {
  if (!canvas) throw new TypeError('canvas is required');
  const decoding = await supported();
  let closed = false;
  let decoder = null;
  let current = null;
  let waitingKey = true;
  let waitingSince = 0;
  let lastRefresh = 0;
  let software = false;
  let mse = null;
  let mseCodec = false;
  let mseFrameSeen = 0;
  const timer = setInterval(() => {
    if (!closed && waitingSince && Date.now() - waitingSince > STALL_MS) {
      waitingSince = Date.now();
      sendMisc(send, 'refresh_video');
    }
  }, 500);
  if (video && typeof video.requestVideoFrameCallback === 'function') {
    const present = (_now, meta) => {
      if (closed || !mseCodec) return;
      mseFrameSeen++;
      paint?.({ width: meta?.width || video.videoWidth, height: meta?.height || video.videoHeight,
        codec: 'h264', presented: mseFrameSeen });
      video.requestVideoFrameCallback(present);
    };
    video.addEventListener?.('loadeddata', () => video.requestVideoFrameCallback(present), { once: true });
  }

  const closeDecoder = () => {
    if (!decoder) return;
    try { if (decoder.state !== 'closed') decoder.close(); } catch (_) {}
    decoder = null;
  };
  const configure = (codec) => {
    closeDecoder();
    if (typeof VideoDecoder === 'undefined') return false;
    try {
      decoder = new VideoDecoder({
        output(frame) {
          try {
            const w = frame.displayWidth, h = frame.displayHeight;
            if (canvas.width !== w) canvas.width = w;
            if (canvas.height !== h) canvas.height = h;
            canvas.getContext('2d')?.drawImage(frame, 0, 0);
            paint?.({ width: w, height: h, codec });
            sendMisc(send, 'video_received');
            waitingSince = 0;
          } finally { frame.close(); }
        },
        error(err) {
          closeDecoder();
          if (!software) {
            software = true;
            sendMisc(send, 'refresh_video');
          } else {
            notice?.('浏览器解码器无法播放该编码');
            fail?.(String(err));
          }
        },
      });
      decoder.configure({ codec: codecString(codec), optimizeForLatency: true,
        ...(software ? { hardwareAcceleration: 'prefer-software' } : {}) });
      current = codec;
      waitingKey = true;
      waitingSince = 0;
      return true;
    } catch (e) {
      closeDecoder();
      fail?.(String(e));
      return false;
    }
  };
  const push = async (videoFrame) => {
    if (closed) return;
    const parts = frameParts(videoFrame);
    if (!parts || !parts.frames.length) return;
    if (parts.codec === 'h264' && typeof VideoDecoder === 'undefined') {
      if (!mse) mse = await msePlayer(video, notice);
      mseCodec = true;
      for (const f of parts.frames) {
        const data = bytes(f.data);
        if (data) mse.feed({ video: data });
      }
      return;
    }
    if (typeof VideoDecoder === 'undefined') return;
    if (!decoder || current !== parts.codec || decoder.state === 'closed') {
      if (!configure(parts.codec)) return;
    }
    for (const f of parts.frames) {
      const data = bytes(f.data);
      if (!data) continue;
      const key = !!f.key;
      if (waitingKey && !key) { sendMisc(send, 'refresh_video'); continue; }
      if (!key && decoder.decodeQueueSize > MAX_QUEUE) {
        waitingKey = true;
        sendMisc(send, 'refresh_video');
        continue;
      }
      try {
        waitingSince ||= Date.now();
        decoder.decode(new EncodedVideoChunk({ type: key ? 'key' : 'delta',
          timestamp: Number(f.pts || 0) * 1000, data }));
        waitingKey = false;
      } catch (e) {
        waitingKey = true;
        if (Date.now() - lastRefresh > REFRESH_MS) {
          lastRefresh = Date.now();
          sendMisc(send, 'refresh_video');
        }
        fail?.(String(e));
      }
    }
  };
  return {
    decoding,
    push,
    close() {
      if (closed) return;
      closed = true;
      clearInterval(timer);
      closeDecoder();
      try { mse?.destroy?.(); } catch (_) {}
      mse = null;
      if (video) video.pause?.();
    },
  };
}
