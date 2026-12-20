import test from 'node:test';
import assert from 'node:assert/strict';
import { attachInput } from '../src/input.js';

function node(rect = { left: 0, top: 0, width: 100, height: 100 }) {
  const target = new EventTarget();
  target.getBoundingClientRect = () => rect;
  target.focus = () => {};
  target.ownerDocument = new EventTarget();
  target.ownerDocument.pointerLockElement = null;
  target.setPointerCapture = () => {};
  target.releasePointerCapture = () => {};
  return target;
}

function event(type, fields) {
  return Object.assign(new Event(type, { bubbles: false, cancelable: true }), fields);
}

test('releases held keys when the keyboard surface loses focus', () => {
  const surface = node();
  const keyboard = node();
  const messages = [];
  const input = attachInput({ surface, keyboard, send: (message) => messages.push(message) });
  keyboard.dispatchEvent(event('keydown', { key: 'a', code: 'KeyA', keyCode: 65,
    altKey: false, ctrlKey: false, shiftKey: false, metaKey: false,
    isComposing: false }));
  keyboard.dispatchEvent(new Event('blur'));
  assert.equal(messages.length, 2);
  assert.equal(messages[0].union.key_event.chr, 97);
  assert.equal(messages[0].union.key_event.down, true);
  assert.equal(messages[1].union.key_event.chr, 97);
  assert.equal(messages[1].union.key_event.down, false);
  input.dispose();
});

test('legacy shortcuts release the original key and send an IME commit only once', () => {
  const surface = node(), keyboard = node(), keys = [];
  const input = attachInput({ surface, keyboard, send: (m) => keys.push(m.union.key_event) });
  const dispatch = (type, fields) => keyboard.dispatchEvent(event(type, fields));
  dispatch('keydown', { code: 'ControlLeft', key: 'Control', ctrlKey: true });
  dispatch('keydown', { code: 'KeyC', key: 'c', ctrlKey: true });
  dispatch('keyup', { code: 'ControlLeft', key: 'Control' });
  dispatch('keyup', { code: 'KeyC', key: 'C' });
  assert.deepEqual(keys.map((k) => [k.down, k.control_key ?? k.chr, k.modifiers]), [
    [true, 4, []], [true, 99, [4]], [false, 4, []], [false, 99, [4]],
  ]);
  dispatch('compositionstart', {});
  dispatch('keydown', { code: 'KeyM', key: 'Process', isComposing: true });
  dispatch('beforeinput', { data: 'mu', inputType: 'insertCompositionText', isComposing: true });
  dispatch('compositionend', { data: '沐木' });
  dispatch('beforeinput', { data: '沐木', inputType: 'insertText' });
  dispatch('keydown', { code: 'KeyE', key: 'é' });
  dispatch('keyup', { code: 'KeyE', key: 'é' });
  dispatch('beforeinput', { data: '😸', inputType: 'insertText' });
  dispatch('beforeinput', { inputType: 'deleteContentBackward' });
  assert.deepEqual(keys.slice(4).map((k) => k.seq ?? k.control_key), ['沐木', 'é', '😸', 2]);
  assert.equal(keys.at(-1).press, true);
  input.dispose();
});

test('a touch positions the pointer before pressing and respects the visible display bounds', () => {
  const surface = node(), keyboard = node(), events = [];
  const input = attachInput({ surface, keyboard, send: (m) => events.push(m.union.mouse_event) });
  const touch = (type, x, y, primary = true) => surface.dispatchEvent(event(type, {
    pointerType: 'touch', pointerId: primary ? 1 : 2, button: 0,
    isPrimary: primary, clientX: x, clientY: y,
  }));
  input.setDisplay({ x: -200, y: 5, width: 200, height: 100 });
  touch('pointerdown', 50, 5);
  touch('pointerdown', 30, 30, false);
  touch('pointerdown', 50, 50);
  touch('pointermove', 101, 95);
  touch('pointerup', 101, 95);
  assert.deepEqual(events.map((e) => [e.mask, e.x, e.y]), [
    [0, -100, 55], [9, -100, 55], [0, -1, 104], [10, -1, 104],
  ]);
  input.setDisplay({ x: -200, y: 5, width: 200, height: 100, fit: false });
  touch('pointermove', 25, 25);
  assert.deepEqual(events.at(-1), { mask: 0, x: -125, y: 30, modifiers: [] });
  input.dispose();
});

test('pointer lock sends bounded deltas and losing authorization stops all new input', async () => {
  const surface = node(), keyboard = node(), frames = [], modes = [];
  const doc = surface.ownerDocument;
  const setLock = (target) => {
    doc.pointerLockElement = target;
    doc.dispatchEvent(new Event('pointerlockchange'));
  };
  surface.requestPointerLock = () => setLock(surface);
  doc.exitPointerLock = () => setLock(null);
  let allowed = true;
  const input = attachInput({ surface, keyboard, enabled: () => allowed,
    send: (m) => frames.push(m.union), onRelativeChange: (v) => modes.push(v) });
  assert.equal(await input.toggleRelative(), true);
  surface.dispatchEvent(event('pointermove', { movementX: 20000, movementY: -5 }));
  assert.deepEqual(frames.at(-1).mouse_event, { mask: 5, x: 10000, y: -5, modifiers: [] });
  keyboard.dispatchEvent(event('keydown', { code: 'ShiftLeft', key: 'Shift', shiftKey: true }));
  input.setEnabled(false);
  assert.equal(frames.at(-1).key_event.down, false);
  assert.deepEqual(modes, [true, false]);
  const released = frames.length;
  keyboard.dispatchEvent(event('keydown', { key: 'a', code: 'KeyA' }));
  input.setEnabled(true);
  allowed = false;
  surface.dispatchEvent(event('pointerdown', { button: 0, clientX: 2, clientY: 2 }));
  keyboard.dispatchEvent(event('beforeinput', { inputType: 'insertText', data: '不应发送' }));
  assert.equal(await input.toggleRelative(), false);
  assert.equal(frames.length, released);
  input.dispose();
});
