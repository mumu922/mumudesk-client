import 'dart:ffi';
import 'dart:io';
import 'package:ffi/ffi.dart';

import '../utils/game_keys.dart';

/// Windows ships XInput. The bundled SDL mappings also cover HID controllers.
class SdlGamepads {
  final DynamicLibrary _lib;
  SdlGamepads._(this._lib);

  static SdlGamepads? load() {
    if (!Platform.isWindows) return null;
    final dll = File(Platform.resolvedExecutable).parent.uri.resolve('SDL3.dll');
    if (!File.fromUri(dll).existsSync()) return null;
    try {
      return open(DynamicLibrary.open(dll.toFilePath()));
    } on ArgumentError {
      return null;
    }
  }

  static SdlGamepads? open(DynamicLibrary lib) {
    final init = lib.lookupFunction<Bool Function(Uint32), bool Function(int)>(
        'SDL_InitSubSystem');
    if (!init(0x2000)) return null; // SDL_INIT_GAMEPAD
    for (final fn in ['SDL_SetJoystickEventsEnabled', 'SDL_SetGamepadEventsEnabled']) {
      lib.lookupFunction<Void Function(Bool), void Function(bool)>(fn)(false);
    }
    return SdlGamepads._(lib);
  }

  late final _list = _lib.lookupFunction<Pointer<Uint32> Function(Pointer<Int32>),
      Pointer<Uint32> Function(Pointer<Int32>)>('SDL_GetGamepads');
  late final _free = _lib.lookupFunction<Void Function(Pointer<Void>),
      void Function(Pointer<Void>)>('SDL_free');
  late final _open = _lib.lookupFunction<Pointer<Void> Function(Uint32),
      Pointer<Void> Function(int)>('SDL_OpenGamepad');
  late final _close = _lib.lookupFunction<Void Function(Pointer<Void>),
      void Function(Pointer<Void>)>('SDL_CloseGamepad');
  late final _name = _lib.lookupFunction<Pointer<Utf8> Function(Pointer<Void>),
      Pointer<Utf8> Function(Pointer<Void>)>('SDL_GetGamepadName');
  late final _connected = _lib.lookupFunction<Bool Function(Pointer<Void>),
      bool Function(Pointer<Void>)>('SDL_GamepadConnected');
  late final _update = _lib.lookupFunction<Void Function(), void Function()>(
      'SDL_UpdateJoysticks');
  late final _axis = _lib.lookupFunction<Int16 Function(Pointer<Void>, Int32),
      int Function(Pointer<Void>, int)>('SDL_GetGamepadAxis');
  late final _button = _lib.lookupFunction<Bool Function(Pointer<Void>, Int32),
      bool Function(Pointer<Void>, int)>('SDL_GetGamepadButton');
  late final _rumble = _lib.lookupFunction<Bool Function(Pointer<Void>, Uint16, Uint16, Uint32),
      bool Function(Pointer<Void>, int, int, int)>('SDL_RumbleGamepad');

  final _handles = <int, Pointer<Void>>{};

  Pointer<Void>? _find(int index) {
    _update();
    final old = _handles[index];
    if (old != null) {
      if (_connected(old)) return old;
      close(index);
      return null;
    }
    return using((arena) {
      final count = arena<Int32>();
      final ids = _list(count);
      if (ids == nullptr) return null;
      try {
        if (index < 0 || index >= count.value) return null;
        final pad = _open(ids[index]);
        if (pad == nullptr) return null;
        return _handles[index] = pad;
      } finally {
        _free(ids.cast());
      }
    });
  }

  String? name(int index) {
    final pad = _find(index);
    if (pad == null) return null;
    final name = _name(pad);
    return name == nullptr ? 'SDL Gamepad' : name.toDartString();
  }

  // Physical positions, independent of the labels printed on Nintendo/Sony pads.
  static const _buttons = [
    0x1000, 0x2000, 0x4000, 0x8000, 0x20, 0, 0x10, 0x40,
    0x80, 0x100, 0x200, 1, 2, 4, 8,
  ];

  PadSample? read(int index) {
    final pad = _find(index);
    if (pad == null) return null;
    var buttons = 0;
    for (var i = 0; i < _buttons.length; i++) {
      if (_button(pad, i)) buttons |= _buttons[i];
    }
    int y(int axis) => (-_axis(pad, axis)).clamp(-32768, 32767);
    int trigger(int axis) => (_axis(pad, axis).clamp(0, 32767) * 255 + 16383) ~/ 32767;
    return (
      buttons: buttons, leftX: _axis(pad, 0), leftY: y(1),
      rightX: _axis(pad, 2), rightY: y(3),
      leftTrigger: trigger(4), rightTrigger: trigger(5),
    );
  }

  bool rumble(int index, int motors) {
    final pad = _handles[index];
    if (pad == null || !_connected(pad)) return false;
    return _rumble(pad, (motors >> 8) * 257, (motors & 255) * 257,
        motors == 0 ? 0 : 1100);
  }

  void close(int index) {
    final pad = _handles.remove(index);
    if (pad != null) _close(pad);
  }
}
