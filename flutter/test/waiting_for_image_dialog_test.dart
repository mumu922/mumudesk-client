import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/common/widgets/dialog.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/desktop/mumudesk/mumudesk_session_status.dart';
import 'package:flutter_hbb/generated_bridge.dart' hide Display;
import 'package:flutter_hbb/models/model.dart' show Display;
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_test/flutter_test.dart' hide isWindows;
import 'package:uuid/uuid.dart';

class _Binding extends Fake implements RustdeskImpl {
  @override
  String mainGetAppNameSync({dynamic hint}) => 'MuMuDesk';

  @override
  String translate(
          {required String name, required String locale, dynamic hint}) =>
      name;

  @override
  String mainGetLocalOption({required String key, dynamic hint}) => '';

  @override
  String getLocalFlutterOption({required String k, dynamic hint}) => '';

  @override
  bool isDisableAb({dynamic hint}) => false;

  @override
  bool isDisableAccount({dynamic hint}) => false;

  @override
  bool isDisableGroupPanel({dynamic hint}) => false;

  @override
  Future<void> sessionOnWaitingForImageDialogShow(
      {required SessionID sessionId, dynamic hint}) async {}

  @override
  Future<void> sessionInputOsPassword(
      {required SessionID sessionId,
      required String value,
      dynamic hint}) async {}
}

void main() {
  setUpAll(() async {
    isTest = true;
    platformFFI.setBindingForTesting(_Binding());
    await initGlobalFFI();
  });

  testWidgets(
      'Windows reports partial samples before video and clears them on reconnection',
      (tester) async {
    final monitor = gFFI.qualityMonitorModel;
    final peer = gFFI.ffiModel;
    addTearDown(() {
      monitor.clearSessionStats();
      peer.clear();
    });
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: MuMuSessionStatus(
                ffi: gFFI, compact: false, displaySettings: false))));
    await tester.tap(find.byTooltip('连接信息'));
    await tester.pumpAndSettle();
    expect(find.textContaining('请确认对方设备在线'), findsOneWidget);
    peer.setConnectionType('device', true, true, 'TCP');
    monitor.updateQualityStatus({'speed': '12kB/s', 'fps': '{}'});
    monitor.updateQualityStatus({'delay': '24', 'fps': '{}'});
    await tester.pump();
    expect(find.text('24 ms'), findsOneWidget);
    expect(find.text('12kB/s'), findsOneWidget);
    expect(find.text('0 FPS'), findsNothing);
    expect(find.textContaining('正在等待身份验证'), findsOneWidget);
    peer.pi.displays.value = [Display()];
    peer.waitForFirstImage.value = false;
    monitor.data.peerReady = true;
    monitor.updateQualityStatus({'speed': '0kB/s', 'fps': '{"0":0}'});
    await tester.pump();
    expect(find.text('0 FPS'), findsOneWidget);
    expect(find.text('24 ms'), findsOneWidget);
    peer.setConnectionType('device', true, false, 'Relay');
    await tester.pump();
    expect(find.text('24 ms'), findsNothing);
    expect(find.text('0kB/s'), findsNothing);
    expect(find.text('0 FPS'), findsNothing);
  }, skip: !isWindows);

  // A reconnect to an already selected Windows session reports the wait twice.
  testWidgets('no waiting dialog is left after a repeated wait is dismissed',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      navigatorKey: globalKey,
      home: const Scaffold(),
    ));
    final model = gFFI.ffiModel;
    model.waitForFirstImage.value = true;
    for (var i = 0; i < 2; i++) {
      model.showConnectedWaitingForImage(gFFI.dialogManager, gFFI.sessionId,
          'success', 'Successful', kMsgboxTextWaitingForImage);
    }
    await tester.pump();
    expect(find.text(kMsgboxTextWaitingForImage), findsWidgets);

    // Both the first frame and leaving the remote page end in dismissAll().
    gFFI.dialogManager.dismissAll();
    await tester.pump(const Duration(seconds: 2));
    expect(find.text(kMsgboxTextWaitingForImage), findsNothing);
  });

  testWidgets('wait-accept dialogs are isolated by session and type',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      navigatorKey: globalKey,
      home: const Scaffold(),
    ));
    final first = UuidValue('00000000-0000-4000-8000-000000000001');
    final second = UuidValue('00000000-0000-4000-8000-000000000002');
    showWaitAcceptDialog(
        first,
        'wait-remote-accept',
        'Prompt',
        'Please wait for the remote side to accept your session request...',
        gFFI.dialogManager);
    showWaitAcceptDialog(
        first,
        'wait-remote-accept',
        'Prompt',
        'Please wait for the remote side to accept your session request...',
        gFFI.dialogManager);
    showWaitAcceptDialog(
        second,
        'wait-remote-accept',
        'Prompt',
        'Please wait for the remote side to accept your session request...',
        gFFI.dialogManager);
    await tester.pump();
    expect(find.text('等待对方接受'), findsNWidgets(2));
    gFFI.dialogManager.dismissAll();
    await tester.pump();
    expect(find.text('等待对方接受'), findsNothing);
  });
}


