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
  final Future<void> Function(List<Object>) send;
  Offset? Function(Offset physical)? hitTest;
  bool _contact = false;
  bool _sending = false;
  final _queue = Queue<List<Object>>();

  WindowsPen({
    required this.allowed,
    required this.remotePoint,
    required this.send,
  });

  bool get enabled => identical(_owner, this);

  Future<bool> enable() async {
    if (enabled) return true;
    if (!allowed() || hitTest == null) return false;
    _owner?.stop();
    _owner = this;
    _channel.setMethodCallHandler((call) async {
      final data = call.arguments;
      if (enabled && call.method == 'sample' && data is List<int>) {
        sample(data);
      }
    });
    try {
      final ready = await _channel.invokeMethod<bool>('enable', true);
      if (ready == true && enabled && allowed()) return true;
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
    cancel();
    _owner = null;
    _channel.setMethodCallHandler(null);
    unawaited(_disable());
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
    if (event.first == 2 && _queue.isNotEmpty && _queue.last.first == 2) {
      _queue.removeLast();
    }
    _queue.add(event);
    if (!_sending) unawaited(_flush());
  }

  Future<void> _flush() async {
    _sending = true;
    try {
      while (_queue.isNotEmpty) {
        await send(_queue.removeFirst());
      }
    } catch (_) {
      _contact = false;
      _queue.clear();
      stop();
    } finally {
      _sending = false;
    }
  }
}
