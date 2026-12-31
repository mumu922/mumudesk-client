import test from 'node:test';
import assert from 'node:assert/strict';
import { RtcTransport } from '../src/rtc.js';

function pair() {
  const a = { readyState: 'connecting', bufferedAmount: 0, close() {} };
  const b = { readyState: 'connecting', bufferedAmount: 0, close() {} };
  a.send = (value) => b.onmessage?.({ data: value });
  b.send = (value) => a.onmessage?.({ data: value });
  const pc = () => ({
    localDescription: {
      sdp: 'v=0\r\na=fingerprint:sha-256 AA\r\nm=application 9 DTLS/SCTP\r\n',
    },
    connectionState: 'connected',
    close() {},
  });
  return { a, b, pcA: pc(), pcB: pc() };
}

test('simulated DataChannel endpoints exchange a fragmented binary message', () => {
  const { a, b, pcA, pcB } = pair();
  let received = null;
  const left = new RtcTransport({
    pc: pcA, dc: a, onFrame: () => {}, onCandidate: () => {}, onOpen: () => {},
    onFallback: () => {}, onRoute: () => {},
  });
  const right = new RtcTransport({
    pc: pcB, dc: b, onFrame: (bytes) => { received = bytes; }, onCandidate: () => {},
    onOpen: () => {}, onFallback: () => {}, onRoute: () => {},
  });
  a.readyState = 'open';
  b.readyState = 'open';
  a.onopen();
  b.onopen();

  const payload = Uint8Array.from({ length: 180_001 }, (_, i) => i % 251);
  left.send(payload);
  assert.deepEqual(received, payload);
  left.close();
  right.close();
});
