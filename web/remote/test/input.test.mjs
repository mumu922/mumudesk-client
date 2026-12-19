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
