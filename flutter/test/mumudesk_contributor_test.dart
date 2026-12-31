import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/desktop/mumudesk/mumudesk_contributor.dart';
import 'package:flutter_hbb/generated_bridge.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_test/flutter_test.dart';

class _Binding extends Fake implements RustdeskImpl {
  final requests = <Map<String, dynamic>>[];
  final status = <String, dynamic>{
    'source': 'production',
    'enabled': false,
    'status': 'stopped',
    'effective': false,
    'revision': 3,
    'node_id': 'fixture',
    'device_uuid': 'local-device',
    'upload_limit_mbps': 3,
    'monthly_limit_bytes': 1000,
    'cpu_limit_percent': 20,
  };
  String token = 'local-test-token';
  int readCode = 200;
  int writeCode = 200;

  @override
  String mainGetLocalOption({required String key, dynamic hint}) {
    if (key == kOptionEnableFlutterHttpOnRust) return 'Y';
    if (key == 'access_token') return token;
    return '';
  }

  @override
  Future<String> mainGetUuid({dynamic hint}) async => 'local-device';

  @override
  Future<String> mainGetApiServer({dynamic hint}) async =>
      'https://desk.521015.xyz';

  @override
  Future<void> mainHttpRequest({
    required String url,
    required String method,
    String? body,
    required String header,
    dynamic hint,
  }) async {
    requests.add({
      'method': method,
      'path': Uri.parse(url).path,
      'headers': jsonDecode(header),
      'body': body == null ? null : jsonDecode(body),
    });
  }

  @override
  Future<String?> mainGetHttpStatus({required String url, dynamic hint}) async {
    final method = requests.isEmpty
        ? 'get'
        : (requests.last['method'] as String).toLowerCase();
    return jsonEncode({
      'body': jsonEncode(status),
      'headers': {'content-type': 'application/json; charset=utf-8'},
      'status_code': method == 'get' ? readCode : writeCode,
    });
  }
}

void main() {
  late _Binding api;

  setUp(() {
    api = _Binding();
    platformFFI.setBindingForTesting(api);
  });

  Future<void> render(WidgetTester tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: MuMuContributorCard(),
        ),
      ),
    ));
    await tester.pumpAndSettle();
  }

  Switch switchOf(WidgetTester tester) =>
      tester.widget<Switch>(find.byType(Switch));

  testWidgets('logged-out users see a simple disabled switch', (tester) async {
    api.token = '';
    await render(tester);

    expect(find.text('贡献节点'), findsOneWidget);
    expect(
      find.text('把多余的上网带宽分享给其他用户，可获得积分。只共享带宽，不会访问你的屏幕或文件。'),
      findsOneWidget,
    );
    expect(find.text('登录后即可开启贡献。'), findsOneWidget);
    expect(switchOf(tester).onChanged, isNull);
    expect(find.textContaining('endpoint'), findsNothing);
    expect(find.textContaining('公钥'), findsNothing);
    expect(find.textContaining('自测'), findsNothing);
  });

  testWidgets('enable sends PUT and empty limits use server defaults',
      (tester) async {
    api.status['upload_limit_mbps'] = null;
    api.status['monthly_limit_bytes'] = null;
    api.status['cpu_limit_percent'] = null;
    await render(tester);

    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();

    final put =
        api.requests.singleWhere((request) => request['method'] == 'put');
    expect(put['path'], '/api/contributor/me');
    expect(put['body']['enabled'], isTrue);
    expect(put['body']['upload_limit_mbps'], 0);
    expect(put['body']['monthly_limit_bytes'], 0);
    expect(put['body']['cpu_limit_percent'], 0);
    expect(put['body']['schedule']['timezone'], 'Asia/Shanghai');
  });

  testWidgets('closing an enabled contribution sends stop', (tester) async {
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    api.status.addAll({
      'enabled': true,
      'status': 'online',
      'effective': 'online',
      'last_heartbeat_at': now,
      'online_until': now + 120,
    });
    await render(tester);

    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();

    final stop = api.requests
        .singleWhere((request) => request['path'] == '/api/contributor/stop');
    expect(stop['method'], 'post');
  });

  testWidgets('queued changes expose a transition status', (tester) async {
    api.writeCode = 202;
    await render(tester);

    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();

    expect(find.text('正在开启…'), findsOneWidget);
  });

  testWidgets('offline receipt never appears online', (tester) async {
    api.status.addAll({
      'enabled': true,
      'status': 'offline',
      'effective': 'offline',
    });
    await render(tester);

    expect(find.text('已开启，暂时无法共享，正在自动重试。'), findsOneWidget);
    expect(find.text('已开启，正在共享闲置带宽。'), findsNothing);
    expect(switchOf(tester).value, isTrue);
  });

  testWidgets('refresh failure keeps the last switch state', (tester) async {
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    api.status.addAll({
      'enabled': true,
      'status': 'online',
      'effective': 'online',
      'last_heartbeat_at': now,
      'online_until': now + 120,
    });
    await render(tester);
    expect(switchOf(tester).value, isTrue);

    api.readCode = 503;
    await tester.pump(const Duration(seconds: 30));
    await tester.pumpAndSettle();

    expect(switchOf(tester).value, isTrue);
    expect(find.text('暂时无法连接服务器，请稍后重试。'), findsOneWidget);
  });

  testWidgets('409 refreshes the receipt and keeps the next revision',
      (tester) async {
    await render(tester);
    api.writeCode = 409;
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(api.requests.any((request) => request['method'] == 'put'), isTrue);

    api.writeCode = 200;
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    final puts = api.requests.where((request) => request['method'] == 'put');
    expect(puts.length, 2);
    expect(puts.last['body']['revision'], 3);
  });
}
