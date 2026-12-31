import 'dart:async';
import 'dart:collection';
import 'dart:math';

import 'package:flutter/services.dart';

/// An engine has a single Windows view, shared by its remote tabs.
class WindowsPen {
  static const _channel = MethodChannel('org.mumudesk/pen');
  static WindowsPen? _owner;

  final bool Function() allowed;
  final Point<int>? Function(Offset logical) remotePoint;
  final Future<void> Function(List<Object>, int) send;
  final bool Function()? supportsReceipts;
  final void Function(String)? notice;
  Offset? Function(Offset physical)? hitTest;
  bool _contact = false;
  bool _sending = false;
  final _queue = Queue<(List<Object>, int)>();
  int _activation = 0;
  bool _confirmed = false;
  Timer? _deadline;

  WindowsPen({
    required this.allowed,
    required this.remotePoint,
    required this.send,
    this.supportsReceipts,
    this.notice,
  });

  bool get enabled => identical(_owner, this);

  Future<bool> enable() async {
    if (enabled) return true;
    if (!allowed() || hitTest == null) return false;
    _owner?.stop();
    _owner = this;
    _activation = DateTime.now().microsecondsSinceEpoch;
    _confirmed = false;
    _channel.setMethodCallHandler((call) async {
      final data = call.arguments;
      if (enabled && call.method == 'sample' && data is List<int>) {
        sample(data);
      }
    });
    try {
      final ready = await _channel.invokeMethod<bool>('enable', true);
      if (ready == true && enabled && allowed()) {
        notice?.call(supportsReceipts?.call() == true
            ? '本机已启用 Windows Ink，请在远控画面落笔以确认被控端接收'
            : '本机已启用 Windows Ink，当前被控版本无法确认落笔');
        return true;
      }
    } on PlatformException {
      // The native view was closed while the switch was changing.
    } on MissingPluginException {
      // The runner predates Windows Ink support.
    }
    stop();
    return false;
  }

  void stop() {
    if (!enabled) return;
    _deadline?.cancel();
    _deadline = null;
    _contact = false;
    _queue.clear();
    // Release a synthetic device even after a completed stroke.
    _enqueue([4, 0, 0, 0, 0, 0, false, false]);
    _owner = null;
    _channel.setMethodCallHandler(null);
    unawaited(_disable());
  }

  void acceptResult(int activation, bool ready) {
    if (!enabled || activation != _activation) return;
    _deadline?.cancel();
    _deadline = null;
    if (!ready) {
      stop();
      notice?.call('被控端未能注入笔输入，已关闭数位板。请检查 Windows Ink 和桌面权限');
    } else if (!_confirmed) {
      _confirmed = true;
      notice?.call('被控端 Windows 已接收落笔，请在绘图软件中确认压感');
    }
  }

  Future<void> _disable() async {
    try {
      await _channel.invokeMethod<bool>('enable', false);
    } on PlatformException {
      // A closing window also removes its own subclass.
    } on MissingPluginException {
      // Older runner.
    }
  }

  void sample(List<int> data) {
    if (data.length != 8 || data[0] < 1 || data[0] > 3 || !allowed()) {
      cancel();
      return;
    }
    final phase = data[0];
    if (phase == 1) cancel();
    if (phase != 1 && !_contact) return;
    final point = hitTest?.call(Offset(data[1].toDouble(), data[2].toDouble()));
    final remote = point == null ? null : remotePoint(point);
    if (remote == null) {
      cancel();
      return;
    }
    _contact = phase != 3;
    if (phase == 1 &&
        enabled &&
        !_confirmed &&
        supportsReceipts?.call() == true) {
      _deadline ??= Timer(const Duration(seconds: 6), () {
        if (enabled && !_confirmed) {
          stop();
          notice?.call('没有收到被控端落笔回执，已关闭数位板并恢复普通指针');
        }
      });
    }
    _enqueue([
      phase,
      remote.x,
      remote.y,
      data[3].clamp(0, 1024),
      data[4].clamp(-90, 90),
      data[5].clamp(-90, 90),
      data[6] != 0,
      data[7] != 0
    ]);
  }

  void cancel() {
    if (!_contact) return;
    _contact = false;
    _enqueue([4, 0, 0, 0, 0, 0, false, false]);
  }

  void _enqueue(List<Object> event) {
    // FRB dispatch is asynchronous. Only intermediate moves may be coalesced.
    if (event.first == 2 && _queue.isNotEmpty && _queue.last.$1.first == 2) {
      _queue.removeLast();
    }
    _queue.add((event, _activation));
    if (!_sending) unawaited(_flush());
  }

  Future<void> _flush() async {
    _sending = true;
    try {
      while (_queue.isNotEmpty) {
        final (event, activation) = _queue.removeFirst();
        await send(event, activation);
      }
    } catch (_) {
      _contact = false;
      _queue.clear();
      if (enabled) {
        stop();
        notice?.call('笔输入发送失败，已关闭数位板');
      }
    } finally {
      _sending = false;
      if (_queue.isNotEmpty) unawaited(_flush());
    }
  }
}
