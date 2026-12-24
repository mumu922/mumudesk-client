import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart' show ColorThemeExtension, globalKey;
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/desktop/mumudesk/mumudesk_points.dart';
import 'package:flutter_hbb/generated_bridge.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_test/flutter_test.dart';

class _Binding extends Fake implements RustdeskImpl {
  final posts = <Map<String, dynamic>>[];
  final redemption = Completer<Map<String, dynamic>>();

  @override
  String mainGetLocalOption({required String key, dynamic hint}) {
    if (key == kOptionEnableFlutterHttpOnRust) return 'Y';
    return key == 'access_token' ? 'test-token' : '';
  }

  @override
  Future<String> mainGetApiServer({dynamic hint}) async =>
      'https://points.invalid';

  @override
  Future<void> mainHttpRequest(
      {required String url,
      required String method,
      String? body,
      required String header,
      dynamic hint}) async {
    if (method == 'post') posts.add(jsonDecode(body!));
  }

  @override
  Future<String?> mainGetHttpStatus({required String url, dynamic hint}) async {
    final body = switch (Uri.parse(url).path) {
      '/api/points/balance' => {'balance': 100, 'reserved': 1},
      '/api/points/ledger' => {
          'items': [
            {'reason': '兑换流量', 'kind': 'debit', 'route': 'redeem', 'delta': -3},
            {'kind': 'credit', 'route': 'welcome', 'points': 10},
            {'status': 'pending', 'route': 'admin', 'points': 2},
          ]
        },
      '/api/points/products' => {
          'source': 'local-isolated',
          'items': [
            {'product_id': 'free', 'points_cost': 0, 'points': 9},
            {'id': 'old', 'points': 5},
            {'id': 'legacy', 'price_points': '6.5'},
            {'id': 'empty', 'points_cost': ''},
          ]
        },
      '/api/points/redeem' => await redemption.future,
      _ => throw StateError(url),
    };
    return jsonEncode({
      'status_code': 200,
      'headers': {'content-type': 'application/json; charset=utf-8'},
      'body': jsonEncode(body),
    });
  }
}

void main() {
  late _Binding api;
  Future<void> render(WidgetTester tester) async {
    api = _Binding();
    platformFFI.setBindingForTesting(api);
    await tester.pumpWidget(MaterialApp(
      navigatorKey: globalKey,
      theme: ThemeData(extensions: [ColorThemeExtension.light]),
      home:
          const Scaffold(body: SingleChildScrollView(child: MuMuPointsCard())),
    ));
    await tester.pumpAndSettle();
  }

  testWidgets('shows server prices, localized ledger and isolated source',
      (tester) async {
    await render(tester);
    expect(find.textContaining('local-isolated'), findsOneWidget);
    for (final label in [
      '兑换流量 · 积分兑换',
      '入账 · 初始赠送',
      '待结算 · 管理员调整',
      '0.00 分',
      '5.00 分',
      '6.50 分',
      '服务端未定价'
    ]) {
      expect(find.text(label), findsOneWidget);
    }
    expect(tester.widget<TextButton>(find.byType(TextButton).last).onPressed,
        isNull);
  });

  testWidgets('rapid taps submit once until the matching receipt arrives',
      (tester) async {
    await render(tester);
    await tester.tap(find.text('兑换').first);
    await tester.tap(find.text('兑换').first);
    await tester.pumpAndSettle();
    expect(api.posts.single['product_id'], 'free');
    for (final button
        in tester.widgetList<TextButton>(find.byType(TextButton))) {
      expect(button.onPressed, isNull);
    }
    api.redemption.complete({
      'ok': true,
      'status': 'settled',
      'source': 'local-isolated',
      'receipt': {...api.posts.single, 'ledger_id': 12, 'points': 0},
    });
    await tester.pumpAndSettle();
    expect(find.textContaining('本地隔离测试已结算'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('HTTP 200 without a receipt cannot confirm redemption',
      (tester) async {
    await render(tester);
    api.redemption.complete({'ok': true, 'status': 'settled'});
    await tester.tap(find.text('兑换').first);
    await tester.pumpAndSettle();
    expect(find.textContaining('兑换未确认'), findsOneWidget);
    expect(tester.widget<TextButton>(find.byType(TextButton).first).onPressed,
        isNotNull);
    await tester.pump(const Duration(seconds: 3));
  });
}
