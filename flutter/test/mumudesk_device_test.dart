import 'dart:math';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/models/game_input.dart';
import 'package:flutter_hbb/models/windows_pen.dart';
import 'package:flutter_hbb/utils/game_keys.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const held = (
    buttons: 4096,
    leftX: 0,
    leftY: 0,
    rightX: 0,
    rightY: 0,
    leftTrigger: 0,
    rightTrigger: 0,
  );
  testWidgets('Only the active virtual controller can accept a driver receipt',
      (tester) async {
    final reports = <(List<Object>, int)>[];
    PadSample? pad = neutralPad;
    var focused = true;
    final game = GameInput(
        allowed: () => true,
        supportsReceipts: () => true,
        notice: (_) {},
        readController: (_) => pad,
        emit: (_, __) => fail('native mode must not send mapped keys'),
        sendReport: (event, activation) async =>
            reports.add((event, activation)))
      ..canTouch = (() => true)
      ..desktopFocused = () => focused;
    addTearDown(game.stop);
    const tick = Duration(milliseconds: 17);
    game.setController(0, passthrough: true);
    await tester.pump(tick);
    expect(reports.single.$1, padReport(neutralPad));
    final generation = reports.single.$2;
    pad = held;
    game.acceptResult(generation - 1, true);
    await tester.pump(tick);
    expect(reports, hasLength(1));
    game.acceptResult(generation, true);
    await tester.pump(tick);
    // Do not apply the held button until the controller returns to neutral.
    expect(reports.last.$1, padReport(neutralPad));
    pad = neutralPad;
    await tester.pump(tick);
    pad = held;
    await tester.pump(tick);
    expect(reports.last.$1, padReport(held));
    focused = false;
    await tester.pump(tick);
    expect(reports.last.$1, padReport(null));
    focused = true;
    pad = neutralPad;
    await tester.pump(tick);
    final next = reports.last.$2;
    expect(next, isNot(generation));
    game.acceptResult(generation, false);
    expect(game.native, isTrue);
    game.acceptResult(next, true);
    pad = null;
    await tester.pump(tick);
    expect(reports.last.$1, padReport(null));
    game.stop();
    await tester.pump();
  });

  testWidgets('A missing driver receipt releases the virtual controller',
      (tester) async {
    final reports = <List<Object>>[];
    final game = GameInput(
        allowed: () => true,
        supportsReceipts: () => true,
        notice: (_) {},
        readController: (_) => neutralPad,
        emit: (_, __) {},
        sendReport: (event, _) async => reports.add(event))
      ..canTouch = (() => true)
      ..desktopFocused = () => true;
    game.setController(0, passthrough: true);
    await tester.pump(const Duration(seconds: 9));
    expect(game.controller, isNull);
    expect(reports.last, padReport(null));
  });

  testWidgets('Windows Ink requires a matching reply and restores the pointer',
      (tester) async {
    const channel = MethodChannel('org.mumudesk/pen');
    final messenger = tester.binding.defaultBinaryMessenger;
    final toggles = <bool>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      toggles.add(call.arguments as bool);
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final reports = <(List<Object>, int)>[];
    final messages = <String>[];
    final pen = WindowsPen(
        allowed: () => true,
        supportsReceipts: () => true,
        remotePoint: (p) => Point(p.dx.toInt(), p.dy.toInt()),
        notice: messages.add,
        send: (event, activation) async => reports.add((event, activation)))
      ..hitTest = (point) => point;
    expect(await pen.enable(), isTrue);
    pen.sample([1, 42, 57, 2048, -100, 111, 0, 1]);
    await tester.pump();
    final activation = reports.single.$2;
    expect(reports.single.$1, [1, 42, 57, 1024, -90, 90, false, true]);
    pen.acceptResult(activation + 1, true);
    expect(messages, hasLength(1));
    pen.acceptResult(activation, true);
    expect(messages.last, contains('已接收落笔'));
    pen.acceptResult(activation, false);
    await tester.pump();
    expect(pen.enabled, isFalse);
    expect(reports.last.$1.first, 4);
    expect(toggles, [true, false]);
    expect(await pen.enable(), isTrue);
    pen.sample([1, 10, 20, 500, 0, 0, 0, 0]);
    await tester.pump(const Duration(seconds: 7));
    expect(pen.enabled, isFalse);
    expect(messages.last, contains('回执'));
  });
}
