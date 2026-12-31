import 'dart:async';
import 'dart:convert';

import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/generated_bridge.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/utils/mumudesk_account_reporter.dart';
import 'package:flutter_test/flutter_test.dart' hide isWindows;

class _Binding extends Fake implements RustdeskImpl {
  final requests = <Map<String, dynamic>>[];
  String token = 'test-account-token';
  String deviceId = 'MuMu01';
  String heartbeatBody = '{}';
  int sysinfoStatus = 200;
  int heartbeatStatus = 200;
  Completer<void>? pendingSysinfo;
  final invitations = <Map<String, dynamic>>[];

  @override
  String mainGetLocalOption({required String key, dynamic hint}) {
    if (key == kOptionEnableFlutterHttpOnRust) return 'Y';
    return key == 'access_token' ? token : '';
  }

  @override
  Future<String> mainGetApiServer({dynamic hint}) async => 'https://example.com';

  @override
  Future<String> mainGetMyId({dynamic hint}) async => deviceId;

  @override
  Future<String> mainGetUuid({dynamic hint}) async => 'dGVzdC11dWlk';

  @override
  Future<String> mainGetVersion({dynamic hint}) async => '1.5.5';

  @override
  int versionToNumber({required String v, dynamic hint}) => 1005005;

  @override
  Future<String> mainGetCommon({required String key, dynamic hint}) async {
    expectSync(key, 'mumudesk-account-sysinfo');
    return '{"hostname":"test-device","os":"Windows"}';
  }

  @override
  Future<void> mainSetCommon(
      {required String key, required String value, dynamic hint}) async {
    if (key == 'mumudesk-web-invitation') {
      invitations.add(jsonDecode(value) as Map<String, dynamic>);
    }
  }

  @override
  Future<void> mainHttpRequest(
      {required String url,
      required String method,
      String? body,
      required String header,
      dynamic hint}) async {
    requests.add({
      'path': Uri.parse(url).path,
      'method': method,
      'headers': jsonDecode(header),
      'body': jsonDecode(body!),
    });
    if (url.endsWith('/sysinfo') && pendingSysinfo != null) {
      await pendingSysinfo!.future;
    }
  }

  @override
  Future<String?> mainGetHttpStatus(
      {required String url, dynamic hint}) async {
    final sysinfo = url.endsWith('/sysinfo');
    return jsonEncode({
      'body': sysinfo ? 'SYSINFO_UPDATED' : heartbeatBody,
      'headers': {},
      'status_code': sysinfo ? sysinfoStatus : heartbeatStatus,
    });
  }
}

void main() {
  late _Binding binding;
  late MuMuDeskAccountReporter reporter;
  var unauthorized = 0;

  setUp(() {
    desktopType = DesktopType.main;
    binding = _Binding();
    platformFFI.setBindingForTesting(binding);
    unauthorized = 0;
    reporter = MuMuDeskAccountReporter(() async {
      unauthorized++;
    });
  });

  tearDown(() {
    reporter.stop();
    desktopType = null;
  });

  testWidgets('reports with Bearer serially and stops on logout', (tester) async {
    binding.pendingSysinfo = Completer<void>();
    reporter.start();
    reporter.start();
    await tester.pump();
    expect(binding.requests, hasLength(1));
    await tester.pump(const Duration(seconds: 30));
    expect(binding.requests, hasLength(1));

    binding.pendingSysinfo!.complete();
    await tester.pump();
    expect(binding.requests.map((request) => request['path']),
        ['/api/sysinfo', '/api/heartbeat']);
    for (final request in binding.requests) {
      expect(request['method'], 'post');
      expect(request['headers']['Authorization'], 'Bearer ${binding.token}');
      expect(request['body']['id'], 'MuMu01');
      expect(request['body']['uuid'], 'dGVzdC11dWlk');
    }
    expect(binding.requests.last['body'].containsKey('conns'), isFalse);
    await tester.pump(const Duration(seconds: 15));
    expect(binding.requests, hasLength(3));
    expect(binding.requests.last['path'], '/api/heartbeat');

    reporter.stop();
    binding.token = '';
    await tester.pump(const Duration(seconds: 30));
    expect(binding.requests, hasLength(3));
  }, skip: !isWindows);

  testWidgets('sysinfo failure does not retry on every heartbeat', (tester) async {
    binding.sysinfoStatus = 503;
    reporter.start();
    await tester.pump();
    await tester.pump(const Duration(seconds: 15));
    await tester.pump(const Duration(seconds: 15));
    expect(
        binding.requests
            .where((request) => request['path'] == '/api/sysinfo'),
        hasLength(1));
    expect(
        binding.requests
            .where((request) => request['path'] == '/api/heartbeat'),
        hasLength(3));
    expect(unauthorized, 0);
    reporter.stop();
  }, skip: !isWindows);

  testWidgets('A renamed ID reports its own system info on the next heartbeat',
      (tester) async {
    binding.sysinfoStatus = 503;
    reporter.start();
    await tester.pump();
    binding.deviceId = 'MuMu02';
    binding.sysinfoStatus = 200;
    await tester.pump(const Duration(seconds: 15));
    await tester.pump(const Duration(seconds: 15));
    final requests = binding.requests.skip(2);
    expect(requests.map((r) => r['path']),
        ['/api/sysinfo', '/api/heartbeat', '/api/heartbeat']);
    expect(requests.every((r) => r['body']['id'] == 'MuMu02'), isTrue);
    reporter.stop();
  }, skip: !isWindows);

  testWidgets('Only a confirmed disabled account stops reporting on 403',
      (tester) async {
    binding.heartbeatStatus = 403;
    binding.heartbeatBody = '<html>Forbidden</html>';
    reporter.start();
    await tester.pump();
    expect(unauthorized, 0);
    binding.heartbeatBody = '{"error":"Account disabled"}';
    await tester.pump(const Duration(seconds: 15));
    expect(unauthorized, 1);
    await tester.pump(const Duration(seconds: 15));
    expect(binding.requests, hasLength(3));
  }, skip: !isWindows);

  testWidgets('delivers each authenticated Web invitation once', (tester) async {
    binding.heartbeatBody = jsonEncode({
      'web_invitation': {
        'session_id': 'web-1',
        'peer_id': 'MuMu01',
        'peer_addr': '198.51.100.20:443',
        'signal_ticket': 'signal-once',
        'relay_ticket': 'relay-once',
        'direct_only': false,
      },
    });
    reporter.start();
    await tester.pump();
    expect(binding.invitations, hasLength(1));
    await tester.pump(const Duration(seconds: 15));
    expect(binding.invitations, hasLength(1));
    expect(binding.invitations.single['session_id'], 'web-1');
    reporter.stop();
  }, skip: !isWindows);

  testWidgets('HTTP 401 stops reports and clears account through its callback',
      (tester) async {
    binding.heartbeatStatus = 401;
    reporter.start();
    await tester.pump();
    expect(unauthorized, 1);
    expect(binding.requests, hasLength(2));
    await tester.pump(const Duration(seconds: 30));
    expect(binding.requests, hasLength(2));
  }, skip: !isWindows);
}
