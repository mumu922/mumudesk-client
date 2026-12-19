// Browser-only input adapter for an already-authorized remote surface.
// Messages match libs/base/protos/message.proto with ts-proto's union shape.
// It never installs document/window listeners and never reads outside the supplied nodes.

const BUTTON_LEFT = 1;
const BUTTON_RIGHT = 2;
const BUTTON_MIDDLE = 4;
const BUTTON_BACK = 8;
const BUTTON_FORWARD = 16;
const TYPE_MOVE = 0;
const TYPE_DOWN = 1;
const TYPE_UP = 2;
const TYPE_WHEEL = 3;
const TYPE_RELATIVE = 5;

const CONTROL = Object.freeze({
  Alt: 1, Backspace: 2, CapsLock: 3, Control: 4, Delete: 5,
  DownArrow: 6, End: 7, Escape: 8, F1: 9, F10: 10, F11: 11, F12: 12,
  F2: 13, F3: 14, F4: 15, F5: 16, F6: 17, F7: 18, F8: 19, F9: 20,
  Home: 21, LeftArrow: 22, Meta: 23, PageDown: 25, PageUp: 26, Return: 27,
  RightArrow: 28, Shift: 29, Space: 30, Tab: 31, UpArrow: 32,
  Numpad0: 33, Numpad1: 34, Numpad2: 35, Numpad3: 36, Numpad4: 37,
  Numpad5: 38, Numpad6: 39, Numpad7: 40, Numpad8: 41, Numpad9: 42,
  Print: 55, Insert: 58, Scroll: 62, NumLock: 63, Apps: 65,
  NumpadEnter: 72, RShift: 73, RControl: 74, RAlt: 75,
  VolumeMute: 76, VolumeUp: 77, VolumeDown: 78, CtrlAltDel: 100,
});
const CONTROL_KEYS = new Map([
  ['AltLeft', CONTROL.Alt], ['AltRight', CONTROL.RAlt],
  ['Backspace', CONTROL.Backspace], ['CapsLock', CONTROL.CapsLock],
  ['ControlLeft', CONTROL.Control], ['ControlRight', CONTROL.RControl],
  ['Delete', CONTROL.Delete], ['ArrowDown', CONTROL.DownArrow],
  ['End', CONTROL.End], ['Escape', CONTROL.Escape], ['Home', CONTROL.Home],
  ['ArrowLeft', CONTROL.LeftArrow], ['PageDown', CONTROL.PageDown],
  ['PageUp', CONTROL.PageUp], ['Enter', CONTROL.Return],
  ['ArrowRight', CONTROL.RightArrow], ['ShiftLeft', CONTROL.Shift],
  ['ShiftRight', CONTROL.RShift], [' ', CONTROL.Space], ['Tab', CONTROL.Tab],
  ['ArrowUp', CONTROL.UpArrow], ['NumpadEnter', CONTROL.NumpadEnter],
  ['Numpad0', CONTROL.Numpad0], ['Numpad1', CONTROL.Numpad1],
  ['Numpad2', CONTROL.Numpad2], ['Numpad3', CONTROL.Numpad3],
  ['Numpad4', CONTROL.Numpad4], ['Numpad5', CONTROL.Numpad5],
  ['Numpad6', CONTROL.Numpad6], ['Numpad7', CONTROL.Numpad7],
  ['Numpad8', CONTROL.Numpad8], ['Numpad9', CONTROL.Numpad9],
  ['PrintScreen', CONTROL.Print], ['Insert', CONTROL.Insert],
  ['ScrollLock', CONTROL.Scroll], ['NumLock', CONTROL.NumLock],
  ['ContextMenu', CONTROL.Apps], ['AudioVolumeMute', CONTROL.VolumeMute],
  ['AudioVolumeUp', CONTROL.VolumeUp], ['AudioVolumeDown', CONTROL.VolumeDown],
  ['MetaLeft', CONTROL.Meta], ['MetaRight', CONTROL.Meta],
  ['F1', CONTROL.F1], ['F2', CONTROL.F2], ['F3', CONTROL.F3], ['F4', CONTROL.F4],
  ['F5', CONTROL.F5], ['F6', CONTROL.F6], ['F7', CONTROL.F7], ['F8', CONTROL.F8],
  ['F9', CONTROL.F9], ['F10', CONTROL.F10], ['F11', CONTROL.F11], ['F12', CONTROL.F12],
]);
const MODIFIER_CODES = new Map([
  ['AltLeft', CONTROL.Alt], ['AltRight', CONTROL.RAlt],
  ['ControlLeft', CONTROL.Control], ['ControlRight', CONTROL.RControl],
  ['ShiftLeft', CONTROL.Shift], ['ShiftRight', CONTROL.RShift],
  ['MetaLeft', CONTROL.Meta], ['MetaRight', CONTROL.Meta],
]);

function callable(value, fallback) {
  return typeof value === 'function' ? value : fallback;
}
function codePoint(value) {
  const chars = [...value];
  return chars.length === 1 ? chars[0].codePointAt(0) : null;
}
function modifiers(event) {
  const result = [];
  if (event.altKey) result.push(CONTROL.Alt);
  if (event.ctrlKey) result.push(CONTROL.Control);
  if (event.shiftKey) result.push(CONTROL.Shift);
  if (event.metaKey) result.push(CONTROL.Meta);
  return result;
}
function emit(send, message) {
  send({ union: { $case: message[0], [message[0]]: message[1] } });
}
function point(event, display) {
  const rect = event.currentTarget.getBoundingClientRect();
  if (rect.width <= 0 || rect.height <= 0) return null;
  if (display.relative) return { x: event.movementX || 0, y: event.movementY || 0 };
  return {
    x: Math.max(0, Math.min(display.width - 1, Math.round((event.clientX - rect.left) * display.width / rect.width))),
    y: Math.max(0, Math.min(display.height - 1, Math.round((event.clientY - rect.top) * display.height / rect.height))),
  };
}
function mouse(send, event, display, mask, x, y, mods) {
  emit(send, ['mouse_event', { mask, x, y, modifiers: mods }]);
}
function controlKey(code) {
  return CONTROL_KEYS.get(code);
}

export function attachInput({ surface, keyboard, send, enabled, notice } = {}) {
  if (!surface || !keyboard || typeof send !== 'function') throw new TypeError('surface, keyboard and send are required');
  const canSend = callable(enabled, () => true);
  const tell = callable(notice, () => {});
  const display = { width: 1, height: 1, relative: false };
  const pressedButtons = new Set();
  const pressedKeys = new Map();
  let composing = false;
  let disposed = false;
  const doc = surface.ownerDocument || globalThis.document;

  const guard = (event) => {
    if (disposed || !canSend()) {
      if (!disposed) tell('远程输入未获授权');
      return false;
    }
    return true;
  };
  const sendKey = (event, down, force = false) => {
    if (!force && !guard(event)) return;
    const mods = modifiers(event);
    const ck = controlKey(event.code);
    const value = ck == null
      ? (codePoint(event.key) ?? event.keyCode >>> 0)
      : ck;
    const union = ck == null
      ? (value > 0x7f ? 'unicode' : 'chr')
      : 'control_key';
    const body = { down, press: false, modifiers: mods, mode: 0 };
    body[union] = value;
    emit(send, ['key_event', body]);
  };
  const onPointerMove = (event) => {
    if (!guard(event)) return;
    const p = point(event, display);
    if (p) mouse(send, event, display, display.relative ? TYPE_RELATIVE : TYPE_MOVE, p.x, p.y, modifiers(event));
  };
  const onPointerDown = (event) => {
    if (!guard(event)) return;
    event.preventDefault();
    keyboard.focus({ preventScroll: true });
    const button = [BUTTON_LEFT, BUTTON_MIDDLE, BUTTON_RIGHT][event.button] ?? (event.button === 3 ? BUTTON_BACK : BUTTON_FORWARD);
    pressedButtons.add(button);
    const p = point(event, display);
    if (p) mouse(send, event, display, TYPE_DOWN | (button << 3), p.x, p.y, modifiers(event));
    if (event.pointerId != null && surface.setPointerCapture) surface.setPointerCapture(event.pointerId);
  };
  const onPointerUp = (event) => {
    if (!guard(event)) return;
    event.preventDefault();
    const button = [BUTTON_LEFT, BUTTON_MIDDLE, BUTTON_RIGHT][event.button] ?? (event.button === 3 ? BUTTON_BACK : BUTTON_FORWARD);
    pressedButtons.delete(button);
    const p = point(event, display);
    if (p) mouse(send, event, display, TYPE_UP | (button << 3), p.x, p.y, modifiers(event));
    if (event.pointerId != null && surface.releasePointerCapture) surface.releasePointerCapture(event.pointerId);
  };
  const onPointerCancel = () => release();
  const onWheel = (event) => {
    if (!guard(event)) return;
    event.preventDefault();
    const dx = Math.sign(event.deltaX);
    const dy = Math.sign(event.deltaY);
    mouse(send, event, display, TYPE_WHEEL, -dx, -dy, modifiers(event));
  };
  const onKeyDown = (event) => {
    if (!guard(event)) return;
    if (composing || event.isComposing || event.key === 'Process') return;
    if (event.key.length === 1 || controlKey(event.code) != null) {
      event.preventDefault();
      if (!pressedKeys.has(event.code)) {
        pressedKeys.set(event.code, event);
        sendKey(event, true);
      }
    }
  };
  const onKeyUp = (event) => {
    if (!guard(event)) return;
    if (composing || event.isComposing || event.key === 'Process') return;
    if (pressedKeys.has(event.code)) {
      event.preventDefault();
      pressedKeys.delete(event.code);
      sendKey(event, false);
    }
  };
  const onBeforeInput = (event) => {
    if (composing || !guard(event) || !event.data || event.inputType === 'deleteContentBackward') return;
    if (event.inputType.startsWith('insert')) {
      event.preventDefault();
      emit(send, ['key_event', { down: false, press: false, modifiers: [], mode: 0, seq: event.data }]);
      keyboard.value = '';
    }
  };
  const onCompositionStart = () => { composing = true; };
  const onCompositionEnd = (event) => {
    composing = false;
    if (!guard(event) || !event.data) return;
    emit(send, ['key_event', { down: false, press: false, modifiers: [], mode: 0, seq: event.data }]);
    keyboard.value = '';
  };
  const onBlur = () => release();
  const onPointerLockChange = () => {
    display.relative = doc?.pointerLockElement === surface;
    tell(display.relative ? '相对鼠标已开启' : '相对鼠标已关闭');
  };
  const release = () => {
    if (disposed) return;
    for (const event of pressedKeys.values()) {
      sendKey(event, false, true);
    }
    pressedKeys.clear();
    for (const button of pressedButtons) {
      mouse(send, { currentTarget: surface }, display, TYPE_UP | (button << 3), 0, 0, []);
    }
    pressedButtons.clear();
  };
  const toggleRelative = async () => {
    if (disposed || !canSend()) {
      tell('远程输入未获授权');
      return false;
    }
    if (doc?.pointerLockElement === surface) {
      await doc.exitPointerLock?.();
      return false;
    }
    try {
      await surface.requestPointerLock();
      return doc?.pointerLockElement === surface;
    } catch (_) {
      tell('浏览器未允许相对鼠标');
      return false;
    }
  };
  const dispose = () => {
    if (disposed) return;
    release();
    disposed = true;
    surface.removeEventListener('pointermove', onPointerMove);
    surface.removeEventListener('pointerdown', onPointerDown);
    surface.removeEventListener('pointerup', onPointerUp);
    surface.removeEventListener('pointercancel', onPointerCancel);
    surface.removeEventListener('wheel', onWheel);
    keyboard.removeEventListener('keydown', onKeyDown);
    keyboard.removeEventListener('keyup', onKeyUp);
    keyboard.removeEventListener('beforeinput', onBeforeInput);
    keyboard.removeEventListener('compositionstart', onCompositionStart);
    keyboard.removeEventListener('compositionend', onCompositionEnd);
    keyboard.removeEventListener('blur', onBlur);
    doc?.removeEventListener('pointerlockchange', onPointerLockChange);
  };
  surface.addEventListener('pointermove', onPointerMove);
  surface.addEventListener('pointerdown', onPointerDown);
  surface.addEventListener('pointerup', onPointerUp);
  surface.addEventListener('pointercancel', onPointerCancel);
  surface.addEventListener('wheel', onWheel, { passive: false });
  keyboard.addEventListener('keydown', onKeyDown);
  keyboard.addEventListener('keyup', onKeyUp);
  keyboard.addEventListener('beforeinput', onBeforeInput);
  keyboard.addEventListener('compositionstart', onCompositionStart);
  keyboard.addEventListener('compositionend', onCompositionEnd);
  keyboard.addEventListener('blur', onBlur);
  doc?.addEventListener('pointerlockchange', onPointerLockChange);
  return {
    setDisplay({ x: _x = 0, y: _y = 0, width, height } = {}) {
      if (Number.isFinite(width) && width > 0 && Number.isFinite(height) && height > 0) {
        display.width = Math.round(width); display.height = Math.round(height);
      }
    },
    toggleRelative,
    release,
    dispose,
  };
}
