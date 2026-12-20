import test from 'node:test';
import assert from 'node:assert/strict';
import { Reassembler, fragments, routeStats, fingerprint, RtcTransport, createRtc } from '../src/rtc.js';

test('fragments and reassembles ordered frames', () => {
  const source = new Uint8Array(60001);
  for (let i=0;i<source.length;i++) source[i]=i%251;
  const r = new Reassembler();
  assert.deepEqual(fragments(new Uint8Array()), [Uint8Array.of(0)]);
  assert.deepEqual(fragments(source).map(f => [f[0], f.length]), [[1, 60001], [0, 2]]);
  let out = null;
  for (const f of fragments(source)) out = r.push(f) || out;
  assert.deepEqual(out, source);
});
test('rejects malformed and oversize fragments', () => {
  const r = new Reassembler();
  assert.throws(() => r.push(Uint8Array.of(1)));
  assert.throws(() => r.push(Uint8Array.of(9, 1)));
  assert.throws(() => r.push(new Uint8Array(60002)));
});
test('route remains unknown without a selected pair', () => {
  assert.equal(routeStats(new Map()).route, 'unknown');
  const report = new Map([['p',{type:'candidate-pair',state:'succeeded',nominated:true,localCandidateId:'l',remoteCandidateId:'r',currentRoundTripTime:0.012}],['l',{candidateType:'host'}],['r',{candidateType:'host'}]]);
  assert.equal(routeStats(report).route, 'unknown');
  report.set('t', { type: 'transport', selectedCandidatePairId: 'p' });
  assert.equal(routeStats(report).route, 'direct');
  assert.equal(routeStats(report).latency_ms, 12);
  report.set('l',{candidateType:'relay'});
  assert.equal(routeStats(report).route, 'relay');
  report.set('l',{candidateType:'host'});
  report.delete('r');
  assert.equal(routeStats(report).route, 'unknown');
});
test('extracts the application DTLS fingerprint', () => {
  assert.equal(fingerprint('v=0\r\na=fingerprint:sha-256 AA\r\nm=application 9 DTLS/SCTP\r\na=mid:0\r\n'),'sha-256 AA');
});

test('serializes answer and ICE candidate updates and accepts JSON candidates', async () => {
  const calls = [];
  const pc = {
    localDescription: null,
    connectionState: 'new',
    setRemoteDescription: async value => { calls.push(['answer', value]); },
    addIceCandidate: async value => { calls.push(['candidate', value]); },
    close() {},
  };
  const dc = { readyState: 'connecting', bufferedAmount: 0, send() {}, close() {} };
  const transport = new RtcTransport({ pc, dc });
  const answer = 'v=0\r\na=fingerprint:sha-256 BB\r\nm=application 9 DTLS/SCTP\r\n';
  await transport.addCandidate({ candidate: 'candidate:early', sdpMLineIndex: 0 });
  assert.deepEqual(calls, []);
  const answerPromise = transport.setAnswer('webrtc://' + btoa(JSON.stringify({type: 'answer', sdp: answer, ice_policy: 'all'})));
  const candidatePromise = transport.addCandidate(JSON.stringify({ candidate: 'candidate:1', sdpMid: '0', sdpMLineIndex: 0 }));
  await Promise.all([answerPromise, candidatePromise]);
  assert.deepEqual(calls, [
    ['answer', { type: 'answer', sdp: answer }],
    ['candidate', { candidate: 'candidate:early', sdpMLineIndex: 0 }],
    ['candidate', { candidate: 'candidate:1', sdpMid: '0', sdpMLineIndex: 0 }],
  ]);
  transport.close();
});

test('send failure only tears down an incomplete message already on the wire', () => {
  const events = [];
  let remaining = 0;
  const transport = new RtcTransport({
    pc: { close: () => events.push('peer-closed') },
    dc: {
      readyState: 'open',
      send() { if (remaining-- === 0) throw Error('buffer full'); },
      close: () => events.push('channel-closed'),
    },
    onFallback: reason => events.push(reason),
  });
  try {
    const frame = new Uint8Array(60001);
    assert.throws(() => transport.send(frame), /buffer full/);
    assert.deepEqual(events, []);
    remaining = 1;
    assert.throws(() => transport.send(frame), /buffer full/);
    assert.deepEqual(events, ['channel-closed', 'peer-closed', 'buffer full']);
    assert.throws(() => transport.send(frame), /not open/);
  } finally { transport.close(); }
});

test('captures initial ICE during local SDP setup and tears down a timed out connection once', async () => {
  const events = [];
  const original = globalThis.RTCPeerConnection;
  globalThis.RTCPeerConnection = class {
    createDataChannel() { return { readyState:'connecting', close: () => events.push('channel-closed') }; }
    async createOffer() { return { type:'offer', sdp:'v=0\r\na=fingerprint:sha-256 AA\r\nm=application 9 DTLS/SCTP\r\n' }; }
    async setLocalDescription(value) {
      this.localDescription = value;
      this.onicecandidate?.({ candidate: { candidate: 'candidate:1', sdpMLineIndex: 0 } });
    }
    close() { events.push('pc-closed'); }
  };
  try {
    const failed = Promise.withResolvers();
    const rtc = await createRtc({
      iceServers: [], connectTimeoutMs: 20,
      onCandidate: data => events.push(JSON.parse(data).candidate),
      onFallback: reason => { events.push('fallback'); failed.resolve(reason); },
    });
    try {
      assert.deepEqual(events, ['candidate:1']);
      assert.match(await failed.promise, /timeout/);
    } finally { rtc.close(); }
    assert.deepEqual(events, ['candidate:1', 'channel-closed', 'pc-closed', 'fallback']);
  } finally {
    if (original) globalThis.RTCPeerConnection = original;
    else delete globalThis.RTCPeerConnection;
  }
});

