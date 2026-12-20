import 'package:flutter/material.dart';
import 'package:flutter_hbb/desktop/mumudesk/mumudesk_settings.dart';
import 'package:flutter_hbb/desktop/mumudesk/mumudesk_theme.dart';
import 'package:flutter_hbb/desktop/mumudesk/mumudesk_usb_host.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Widget narrow(Widget child) => MaterialApp(
        theme: mumuThemeData(),
        home: Scaffold(
          body: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(1.3)),
            child: SizedBox(
                width: 300, child: SingleChildScrollView(child: child)),
          ),
        ),
      );

  testWidgets('switch shows the supplied state until a change is confirmed',
      (tester) async {
    bool? request;
    await tester.pumpWidget(narrow(MuMuSettingSwitch(
      value: false,
      onChanged: (v) => request = v,
    )));
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(request, true);
    expect(find.text('关'), findsOneWidget);
    await tester.pumpWidget(narrow(const MuMuSettingSwitch(value: true)));
    await tester.pumpAndSettle();
    expect(find.text('开'), findsOneWidget);
    expect(tester.widget<Switch>(find.byType(Switch)).onChanged, isNull);
  });

  testWidgets('proxy edit is labelled and only available when unlocked',
      (tester) async {
    var opened = false;
    await tester.pumpWidget(narrow(const MuMuProxyRow()));
    expect(find.text('已锁定'), findsOneWidget);
    expect(find.text('配置'), findsNothing);
    await tester.pumpWidget(narrow(MuMuProxyRow(onTap: () => opened = true)));
    await tester.tap(find.text('配置'));
    expect(opened, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('USB actions wrap and leave long names and bus IDs readable',
      (tester) async {
    await tester.pumpWidget(narrow(const MuMuUsbHost(canShare: false)));
    final read = tester.getRect(find.text('读取本机 USB 设备'));
    final install = tester.getRect(find.text('安装共享端 usbipd-win'));
    expect(install.top, greaterThan(read.bottom));
    expect(find.textContaining('仍可在这里停止已有共享'), findsOneWidget);
    await tester.pumpWidget(narrow(const MuMuUsbDeviceTile(
      description: 'USB Composite High Speed Peripheral Controller',
      busId: '8-12',
      status: '使用中',
      action: '停止共享',
      onPressed: null,
    )));
    expect(tester.getRect(find.text('停止共享')).top,
        greaterThan(tester.getRect(find.text('总线 8-12 · 使用中')).bottom));
    expect(tester.widget<OutlinedButton>(find.byType(OutlinedButton)).onPressed,
        isNull);
    expect(tester.takeException(), isNull);
  });
}
