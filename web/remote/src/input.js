// Browser-only input adapter for an already-authorized remote surface.
// Messages match libs/base/protos/message.proto with ts-proto's union shape.
// Only the two supplied nodes consume input. Page lifecycle events release held keys.

const BUTTON_LEFT = 1;
const BUTTON_RIGHT = 2;
const BUTTON_MIDDLE = 4;
const BUTTON_BACK = 8;
const BUTTON_FORWARD = 16;
const BUTTONS = [BUTTON_LEFT, BUTTON_MIDDLE, BUTTON_RIGHT, BUTTON_BACK, BUTTON_FORWARD];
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
  Print: 55, Insert: 58, Scroll: 62, NumLock: 63, RWin: 64, Apps: 65,
  Multiply: 66, Add: 67, Subtract: 68, Decimal: 69, Divide: 70, Equals: 71,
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
  ['ShiftRight', CONTROL.RShift], ['Space', CONTROL.Space], ['Tab', CONTROL.Tab],
  ['ArrowUp', CONTROL.UpArrow], ['NumpadEnter', CONTROL.NumpadEnter],
  ['Numpad0', CONTROL.Numpad0], ['Numpad1', CONTROL.Numpad1],
  ['Numpad2', CONTROL.Numpad2], ['Numpad3', CONTROL.Numpad3],
  ['Numpad4', CONTROL.Numpad4], ['Numpad5', CONTROL.Numpad5],
  ['Numpad6', CONTROL.Numpad6], ['Numpad7', CONTROL.Numpad7],
  ['Numpad8', CONTROL.Numpad8], ['Numpad9', CONTROL.Numpad9],
  ['NumpadMultiply', CONTROL.Multiply], ['NumpadAdd', CONTROL.Add],
  ['NumpadSubtract', CONTROL.Subtract], ['NumpadDecimal', CONTROL.Decimal],
  ['NumpadDivide', CONTROL.Divide], ['NumpadEqual', CONTROL.Equals],
  ['PrintScreen', CONTROL.Print], ['Insert', CONTROL.Insert],
  ['ScrollLock', CONTROL.Scroll], ['NumLock', CONTROL.NumLock],
  ['ContextMenu', CONTROL.Apps], ['AudioVolumeMute', CONTROL.VolumeMute],
  ['AudioVolumeUp', CONTROL.VolumeUp], ['AudioVolumeDown', CONTROL.VolumeDown],
  ['MetaLeft', CONTROL.Meta], ['MetaRight', CONTROL.RWin],
  ['F1', CONTROL.F1], ['F2', CONTROL.F2], ['F3', CONTROL.F3], ['F4', CONTROL.F4],
  ['F5', CONTROL.F5], ['F6', CONTROL.F6], ['F7', CONTROL.F7], ['F8', CONTROL.F8],
  ['F9', CONTROL.F9], ['F10', CONTROL.F10], ['F11', CONTROL.F11], ['F12', CONTROL.F12],
]);
const MODIFIER_CODES = new Map([
  ['AltLeft', CONTROL.Alt], ['AltRight', CONTROL.Alt],
  ['ControlLeft', CONTROL.Control], ['ControlRight', CONTROL.Control],
  ['ShiftLeft', CONTROL.Shift], ['ShiftRight', CONTROL.Shift],
  ['MetaLeft', CONTROL.Meta], ['MetaRight', CONTROL.Meta],
]);

function callable(value, fallback) {
  return typeof value === 'function' ? value : fallback;
}
function modifiers(event) {
  const own = MODIFIER_CODES.get(event.code);
  const result = [];
  if (event.altKey && own !== CONTROL.Alt) result.push(CONTROL.Alt);
  if (event.ctrlKey && own !== CONTROL.Control) result.push(CONTROL.Control);
  if (event.shiftKey && own !== CONTROL.Shift) result.push(CONTROL.Shift);
  if (event.metaKey && own !== CONTROL.Meta) result.push(CONTROL.Meta);
  return result;
}
function emit(send, message) {
  send({ union: { $case: message[0], [message[0]]: message[1] } });
}
function point(event, display, media, dragging) {
  if (display.relative) {
    const delta = (v) => Math.max(-10000, Math.min(10000, Math.round(v || 0)));
    return { x: delta(event.movementX), y: delta(event.movementY) };
  }
  const view = media.find((el) => el.getClientRects().length) || event.currentTarget;
  const rect = view.getBoundingClientRect();
  if (rect.width <= 0 || rect.height <= 0) return null;
  const { width, height } = display;
  const scale = display.fit ? Math.min(rect.width / width, rect.height / height) : 1;
  const x = (event.clientX - rect.left - (rect.width - width * scale) / 2) / scale;
  const y = (event.clientY - rect.top - (rect.height - height * scale) / 2) / scale;
  if (!dragging && (x < 0 || y < 0 || x >= width || y >= height)) return null;
  return {
    x: display.x + Math.max(0, Math.min(width - 1, Math.round(x))),
    y: display.y + Math.max(0, Math.min(height - 1, Math.round(y))),
  };
}

export function attachInput({ surface, keyboard, send, enabled, notice, onRelativeChange } = {}) {
  if (!surface || !keyboard || typeof send !== 'function') throw new TypeError('surface, keyboard and send are required');
  const canSend = callable(enabled, () => true);
  const tell = callable(notice, () => {});
  const display = { x: 0, y: 0, width: 1, height: 1, fit: true, relative: false };
  const media = Array.from(surface.querySelectorAll?.('canvas,video') || []);
  const pressedButtons = new Map();
  const pressedKeys = new Map();
  let composing = false;
  let lastCommit = '';
  let active = true;
  let disposed = false;
  const doc = surface.ownerDocument || globalThis.document;

  const allowed = () => !disposed && active && canSend();
  const requireAllowed = (notify = true) => {
    if (allowed()) return true;
    if (notify && !disposed) tell('远程输入未获授权');
    return false;
  };
  const isRemote = (event) => event.isPrimary !== false &&
    (event.target === surface || media.includes(event.target));
  const key = (body) => emit(send, ['key_event', {
    down: false, press: false, modifiers: [], mode: 0, ...body,
  }]);
  const mouse = (mask, x, y, mods = []) => emit(send, ['mouse_event', { mask, x, y, modifiers: mods }]);
  const onPointerMove = (event) => {
    if (!requireAllowed(false) || !isRemote(event)) return;
    const p = point(event, display, media, pressedButtons.size > 0);
    if (p) mouse(display.relative ? TYPE_RELATIVE : TYPE_MOVE, p.x, p.y, modifiers(event));
  };
  const onPointerDown = (event) => {
    if (!requireAllowed() || !isRemote(event)) return;
    const button = BUTTONS[event.button];
    const p = point(event, display, media, false);
    if (!button || !p) return;
    event.preventDefault();
    keyboard.focus({ preventScroll: true });
    pressedButtons.set(button, event.pointerId);
    const mods = modifiers(event);
    // Native button events do not move the cursor. A tap has no preceding hover.
    if (!display.relative) mouse(TYPE_MOVE, p.x, p.y, mods);
    mouse(TYPE_DOWN | (button << 3), p.x, p.y, mods);
    if (event.pointerId != null && !display.relative) surface.setPointerCapture?.(event.pointerId);
  };
  const onPointerUp = (event) => {
    const button = BUTTONS[event.button];
    if (!pressedButtons.has(button) || pressedButtons.get(button) !== event.pointerId) return;
    pressedButtons.delete(button);
    if (!requireAllowed()) return;
    event.preventDefault();
    const p = point(event, display, media, true);
    mouse(TYPE_UP | (button << 3), p?.x ?? 0, p?.y ?? 0, modifiers(event));
    if (event.pointerId != null) surface.releasePointerCapture?.(event.pointerId);
  };
  const onPointerCancel = (event) => {
    if (event.type === 'lostpointercapture' && event.pointerId == null) {
      for (const [button] of pressedButtons) {
        if (allowed()) mouse(TYPE_UP | (button << 3), 0, 0);
      }
      pressedButtons.clear();
      return;
    }
    for (const [button, id] of pressedButtons) {
      if (id !== event.pointerId) continue;
      pressedButtons.delete(button);
      if (allowed()) mouse(TYPE_UP | (button << 3), 0, 0);
      if (event.pointerId != null) surface.releasePointerCapture?.(event.pointerId);
    }
  };
  const onContextMenu = (event) => {
    if (allowed() && isRemote(event)) event.preventDefault();
  };
  const onWheel = (event) => {
    if (!requireAllowed(false) || !isRemote(event) || !point(event, display, media, false)) return;
    event.preventDefault();
    mouse(TYPE_WHEEL, -Math.sign(event.deltaX), -Math.sign(event.deltaY), modifiers(event));
  };
  const onKeyDown = (event) => {
    lastCommit = '';
    if (!requireAllowed() || composing || event.isComposing || event.key === 'Process' || event.keyCode === 229) return;
    const control = CONTROL_KEYS.get(event.code);
    if (control == null && [...event.key].length !== 1) return;
    event.preventDefault();
    const id = event.code || event.key;
    if (pressedKeys.has(id)) return;
    const chr = event.key.codePointAt(0);
    if (control == null && chr > 0x7f) {
      // Native seq/Unicode input inserts once per message, including key-up.
      key({ seq: event.key });
      return;
    }
    const body = control == null ? { chr } : { control_key: control };
    body.modifiers = modifiers(event);
    pressedKeys.set(id, body);
    key({ ...body, down: true });
  };
  const onKeyUp = (event) => {
    const id = event.code || event.key;
    const body = pressedKeys.get(id);
    if (!body) return;
    pressedKeys.delete(id);
    if (!requireAllowed()) return;
    event.preventDefault();
    // Legacy shortcuts must release the same character and modifiers that went down.
    key(body);
  };
  const onBeforeInput = (event) => {
    if (composing || event.isComposing) return;
    if (!requireAllowed()) return;
    const { data, inputType } = event;
    if (inputType === 'deleteContentBackward') {
      event.preventDefault();
      key({ control_key: CONTROL.Backspace, press: true });
    } else if (inputType === 'insertLineBreak' || inputType === 'insertParagraph') {
      event.preventDefault();
      key({ control_key: CONTROL.Return, press: true });
    } else if ((inputType === 'insertText' || inputType === 'insertFromComposition') && data && data !== lastCommit) {
      event.preventDefault();
      key({ seq: data });
    }
    lastCommit = '';
    keyboard.value = '';
  };
  const onCompositionStart = () => { composing = allowed(); lastCommit = ''; };
  const onCompositionEnd = (event) => {
    const commit = composing && allowed() && event.data;
    composing = false;
    keyboard.value = '';
    if (!commit) return;
    key({ seq: event.data });
    lastCommit = event.data;
  };
  const onInput = () => {
    if (!composing) { keyboard.value = ''; lastCommit = ''; }
  };
  const release = () => {
    if (disposed) return;
    composing = false;
    lastCommit = '';
    keyboard.value = '';
    if (allowed()) for (const body of [...pressedKeys.values()].reverse()) key(body);
    pressedKeys.clear();
    for (const [button, id] of pressedButtons) {
      if (allowed()) mouse(TYPE_UP | (button << 3), 0, 0);
      if (surface.hasPointerCapture?.(id)) surface.releasePointerCapture(id);
    }
    pressedButtons.clear();
  };
  const setRelative = (relative) => {
    if (display.relative === relative) return;
    display.relative = relative;
    if (relative) {
      keyboard.focus({ preventScroll: true });
      mouse(TYPE_RELATIVE, 0, 0);
    }
    onRelativeChange?.(relative);
    tell(relative ? '相对鼠标已开启' : '相对鼠标已关闭');
  };
  const onBlur = () => {
    release();
    if (doc?.pointerLockElement === surface) doc.exitPointerLock?.();
    setRelative(false);
  };
  const onVisibility = () => { if (doc.hidden) onBlur(); };
  const onPointerLockChange = () => {
    if (doc?.pointerLockElement === surface) {
      if (allowed()) setRelative(true);
      else doc.exitPointerLock?.();
    } else if (display.relative) {
      release();
      setRelative(false);
    }
  };
  const toggleRelative = async () => {
    if (!allowed()) {
      tell('远程输入未获授权');
      return false;
    }
    if (doc?.pointerLockElement === surface) {
      await doc.exitPointerLock?.();
      return false;
    }
    try {
      await surface.requestPointerLock();
      if (!allowed()) {
        if (doc?.pointerLockElement === surface) doc.exitPointerLock?.();
        return false;
      }
      return doc?.pointerLockElement === surface;
    } catch (_) {
      tell('浏览器未允许相对鼠标');
      return false;
    }
  };
  const listeners = [
    [surface, 'pointermove', onPointerMove],
    [surface, 'pointerdown', onPointerDown],
    [surface, 'pointerup', onPointerUp],
    [surface, 'pointercancel', onPointerCancel],
    [surface, 'lostpointercapture', onPointerCancel],
    [surface, 'contextmenu', onContextMenu],
    [surface, 'wheel', onWheel, { passive: false }],
    [keyboard, 'keydown', onKeyDown],
    [keyboard, 'keyup', onKeyUp],
    [keyboard, 'beforeinput', onBeforeInput],
    [keyboard, 'input', onInput],
    [keyboard, 'compositionstart', onCompositionStart],
    [keyboard, 'compositionend', onCompositionEnd],
    [keyboard, 'blur', onBlur],
    [doc, 'pointerlockchange', onPointerLockChange],
    [doc, 'visibilitychange', onVisibility],
    [doc?.defaultView, 'blur', onBlur],
  ];
  for (const [target, type, handler, options] of listeners) target?.addEventListener(type, handler, options);
  const dispose = () => {
    if (disposed) return;
    onBlur();
    disposed = true;
    for (const [target, type, handler] of listeners) target?.removeEventListener(type, handler);
  };
  return {
    setDisplay({ x = 0, y = 0, width, height, fit = display.fit } = {}) {
      if ([x, y, width, height].every(Number.isFinite) && width >= 1 && height >= 1) {
        display.x = Math.round(x); display.y = Math.round(y);
        display.width = Math.round(width); display.height = Math.round(height);
      }
      display.fit = fit;
    },
    setEnabled(value) {
      if (!value && active) onBlur();
      active = Boolean(value);
    },
    toggleRelative,
    release,
    dispose,
  };
}
