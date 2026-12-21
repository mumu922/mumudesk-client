import test from 'node:test';
import assert from 'node:assert/strict';
import { firstFrameRecovery } from '../src/first-frame-recovery.js';

test('first-frame recovery retries once and then fails clearly', () => {
  assert.equal(firstFrameRecovery(0), 'retry');
  assert.equal(firstFrameRecovery(1), 'fail');
  assert.equal(firstFrameRecovery(99), 'fail');
});

test('invalid recovery counters are deterministic', () => {
  assert.equal(firstFrameRecovery('bad'), 'retry');
  assert.equal(firstFrameRecovery(0, 0), 'fail');
});
