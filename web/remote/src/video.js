/*
 * Browser video path for MuMuDesk.
 *
 * The wire fields and PreferCodec numbers come from libs/base/protos/message.proto.
 * WebCodecs takes a codec string. The session and paint callbacks use short names.
 */

const CODECS = Object.freeze([
  { name: 'h264', codec: 'avc1.640033', prefer: 2 },
  { name: 'vp8', codec: 'vp8', prefer: 4 },
  { name: 'vp9', codec: 'vp09.00.10.08', prefer: 1 },
  { name: 'av1', codec: 'av01.0.08M.08', prefer: 5 },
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

export function supportedCodecs(decoding) {
  return CODECS.filter(({ name }) => decoding?.['ability_' + name] > 0).map(({ name }) => name);
}

function preference(decoding) {
  return CODECS.find(({ name }) => decoding['ability_' + name] > 0)?.prefer || 0;
}

async function probe(video) {
  const decoding = { ability_h264: 0, ability_vp9: 0, ability_vp8: 0, ability_av1: 0,
    ability_h265: 0, prefer: 0, prefer_chroma: 0 };
  if (typeof globalThis.VideoDecoder?.isConfigSupported === 'function' && globalThis.EncodedVideoChunk) {
    await Promise.all(CODECS.map(async ({ codec, name }) => {
      try {
        const config = await VideoDecoder.isConfigSupported({ codec, optimizeForLatency: true });
        if (config.supported) decoding['ability_' + name] = 1;
      } catch { /* A browser can reject one codec but support the others. */ }
    }));
  }
  let muxer;
  const ms = globalThis.MediaSource || globalThis.WebKitMediaSource || globalThis.ManagedMediaSource;
  if (!decoding.ability_h264 && video?.requestVideoFrameCallback &&
      ms?.isTypeSupported?.('video/mp4; codecs="avc1.640033"')) {
    try {
      await import('./vendor/jmuxer-2.1.4/jmuxer.min.js');
      if (typeof globalThis.JMuxer === 'function') {
        muxer = globalThis.JMuxer;
        decoding.ability_h264 = 1;
      }
    } catch { /* Never advertise MediaSource without a local Annex B muxer. */ }
  }
  decoding.prefer = preference(decoding);
  return { decoding, muxer };
}

export async function supportedDecoding() {
  return (await probe(globalThis.HTMLVideoElement?.prototype)).decoding;
}

function frameParts(frame) {
  for (const format of CODECS) {
    const group = unionOf(frame, format.name + 's');
    if (Array.isArray(group?.frames)) return { format, frames: group.frames };
  }
  return null;
}

function createMse(Muxer, video, render, onError) {
  let closed = false;
  let callback;
  let previousPts;
  const pending = [];
  const failed = () => {
    if (!closed) onError('H.264 媒体缓冲区不可用');
  };
  const present = (_now, frame) => {
    if (closed) return;
    render(frame.width, frame.height, frame.mediaTime * 1000);
    if (!closed) callback = video.requestVideoFrameCallback(present);
  };
  video.muted = true;
  video.playsInline = true;
  const muxer = new Muxer({
    node: video, mode: 'video', flushingTime: 20, clearBuffer: true, fps: 20,
    onReady() {
      if (closed) return;
      try {
        // Feeding before sourceopen discards the initialization segment.
        for (const packet of pending.splice(0)) muxer.feed(packet);
        callback = video.requestVideoFrameCallback(present);
        video.play().catch(failed);
      } catch { failed(); }
    },
    onError: () => queueMicrotask(failed),
    onUnsupportedCodec: () => queueMicrotask(failed),
  });
  video.addEventListener('error', failed);
  return {
    feed(data, pts) {
      const duration = pts > previousPts ? Math.min(pts - previousPts, 250) : 50;
      previousPts = pts;
      const packet = { video: data, duration, isLastVideoFrameComplete: true };
      if (muxer.mseReady) muxer.feed(packet);
      else if (pending.length < MAX_QUEUE) pending.push(packet);
      else failed();
    },
    close() {
      closed = true;
      pending.length = 0;
      video.removeEventListener('error', failed);
      if (callback != null) video.cancelVideoFrameCallback(callback);
      video.pause();
      muxer.destroy();
      URL.revokeObjectURL(muxer.url);
      video.removeAttribute('src');
      for (const source of video.querySelectorAll('source')) {
        if (source.src === muxer.url) source.remove();
      }
      video.load();
    },
  };
}

/** A paint notification and video_received require a canvas draw or an MSE presentation. */
export async function createVideo({ canvas, video, send, paint, notice, fail } = {}) {
  if (!canvas) throw new TypeError('canvas is required');
  const { decoding, muxer } = await probe(video);
  if (!decoding.prefer) throw new Error('浏览器没有可用的视频解码器');
  let closed = false;
  let decoder = null;
  let mse = null;
  let current = null;
  let presented = 0;
  let waitingKey = true;
  let waitingSince = 0;
  let stallCount = 0;
  let lastRefresh = -Infinity;
  const software = new Set();

  const refresh = () => {
    const now = Date.now();
    if (closed || now - lastRefresh < REFRESH_MS) return;
    lastRefresh = now;
    sendMisc(send, 'refresh_video');
  };
  const timer = setInterval(() => {
    if (waitingSince && Date.now() - waitingSince > STALL_MS) {
      waitingSince = Date.now();
      waitingKey = true;
      stallCount += 1;
      // Some decoders accept an access unit but never call output or error.
      // With ACKs enabled the host then waits forever for video_received.
      if (current && stallCount >= 2) recover(current, Error('解码器未产生画面'));
      else refresh();
    }
  }, 500);
  const release = () => {
    if (decoder && decoder.state !== 'closed') decoder.close();
    decoder = null;
    mse?.close();
    mse = null;
    current = null;
    waitingKey = true;
    waitingSince = 0;
    stallCount = 0;
  };
  const render = (width, height, pts) => {
    if (closed || !width || !height) return;
    waitingSince = 0;
    stallCount = 0;
    paint?.({ width, height, pts, codec: current, presented: ++presented, renderer: mse ? 'video' : 'canvas' });
    if (!closed) sendMisc(send, 'video_received');
  };
  const recover = (name, error) => {
    if (closed) return;
    release();
    if (decoding['ability_' + name] && !software.has(name) && !(name === 'h264' && muxer)) {
      software.add(name);
      notice?.('正在切换软件解码并请求关键帧');
    } else {
      decoding['ability_' + name] = 0;
      decoding.prefer = preference(decoding);
      if (!decoding.prefer) {
        fail?.('没有其他可用解码器，' + String(error));
        return;
      }
      notice?.('已请求切换到 ' + supportedCodecs(decoding)[0].toUpperCase());
      sendMisc(send, 'option', { supported_decoding: { ...decoding } });
    }
    refresh();
  };
  const configure = ({ name, codec }) => {
    release();
    current = name;
    if (name === 'h264' && muxer) {
      mse = createMse(muxer, video, render, error => recover(name, error));
      return;
    }
    const instance = new VideoDecoder({
      output(frame) {
        try {
          if (closed || decoder !== instance) return;
          const width = frame.displayWidth, height = frame.displayHeight;
          if (canvas.width !== width) canvas.width = width;
          if (canvas.height !== height) canvas.height = height;
          const context = canvas.getContext('2d');
          if (!context) throw new Error('画布不可用');
          context.drawImage(frame, 0, 0);
          render(width, height, frame.timestamp / 1000);
        } catch (e) {
          fail?.(String(e));
        } finally { frame.close(); }
      },
      error(error) {
        if (decoder === instance) recover(name, error);
      },
    });
    decoder = instance;
    decoder.configure({ codec, optimizeForLatency: true,
      ...(software.has(name) ? { hardwareAcceleration: 'prefer-software' } : {}) });
  };
  const push = (videoFrame) => {
    if (closed) return;
    const parts = frameParts(videoFrame);
    if (!parts || !parts.frames.length) return;
    const { format, frames } = parts;
    if (!decoding['ability_' + format.name]) {
      if (Date.now() - lastRefresh >= REFRESH_MS && decoding.prefer) {
        sendMisc(send, 'option', { supported_decoding: { ...decoding } });
        refresh();
      }
      return;
    }
    for (const frame of frames) {
      if (closed) return;
      const data = bytes(frame.data);
      if (!data?.length) continue;
      const key = !!frame.key;
      const pts = Number(frame.pts || 0);
      if (decoder?.decodeQueueSize >= MAX_QUEUE) release();
      if ((waitingKey || current !== format.name) && !key) {
        refresh();
        continue;
      }
      try {
        if (current !== format.name) configure(format);
        waitingSince ||= Date.now();
        waitingKey = false;
        if (mse) mse.feed(data, pts);
        else decoder.decode(new EncodedVideoChunk({ type: key ? 'key' : 'delta', timestamp: pts * 1000, data }));
      } catch (e) {
        recover(format.name, e);
        return;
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
      release();
    },
  };
}
