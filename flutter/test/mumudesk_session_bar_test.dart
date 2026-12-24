import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart' show isTest;
import 'package:flutter_hbb/desktop/mumudesk/mumudesk_session_bar.dart';
import 'package:flutter_hbb/generated_bridge.dart';
import 'package:flutter_hbb/models/model.dart' show FFI;
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/models/server_model.dart';
import 'package:flutter_test/flutter_test.dart';

class _Parent extends Fake implements FFI {}

class _Binding extends Fake implements RustdeskImpl {
  @override
  String translate(
          {required String name, required String locale, dynamic hint}) =>
      name;
}

void main() {
  testWidgets(
      'controller bar handles only local actions and reflects current permissions',
      (tester) async {
    var remoteDown = 0;
    var closed = 0;
    Widget page(bool? keyboard) => MaterialApp(
            home: Scaffold(
                body: Stack(children: [
          Positioned.fill(
              child: Listener(
                  behavior: HitTestBehavior.opaque,
                  onPointerDown: (_) => remoteDown++)),
          Positioned.fill(
              child: MuMuRemoteSessionBar(
                  peerId: '901',
                  keyboard: keyboard,
                  viewOnly: false,
                  onDisconnect: () => closed++)),
        ])));
    await tester.pumpWidget(page(null));
    expect(find.text('控制端 · 已连接'), findsOneWidget);
    expect(find.textContaining('901'), findsNothing);
    await tester.tapAt(const Offset(400, 300));
    expect(remoteDown, 1);
    await tester.tap(find.byTooltip('展开连接详情和权限'));
    await tester.pump();
    expect(find.text('901 · 键鼠权限未回报'), findsOneWidget);
    await tester.pumpWidget(page(false));
    expect(find.text('901 · 已禁用键鼠'), findsOneWidget);
    await tester.tap(find.byTooltip('收起连接详情'));
    await tester.pump();
    expect(find.textContaining('901'), findsNothing);
    await tester.tap(find.text('控制端 · 已连接'));
    await tester.pump();
    expect(find.text('901 · 已禁用键鼠'), findsOneWidget);
    await tester.pump(muMuSessionBarIdle);
    expect(find.textContaining('901'), findsNothing);
    await tester.tap(find.byTooltip('断开连接'));
    expect(closed, 1);
    expect(remoteDown, 1);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
      'controller snaps to the nearest edge and stays reachable after resizing',
      (tester) async {
    Widget page(double width) => MaterialApp(
            home: Scaffold(
                body: SizedBox(
          width: width,
          height: 350,
          child: MuMuRemoteSessionBar(
              peerId: '901',
              keyboard: true,
              viewOnly: true,
              onDisconnect: () {}),
        )));
    await tester.pumpWidget(page(700));
    final badge = find.byType(MuMuSessionBadge);
    final start = tester.getRect(badge);
    await tester.drag(find.text('控制端 · 已连接'), const Offset(370, 130));
    await tester.pump();
    expect(tester.getRect(badge).right, 700 - start.left);
    expect(tester.getRect(badge).top, greaterThan(start.top));
    await tester.pumpWidget(page(250));
    await tester.tap(find.byTooltip('展开连接详情和权限'));
    await tester.pump();
    expect(find.text('901 · 仅查看'), findsOneWidget);
    expect(tester.getRect(badge).right, lessThanOrEqualTo(250));
    expect(find.byTooltip('断开连接').hitTestable(), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
      'only a single authorized, active desktop can show the controlled bar',
      (tester) async {
    isTest = true;
    platformFFI.setBindingForTesting(_Binding());
    final model = ServerModel(WeakReference(_Parent()));
    final client =
        Client(1, false, false, false, 'Desk', '101', true, true, false);
    model.clients.add(client);
    expect(model.canCompactCm, isFalse);
    client.authorized = true;
    expect(model.canCompactCm, isTrue);
    client.incomingVoiceCall = true;
    expect(model.canCompactCm, isFalse);
    client.incomingVoiceCall = false;
    model.clients
        .add(Client(2, false, false, false, 'Desk', '102', true, true, false));
    expect(model.canCompactCm, isFalse);
    model.clients.removeLast();
    var expansions = 0;
    var disconnects = 0;
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: SizedBox(
      width: 226,
      height: 42,
      child: MuMuSessionBadge(
          controlled: true,
          clock: client.cmSessionClock,
          onPanStart: (_) {},
          onToggle: () => expansions++,
          onDisconnect: () => disconnects++),
    ))));
    expect(find.text('被控端 · 已连接'), findsOneWidget);
    await tester.tap(find.byTooltip('展开连接详情和权限'));
    await tester.tap(find.byTooltip('断开连接'));
    expect((expansions, disconnects), (1, 1));
    client.disconnected = true;
    expect(model.canCompactCm, isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
