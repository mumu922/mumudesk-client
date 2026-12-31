import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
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
    expect(find.byTooltip('恢复连接状态条'), findsOneWidget);
    await tester.tapAt(const Offset(22, 102));
    await tester.pump();
    expect(find.text('控制端 · 已连接'), findsOneWidget);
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

  testWidgets('session bar has an explicit icon collapse and restore action',
      (tester) async {
    var disconnects = 0;
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: MuMuRemoteSessionBar(
      peerId: '902',
      keyboard: true,
      viewOnly: false,
      onDisconnect: () => disconnects++,
    ))));
    expect(find.byTooltip('缩成小图标'), findsOneWidget);
    await tester.tap(find.byTooltip('缩成小图标'));
    await tester.pump();
    expect(find.byTooltip('恢复连接状态条'), findsOneWidget);
    expect(find.byTooltip('断开连接'), findsOneWidget);
    expect(tester.getRect(find.byTooltip('恢复连接状态条')).size, const Size(44, 44));
    // A real pointer can still be over the old full-size bar after the click.
    // Hovering at that position must not immediately undo the compact action.
    await tester.sendEventToBinding(PointerHoverEvent(
        position: tester.getRect(find.byTooltip('恢复连接状态条')).center));
    await tester.pump();
    expect(find.byTooltip('恢复连接状态条'), findsOneWidget);
    await tester.pump(muMuSessionBarHideDelay);
    expect(find.byKey(const ValueKey('mumu-session-bar-hidden-handle')),
        findsOneWidget);
    final hiddenHandle = tester.widget<DecoratedBox>(
        find.byKey(const ValueKey('mumu-session-bar-hidden-handle')));
    expect(
        (hiddenHandle.decoration as BoxDecoration).color, Colors.transparent);
    await tester
        .tap(find.byKey(const ValueKey('mumu-session-bar-hidden-handle')));
    await tester.pump();
    expect(find.text('控制端 · 已连接'), findsOneWidget);
    await tester.tap(find.byTooltip('缩成小图标'));
    await tester.pump();
    await tester.tap(find.byTooltip('断开连接'));
    expect(disconnects, 1);
    await tester.tap(find.byTooltip('恢复连接状态条'));
    await tester.pump();
    expect(find.text('控制端 · 已连接'), findsOneWidget);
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
    var compacts = 0;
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
          onCompact: () => compacts++,
          onDisconnect: () => disconnects++),
    ))));
    expect(find.text('被控端 · 已连接'), findsOneWidget);
    await tester.tap(find.byTooltip('展开连接详情和权限'));
    await tester.tap(find.byTooltip('缩成小图标'));
    await tester.tap(find.byTooltip('断开连接'));
    expect((expansions, compacts, disconnects), (1, 1, 1));
    client.disconnected = true;
    expect(model.canCompactCm, isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
      'controlled bar expands in place and opens the full panel separately',
      (tester) async {
    var toggles = 0;
    var panels = 0;
    Widget page({required bool expanded}) => MaterialApp(
        home: Scaffold(
            body: Align(
      alignment: Alignment.topLeft,
      child: SizedBox(
        width: expanded ? 294 : 208,
        height: expanded ? 62 : 42,
        child: MuMuSessionBadge(
          controlled: true,
          clock: Stopwatch(),
          details: expanded ? '来自 123456 · 已允许键鼠' : null,
          onPanStart: (_) {},
          onToggle: () => toggles++,
          onOpenPanel: () => panels++,
          onCompact: () {},
          onDisconnect: () {},
        ),
      ),
    )));
    await tester.pumpWidget(page(expanded: false));
    expect(tester.getRect(find.byType(MuMuSessionBadge)).size,
        const Size(208, 42));
    expect(find.textContaining('来自 123456'), findsNothing);
    expect(find.byTooltip('打开连接管理面板'), findsNothing);
    await tester.tap(find.byTooltip('展开连接详情和权限'));
    expect((toggles, panels), (1, 0));
    await tester.pumpWidget(page(expanded: true));
    expect(tester.getRect(find.byType(MuMuSessionBadge)).size,
        const Size(294, 62));
    expect(find.text('来自 123456 · 已允许键鼠'), findsOneWidget);
    await tester.tap(find.byTooltip('打开连接管理面板'));
    expect(panels, 1);
    await tester.tap(find.byTooltip('收起连接详情'));
    expect((toggles, panels), (2, 1));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('hidden compact badge keeps an invisible edge restore handle',
      (tester) async {
    var restored = 0;
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: SizedBox(
      width: 226,
      height: 44,
      child: MuMuSessionBadge(
        controlled: true,
        compact: true,
        hidden: true,
        onPanStart: (_) {},
        onToggle: () => restored++,
        onHover: () => restored++,
        onDisconnect: () {},
      ),
    ))));
    final handle = find.byKey(const ValueKey('mumu-session-bar-hidden-handle'));
    expect(handle, findsOneWidget);
    expect(tester.getRect(handle).size, const Size(4, 44));
    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.addPointer(location: tester.getRect(handle).center);
    await gesture.moveTo(tester.getRect(handle).center);
    await tester.pump();
    await tester.pump();
    expect(restored, 1);
    await tester.tap(handle);
    expect(restored, 2);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
