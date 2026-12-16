import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_hbb/native/win32.dart'
    if (dart.library.html) 'package:flutter_hbb/web/win32.dart';

import '../utils/game_keys.dart';
import 'platform_model.dart';

class GameInput {
  final bool Function() allowed;
  final Future<void> Function(List<Object>) sendReport;
  final GameKeys _keys;
  final visible = ValueNotifier(false);
  final _pad = Object();
  Timer? _poll;
  bool Function()? desktopFocused;
  bool Function()? canTouch;
  bool _neutral = false;
  int _retry = 0;
  int? controller;
  bool native = false;
  PadSample? _last;
  Future<void> _writes = Future.value();
  GameLayout layout = GameLayout();

  GameInput(
      {required this.allowed,
      required this.sendReport,
      required void Function(String, bool) emit})
      : _keys = GameKeys(emit);

  static const _option = 'mumudesk-game-keys-v1';

  GameLayout readLayout(String peerId) =>
      GameLayout.decode(bind.mainGetPeerOptionSync(id: peerId, key: _option));

  Future<void> saveLayout(String peerId, GameLayout next) async {
    await bind.mainSetPeerOption(
        id: peerId, key: _option, value: next.encode());
    pause();
    layout = next;
  }

  void _report(PadSample? sample) {
    if (sample == _last) return;
    _last = sample;
    _writes = _writes.then((_) async {
      try {
        await sendReport(padReport(sample));
      } catch (_) {
        if (native) setController(null);
      }
    });
  }

  void setController(int? index, {bool passthrough = false}) {
    pause();
    _report(null);
    _poll?.cancel();
    _poll = null;
    controller = index;
    native = index != null && passthrough;
    _retry = 0;
    if (index == null) return;
    _poll = Timer.periodic(const Duration(milliseconds: 16), (_) {
      if (!allowed() || canTouch?.call() != true) {
        pause();
        return;
      }
      if (desktopFocused?.call() != true) {
        if (_neutral) {
          _neutral = false;
          _keys.update(layout, _pad, {});
          if (_last != null) _report(neutralPad);
        }
        return;
      }
      if (_retry > 0) {
        --_retry;
        return;
      }
      final sample = readGamepad(index);
      if (sample == null) {
        _neutral = false;
        _keys.update(layout, _pad, {});
        _report(null);
        _retry = 60;
        return;
      }
      final active = activePadButtons(sample, layout.deadZone);
      // Require a neutral report before accepting input after a focus change.
      if (!_neutral) {
        _neutral = active.isEmpty;
        if (!_neutral) return;
      }
      if (native) {
        _report(sample);
      } else {
        _keys.update(layout, _pad, active);
      }
    });
  }

  void setOverlay(bool show) {
    pause();
    visible.value = show && allowed();
  }

  void touch(int pointer, Set<GameButton> buttons) {
    if (!visible.value || !allowed() || canTouch?.call() != true) {
      pause();
      return;
    }
    _keys.update(layout, pointer, buttons);
  }

  void pause() {
    _neutral = false;
    if (_last != null) _report(neutralPad);
    _keys.release();
  }

  void stop() {
    setController(null);
    visible.value = false;
  }
}
