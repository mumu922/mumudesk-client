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
    'active_users': 9,
  };
  String token = 'local-test-token';
  int writeCode = 200;

  @override
  String mainGetLocalOption({required String key, dynamic hint}) {
    if (key == kOptionEnableFlutterHttpOnRust) return 'Y';
    if (key == 'access_token') return token;
    if (key.startsWith('mumudesk-contributor-')) return 'old-account';
    return '';
  }

  @override
  Future<String> mainGetUuid({dynamic hint}) async => 'local-device';

  @override
  Future<String> mainGetApiServer({dynamic hint}) async =>
      'https://desk.521015.xyz';

  @override
  Future<void> mainHttpRequest(
      {required String url,
      required String method,
      String? body,
      required String header,
      dynamic hint}) async {
    requests.add({
      'method': method,
      'path': Uri.parse(url).path,
      'headers': jsonDecode(header),
      'body': body == null ? null : jsonDecode(body),
    });
  }

  @override
  Future<String?> mainGetHttpStatus({required String url, dynamic hint}) async {
    final code = requests.last['method'] == 'get' ? 200 : writeCode;
    return jsonEncode({
      'body': jsonEncode(status),
      'headers': {'content-type': 'application/json; charset=utf-8'},
      'status_code': code,
    });
  }
}

void main() {
  late _Binding api;
  setUp(() {
    api = _Binding();
    platformFFI.setBindingForTesting(api);
  });

  Future<void> render(WidgetTester tester,
      {Future<int?> Function(String)? readActiveCount}) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: MuMuContributorCard(readActiveCount: readActiveCount),
        ),
      ),
    ));
    await tester.pumpAndSettle();
  }

  Future<void> refresh(WidgetTester tester) async {
    await tester.tap(find.byTooltip('刷新贡献状态'));
    await tester.pumpAndSettle();
  }

  testWidgets(
      'unregistered, expired or untrusted nodes cannot claim a live relay',
      (tester) async {
    await render(tester);
    expect(find.text('已停止（服务端已确认）'), findsOneWidget);
    expect(tester.widget<Switch>(find.byType(Switch)).onChanged, isNull);
    expect(find.text('old-account'), findsNothing);
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    api.status.addAll({
      'enabled': true,
      'effective': true,
      'status': 'online',
      'last_heartbeat_at': now - 121,
      'online_until': now - 1,
    });
    await tester.pump(const Duration(seconds: 30));
    await tester.pumpAndSettle();
    expect(find.text('离线（心跳已过期）'), findsOneWidget);
    expect(api.requests.every((r) => r['method'] == 'get'), isTrue);
    api.status['source'] = 'local-isolated';
    await refresh(tester);
    expect(find.text('状态未知'), findsOneWidget);
    expect(find.text('当前使用人数：未知'), findsOneWidget);
    expect(tester.widget<Switch>(find.byType(Switch)).onChanged, isNull);
  });

  testWidgets('heartbeat sends measured count only, logout clears the node',
      (tester) async {
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    api.status.addAll({
      'enabled': true,
      'effective': true,
      'status': 'online',
      'last_heartbeat_at': now,
      'online_until': now + 120,
    });
    int? count;
    await render(tester,
        readActiveCount: (id) async => id == 'fixture' ? count : null);
    expect(find.text('在线（服务端已确认）'), findsOneWidget);
    await tester.pump(const Duration(seconds: 30));
    await tester.pumpAndSettle();
    expect(api.requests.every((r) => r['method'] == 'get'), isTrue);
    count = 2;
    await tester.pump(const Duration(seconds: 30));
    await tester.pumpAndSettle();
    final post = api.requests.singleWhere((r) => r['method'] == 'post');
    expect(post['path'], '/api/contributor/heartbeat');
    expect(post['headers']['Authorization'], 'Bearer local-test-token');
    expect(post['body']['active_count'], 2);
    api.token = '';
    await refresh(tester);
    expect(find.text('当前使用人数：未知'), findsOneWidget);
    expect(find.text('在线（服务端已确认）'), findsNothing);
  });

  testWidgets(
      '409 keeps the draft, queued changes require confirmation and stop ignores drafts',
      (tester) async {
    api.status.addAll({
      'endpoint': 'example.invalid:21117',
      'public_key': 'key',
      'region': 'test'
    });
    await render(tester);
    final toggle = find.byType(Switch);
    final upload = find.byType(TextField).first;
    await tester.enterText(upload, '7');
    api.writeCode = 409;
    api.status['revision'] = 8;
    await tester.pump(const Duration(seconds: 30));
    await tester.pumpAndSettle();
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(find.textContaining('保留草稿'), findsOneWidget);
    expect(find.text('7'), findsOneWidget);
    expect(
        api.requests.singleWhere((r) => r['method'] == 'put')['body']
            ['revision'],
        3);
    api.writeCode = 202;
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(api.requests.last['body']['revision'], 8);
    expect(api.requests.last['body']['upload_limit_mbps'], 7);
    expect(api.requests.last['body']['public_key'], 'key');
    expect(tester.widget<Switch>(toggle).value, isFalse);
    expect(find.textContaining('等待服务端确认'), findsOneWidget);
    api.status.addAll({'enabled': true, 'status': 'starting'});
    await refresh(tester);
    await tester.enterText(upload, 'invalid');
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(api.requests.last['path'], '/api/contributor/stop');
    expect(api.requests.last['method'], 'post');
    expect(find.textContaining('等待摘除回执'), findsOneWidget);
    expect(find.text('已停止（服务端已确认）'), findsNothing);
    api.writeCode = 200;
    api.status.addAll({'enabled': false, 'status': 'stopped'});
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(find.text('已停止（服务端已确认）'), findsOneWidget);
  });
}
