import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_hbb/native/win32.dart'
    if (dart.library.html) 'package:flutter_hbb/web/win32.dart';

import '../utils/game_keys.dart';
import 'platform_model.dart';

class GameInput {
  final bool Function() allowed;
  final Future<void> Function(List<Object>, int) sendReport;
  final bool Function() supportsReceipts;
  final void Function(String) notice;
  final PadSample? Function(int) readController;
  Timer? _deadline;
  Timer? _stopMotors;
  bool vibration = true;
  bool _rumbleFailed = false;
  final Stopwatch _lastWrite = Stopwatch();
  int _generation = 0;
  bool _ready = false;
  bool _present = false;
  bool _announced = false;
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
      required this.supportsReceipts,
      required this.notice,
      this.readController = readGamepad,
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
    if (sample == _last &&
        (sample == null ||
            !supportsReceipts() ||
            _lastWrite.elapsed < const Duration(milliseconds: 800))) return;
    final generation = _generation;
    _last = sample;
    _lastWrite
      ..reset()
      ..start();
    _writes = _writes.then((_) async {
      if (sample != null && generation != _generation) return;
      try {
        await sendReport(padReport(sample), generation);
      } catch (_) {
        if (native && generation == _generation) {
          setController(null);
          notice('手柄数据发送失败，已停止手柄输入');
        }
      }
    });
  }

  void _stopVibration() {
    if (_stopMotors == null) return;
    _stopMotors?.cancel();
    _stopMotors = null;
    if (controller != null) rumbleGamepad(controller!, 0);
  }

  void rumble(int activation, int motors) {
    final index = controller;
    if (!native || !_ready || !vibration || index == null ||
        activation != _generation || motors < 0 || motors > 65535 ||
        !allowed() || desktopFocused?.call() != true || canTouch?.call() != true) return;
    if (motors == 0) {
      _stopVibration();
      return;
    }
    if (!rumbleGamepad(index, motors)) {
      if (!_rumbleFailed) notice('本机手柄未接受震动指令，按键和摇杆仍可用');
      _rumbleFailed = true;
      return;
    }
    _stopMotors?.cancel();
    _stopMotors = Timer(const Duration(milliseconds: 1100), _stopVibration);
  }

  void _releasePad() {
    _stopVibration();
    _deadline?.cancel();
    _deadline = null;
    _ready = false;
    if (_last != null) {
      _report(null);
      _generation++;
    }
  }

  void _beginPad() {
    final now = DateTime.now().microsecondsSinceEpoch;
    _generation = now > _generation ? now : _generation + 1;
    _report(neutralPad);
    _deadline = Timer(const Duration(seconds: 8), () {
      if (!native || _ready) return;
      setController(null);
      notice('被控端未确认虚拟手柄，已停止发送。请检查 ViGEmBus 驱动');
    });
  }

  void acceptResult(int activation, bool ready) {
    if (!native || _last == null) return;
    if (activation != _generation && (activation != 0 || supportsReceipts())) {
      return;
    }
    _deadline?.cancel();
    _deadline = null;
    if (!ready) {
      setController(null);
      notice('虚拟手柄不可用，已停止输入。请检查 ViGEmBus 驱动或改用按键映射');
      return;
    }
    if (!_ready) {
      _ready = true;
      _neutral = false;
      if (!_announced) notice('被控端已接收虚拟 Xbox 手柄输入，请先松开按键和摇杆');
      _announced = true;
    }
  }

  void setController(int? index, {bool passthrough = false}) {
    pause();
    _present = false;
    _announced = false;
    _poll?.cancel();
    _poll = null;
    if (controller != null && controller != index) closeGamepad(controller!);
    _rumbleFailed = false;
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
        if (_neutral || _last != null) pause();
        return;
      }
      if (_retry > 0) {
        --_retry;
        return;
      }
      final sample = readController(index);
      if (sample == null) {
        _neutral = false;
        _keys.update(layout, _pad, {});
        _releasePad();
        if (_present) notice('本机手柄已断开，已释放输入');
        _present = false;
        _announced = false;
        _retry = 60;
        return;
      }
      _present = true;
      final active = activePadButtons(sample, layout.deadZone);
      // Require a neutral report before accepting input after a focus change.
      if (!_neutral) {
        _neutral = active.isEmpty;
        if (!_neutral) {
          if (_ready) _report(neutralPad);
          return;
        }
      }
      if (native) {
        if (_last == null) {
          _beginPad();
        } else if (_ready) {
          _report(sample);
        } else {
          _report(neutralPad);
        }
      } else {
        if (!_announced) {
          notice('已检测到本机手柄，按键映射已启用');
          _announced = true;
        }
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
    _releasePad();
    _keys.release();
  }

  void stop() {
    setController(null);
    visible.value = false;
  }
}
