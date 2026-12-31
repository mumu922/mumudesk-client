import test from 'node:test';
import assert from 'node:assert/strict';
import { createVideo } from '../src/video.js';

test('H.264 wire frames configure WebCodecs with a non-empty codec string', async () => {
  const previousDecoder = globalThis.VideoDecoder;
  const previousChunk = globalThis.EncodedVideoChunk;
  const configured = [];
  const paints = [];
  const sent = [];

  class FakeVideoDecoder {
    static async isConfigSupported({ codec }) {
      return { supported: codec === 'avc1.640033' || codec === 'vp8' || codec.startsWith('vp09') || codec.startsWith('av01') };
    }

    constructor({ output }) {
      this.output = output;
      this.state = 'configured';
      this.decodeQueueSize = 0;
    }

    configure(config) { configured.push(config); }

    decode(chunk) {
      this.output({
        displayWidth: 2,
        displayHeight: 1,
        timestamp: chunk.timestamp,
        close() {},
      });
    }

    close() { this.state = 'closed'; }
  }

  globalThis.VideoDecoder = FakeVideoDecoder;
  globalThis.EncodedVideoChunk = class EncodedVideoChunk {
    constructor(value) { Object.assign(this, value); }
  };

  try {
    const canvas = {
      width: 0,
      height: 0,
      getContext() { return { drawImage() {} }; },
    };
    const player = await createVideo({
      canvas,
      send: (message) => sent.push(message),
      paint: (stats) => paints.push(stats),
    });

    await player.push({
      union: {
        $case: 'h264s',
        h264s: { frames: [{ data: Uint8Array.from([1, 2, 3]), key: true, pts: 7 }] },
      },
    });

    assert.equal(configured.length, 1);
    assert.equal(configured[0].codec, 'avc1.640033');
    assert.equal(paints.length, 1);
    assert.equal(paints[0].codec, 'h264');
    assert.equal(sent.at(-1).misc.union.$case, 'video_received');
    player.close();
  } finally {
    if (previousDecoder === undefined) delete globalThis.VideoDecoder;
    else globalThis.VideoDecoder = previousDecoder;
    if (previousChunk === undefined) delete globalThis.EncodedVideoChunk;
    else globalThis.EncodedVideoChunk = previousChunk;
  }
});
