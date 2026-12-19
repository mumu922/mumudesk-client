import test from 'node:test';
import assert from 'node:assert/strict';
import { Reassembler, fragments, routeStats, fingerprint, RtcTransport } from '../src/rtc.js';

test('fragments and reassembles ordered frames', () => {
  const source = new Uint8Array(60001);
  for (let i=0;i<source.length;i++) source[i]=i%251;
  const r = new Reassembler();
  let out = null;
  for (const f of fragments(source)) out = r.push(f) || out;
  assert.deepEqual(out, source);
});
test('rejects malformed and oversize fragments', () => {
  const r = new Reassembler();
  assert.throws(() => r.push(Uint8Array.of(1)));
  assert.throws(() => r.push(Uint8Array.of(9, 1)));
});
test('route remains unknown without a selected pair', () => {
  assert.equal(routeStats(new Map()).route, 'unknown');
  const report = new Map([['t',{type:'transport',selectedCandidatePairId:'p'}],['p',{type:'candidate-pair',state:'succeeded',nominated:true,localCandidateId:'l',remoteCandidateId:'r'}],['l',{candidateType:'host'}],['r',{candidateType:'host'}]]);
  assert.equal(routeStats(report).route, 'direct');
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
  const answerPromise = transport.setAnswer(answer);
  const candidatePromise = transport.addCandidate(JSON.stringify({ candidate: 'candidate:1', sdpMid: '0', sdpMLineIndex: 0 }));
  await Promise.all([answerPromise, candidatePromise]);
  assert.deepEqual(calls.map(([kind]) => kind), ['answer', 'candidate']);
  assert.equal(calls[1][1].candidate, 'candidate:1');
  transport.close();
});

