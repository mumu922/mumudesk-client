import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart' hide Dialog;
import 'package:flutter_hbb/common/hbbs/hbbs.dart';
import 'package:flutter_hbb/common/widgets/login.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/desktop/mumudesk/mumudesk_account.dart';
import 'package:flutter_hbb/desktop/mumudesk/mumudesk_account_devices.dart';
import 'package:flutter_hbb/desktop/mumudesk/mumudesk_history.dart';
import 'package:flutter_hbb/desktop/mumudesk/mumudesk_relay_switch.dart';
import 'package:flutter_hbb/desktop/mumudesk/mumudesk_theme.dart';
import 'package:flutter_hbb/desktop/mumudesk/mumudesk_vault_dialog.dart';
import 'package:flutter_hbb/generated_bridge.dart';
import 'package:flutter_hbb/models/ab_model.dart';
import 'package:flutter_hbb/models/model.dart' as model show Display;
import 'package:flutter_hbb/models/mumudesk_password_sync.dart';
import 'package:flutter_hbb/models/peer_model.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/models/user_model.dart';
import 'package:flutter_hbb/utils/mumudesk_credentials.dart';
import 'package:flutter_test/flutter_test.dart' hide isWindows;
import 'package:uuid/uuid.dart';

class _Binding extends Fake implements RustdeskImpl {
  String hidePasswordLogin = '';
  String? authenticatedProvider;
  Future<String?>? loginOptionsResponse;
  final registrationRequests = <Map<String, dynamic>>[];
  (int, String)? registrationError;
  Map<String, dynamic>? addressBook;
  String? bookTag;
  Future<String?>? accountDevices;
  @override
  Future<String> mainGetMyId({dynamic hint}) async => '123456';
  @override
  Future<String> mainLoadRecentPeersForAb({required String filter, dynamic hint}) async =>
      jsonEncode([
        {'id': '123456'},
        {'id': '192.168.1.1'},
        {'id': 'officePC', 'alias': '本地备注'},
        {'id': 'localPC', 'alias': '卧室', 'hash': 'private', 'password': 'private'},
      ]);
  int bookReadStatus = 200;
  String? localAccount;
  int session = 0;
  final peerOptions = <(String, String), String>{};
  final reconnects = <bool>[];
  final history = <Map<String, dynamic>>[];
  List? uploadedHistory;

  @override
  Future<String> mainGetCommon({required String key, dynamic hint}) async =>
      key == 'mumudesk-history' ? jsonEncode(history) : '';

  @override
  Future<void> mainSetCommon(
      {required String key, required String value, dynamic hint}) async {
    if (key == 'mumudesk-history-clear') {
      history.removeWhere((r) => value == 'all' || r['key'] == value);
    }
  }

  @override
  bool isCustomClient({dynamic hint}) => true;

  @override
  bool mainIsInstalled({dynamic hint}) => true;

  @override
  bool mainIsOptionFixed({required String key, dynamic hint}) => false;

  @override
  Future<String> mainGetPeerOption(
          {required String id, required String key, dynamic hint}) async =>
      peerOptions[(id, key)] ?? '';

  @override
  Future<void> mainSetPeerOption(
      {required String id,
      required String key,
      required String value,
      dynamic hint}) async {
    peerOptions[(id, key)] = value;
  }

  @override
  Future<bool> mainGetProxyStatus({dynamic hint}) async => false;

  @override
  String mainGetOptionSync({required String key, dynamic hint}) => '';

  @override
  String? sessionGetCommonSync({
    required UuidValue sessionId,
    required String key,
    required String param,
    dynamic hint,
  }) {
    if (key != 'mumudesk-relay-reconnect') return null;
    reconnects.add(param == 'Y');
    return 'started';
  }

  @override
  Future<void> sessionReconnect(
      {required UuidValue sessionId,
      required bool forceRelay,
      dynamic hint}) async {
    reconnects.add(forceRelay);
  }

  @override
  String mainGetAppNameSync({dynamic hint}) => 'MuMuDesk';

  @override
  String translate(
          {required String name, required String locale, dynamic hint}) =>
      name.replaceAll('{', '').replaceAll('}', '');

  @override
  String mainGetBuildinOption({required String key, dynamic hint}) =>
      key == kOptionHideAccountPasswordLogin ? hidePasswordLogin : '';

  @override
  String mainGetLocalOption({required String key, dynamic hint}) {
    if (localAccount != null) {
      if (key == 'access_token') return 'active/$localAccount/$session';
      if (key == 'user_info') return jsonEncode({'name': localAccount});
    }
    return key == kOptionEnableFlutterHttpOnRust ? 'Y' : '';
  }

  @override
  Future<void> mainSetLocalOption(
      {required String key, required String value, dynamic hint}) async {
    if (key == 'access_token' && value.isEmpty) localAccount = null;
  }

  @override
  Future<void> mainClearAb({dynamic hint}) async {}

  @override
  Future<void> mainSaveAb({required String json, dynamic hint}) async {}

  @override
  Future<void> mainClearGroup({dynamic hint}) async {}

  @override
  String getLocalFlutterOption({required String k, dynamic hint}) => '';

  @override
  bool isDisableAb({dynamic hint}) => false;

  @override
  bool isDisableAccount({dynamic hint}) => false;

  @override
  bool isDisableGroupPanel({dynamic hint}) => false;

  @override
  String mainResolveAvatarUrl({required String avatar, dynamic hint}) => '';

  @override
  Future<void> queryOnlines({required List<String> ids, dynamic hint}) async {}

  @override
  Future<String> mainGetApiServer({dynamic hint}) async =>
      'https://example.com';

  @override
  Future<void> mainHttpRequest(
      {required String url,
      required String method,
      String? body,
      required String header,
      dynamic hint}) async {
    final path = Uri.parse(url).path;
    if (path == '/api/console/connections') {
      expectSync(method, 'post');
      expectSync(jsonDecode(header)['Authorization'], 'Bearer active/$localAccount/$session');
      uploadedHistory = jsonDecode(body!)['records'];
      return;
    }
    if (path == '/api/console/devices') {
      expectSync(method, 'get');
      expectSync(jsonDecode(header)['Authorization'], 'Bearer active/$localAccount/$session');
      return;
    }
    if (path == '/api/ab') {
      if (bookTag != null) {
        expectSync(jsonDecode(header)['If-Match'], bookTag);
        bookTag = '"updated"';
      }
      addressBook = jsonDecode(jsonDecode(body!)['data']);
      return;
    }
    if (path == '/api/ab/get' ||
        path == '/api/ab/personal' ||
        path == '/api/ab/vault/get') return;
    if (path.startsWith('/api/client/register')) {
      expectSync(jsonDecode(header)['Content-Type'], 'application/json');
      registrationRequests
          .add({'method': method, 'path': path, 'body': jsonDecode(body!)});
      return;
    }
    expectSync(path, '/api/login-options');
  }

  @override
  Future<String?> mainGetHttpStatus({required String url, dynamic hint}) async {
    final path = Uri.parse(url).path;
    if (path == '/api/console/connections') {
      return jsonEncode({
        'body': jsonEncode({'records': uploadedHistory}),
        'headers': {},
        'status_code': 200,
      });
    }
    if (path == '/api/console/devices') return await accountDevices;
    if (path == '/api/ab/personal' ||
        (path.endsWith('/get') && bookReadStatus != 200)) {
      return jsonEncode({
        'body': '{}',
        'headers': {},
        'status_code': path == '/api/ab/personal' ? 404 : bookReadStatus,
      });
    }
    if (bookTag != null && (path == '/api/ab/get' || path == '/api/ab')) {
      return jsonEncode({
        'body': jsonEncode(path == '/api/ab'
            ? {'ok': true}
            : addressBook == null ? null : {'data': jsonEncode(addressBook)}),
        'headers': {'content-type': 'application/json', 'etag': bookTag},
        'status_code': 200,
      });
    }
    if (path.startsWith('/api/ab')) {
      return jsonEncode({
        'body': jsonEncode(Uri.parse(url).path == '/api/ab/vault/get'
            ? {'revision': null, 'vault': null}
            : {'data': addressBook}),
        'headers': {'content-type': 'application/json'},
        'status_code': 200,
      });
    }
    if (Uri.parse(url).path.startsWith('/api/client/register')) {
      final sendCode = url.endsWith('/send_code');
      final error = registrationError;
      return jsonEncode({
        'body': jsonEncode({
          if (error != null)
            'error': error.$2
          else ...{
            'ok': true,
            if (sendCode)
              'expires_in': 600
            else
              'user': {
                'id': 1,
                'username': 'test',
                'email': registrationRequests.last['body']['email'],
                'is_admin': false,
                'status': 'active',
                'created_at': 0,
              },
          },
        }),
        'headers': {'content-type': 'application/json; charset=utf-8'},
        'status_code': error?.$1 ?? (sendCode ? 200 : 201),
      });
    }
    return await loginOptionsResponse ??
        jsonEncode(
            {'body': '["oidc/azure"]', 'headers': {}, 'status_code': 200});
  }

  @override
  Future<void> mainAccountAuth(
      {required String op, required bool rememberMe, dynamic hint}) async {
    authenticatedProvider = op;
  }

  @override
  Future<void> mainAccountAuthCancel({dynamic hint}) async {}

  @override
  Future<String> mainAccountAuthResult({dynamic hint}) async => '';
}

void main() {
  final binding = _Binding();

  setUpAll(() async {
    isTest = true;
    platformFFI.setBindingForTesting(binding);
    await initGlobalFFI();
  });

  Future<void> openLogin(WidgetTester tester) async {
    await tester.pumpWidget(MaterialApp(
      navigatorKey: globalKey,
      home: const Scaffold(),
    ));
    loginDialog();
    addTearDown(gFFI.dialogManager.dismissAll);
    await tester.pumpAndSettle();
  }

  test('Windows login rejects incomplete and disabled accounts', () {
    final response = LoginResponse(type: HttpType.kAuthResTypeToken, access_token: 'example');
    expect(() => UserModel.requireActiveAccount(response), throwsA(isA<RequestException>()));
    response.user = UserPayload.fromJson({'name': 'account', 'status': 0});
    expect(() => UserModel.requireActiveAccount(response), throwsA(isA<RequestException>()));
    response.user = UserPayload.fromJson({'name': 'account', 'status': 1});
    expect(UserModel.requireActiveAccount(response).name, 'account');
    response.access_token = '';
    expect(() => UserModel.requireActiveAccount(response), throwsA(isA<RequestException>()));
  });

  test('MuMuDesk syncs only IDs and aliases and keeps remembered hashes local',
      () async {
    binding.localAccount = 'tester';
    gFFI.userModel.userName.value = 'tester';
    addTearDown(() {
      binding.localAccount = null;
      gFFI.userModel.userName.value = '';
    });
    final book = LegacyAb();
    binding.addressBook = {
      'peers': [
        {'id': 'device01', 'alias': '书房', 'hash': 'stale', 'password': 'old'}
      ]
    };
    expect(await book.pullAbImpl(quiet: true), isTrue);
    expect(book.peers.single.password, isEmpty);
    expect(book.peers.single.hash, isEmpty);
    expect(await book.changePersonalHashPassword('device01', 'local'), isTrue);
    expect(await book.pushAb(toastIfSucc: false, toastIfFail: false), isTrue);
    expect(binding.addressBook!['peers'], [
      {'id': 'device01', 'alias': '书房'}
    ]);
    expect(await book.pullAbImpl(quiet: true), isTrue);
    expect(book.peers.single.hash, 'local');
    binding.localAccount = 'second';
    expect(await book.pushAb(toastIfSucc: false, toastIfFail: false), isFalse);
  });

  test('Windows saves connection passwords only for the signed-in account', () {
    final account = const Uuid().v4();
    binding.localAccount = account;
    final device = MuMuDeskCredential.forDevice('device01')!;
    addTearDown(() {
      binding.localAccount = null;
      device.delete();
    });
    final secret = [' 口令', const Uuid().v4(), ' '].join();
    expect(device.save(secret), isTrue);
    expect(MuMuDeskCredential.forDevice('device01')!.read() == secret, isTrue);
    expect(MuMuDeskCredential.forDevice('device02')!.read() == null, isTrue);
    binding.localAccount = const Uuid().v4();
    expect(MuMuDeskCredential.forDevice('device01')!.read() == null, isTrue);
    binding.localAccount = null;
    expect(MuMuDeskCredential.forDevice('device01'), isNull);
    binding.localAccount = account;
    final replacement = const Uuid().v4();
    expect(device.save(replacement), isTrue);
    expect(device.read() == replacement, isTrue);
    expect(device.delete(), isTrue);
    expect(device.read() == null, isTrue);
  }, skip: !isWindows);

  testWidgets('A missing display stays distinct from a static desktop',
      (tester) async {
    final peer = gFFI.ffiModel;
    final pi = peer.pi;
    final monitor = gFFI.qualityMonitorModel;
    final displays = pi.displays.toList();
    final selected = pi.currentDisplay;
    final waiting = peer.waitForFirstImage.value;
    addTearDown(() {
      monitor.clearFrameSample();
      pi.displays.value = displays;
      pi.currentDisplay = selected;
      peer.waitForFirstImage.value = waiting;
    });
    peer.waitForFirstImage.value = false;
    pi.displays.value = [model.Display(), model.Display()];
    pi.currentDisplay = kAllDisplayValue;
    monitor.updateQualityStatus({'speed': '0kB/s', 'fps': '{"0":0}'});
    expect(monitor.currentDecodedFps, '0 —');
    expect(monitor.decodedFpsFor(1), isNull);
    monitor.updateQualityStatus({'speed': '12kB/s', 'fps': '{"0":0,"1":12}'});
    expect(monitor.currentDecodedFps, '0 12');
    pi.displays[1].x += 40;
    expect(monitor.currentDecodedFps, '0 —');
    await tester.pump(const Duration(seconds: 4));
    expect(monitor.currentDecodedFps, isNull);
  }, skip: !isWindows);

  test('Initial sync requires a fresh book even with password sync off',
      () async {
    final previous = desktopType;
    desktopType = DesktopType.main;
    binding.localAccount = 'tester';
    gFFI.userModel.userName.value = 'tester';
    binding.addressBook = {'peers': []};
    addTearDown(() async {
      binding.localAccount = null;
      gFFI.userModel.userName.value = '';
      desktopType = previous;
      await gFFI.abModel.reset();
    });
    final book = gFFI.abModel;
    final first = book.refreshForLogin();
    expect(await book.refreshForLogin(), isFalse);
    expect(await first, isTrue);
    expect(await book.refreshMuMuPasswords(), isFalse);
    binding.addressBook = {'peers': 'missing'};
    expect(await book.refreshForLogin(), isFalse);
  });

  test('An expired book read-back or vault request clears the same login',
      () async {
    addTearDown(() {
      binding.localAccount = null;
      binding.bookReadStatus = 200;
      gFFI.userModel.userName.value = '';
    });
    binding.localAccount = 'tester';
    gFFI.userModel.userName.value = 'tester';
    binding.addressBook = {'peers': []};
    final book = LegacyAb();
    expect(await book.pullAbImpl(quiet: true), isTrue);
    binding.bookReadStatus = 401;
    expect(await book.pushAb(), isFalse);
    expect(gFFI.userModel.isLogin, isFalse);
    expect(binding.localAccount, isNull);

    binding.localAccount = 'second';
    gFFI.userModel.userName.value = 'second';
    await expectLater(
        gFFI.abModel.passwordSync.cloudRevision(),
        throwsA(isA<PasswordSyncError>()
            .having((e) => e.message, 'message', contains('过期'))));
    expect(gFFI.userModel.isLogin, isFalse);
    expect(binding.localAccount, isNull);
  }, skip: !isWindows);

  test('A skipped address book pull does not confirm a password refresh',
      () async {
    expect(await gFFI.abModel.refreshMuMuPasswords(), isFalse);
  });

  testWidgets('A new login invalidates an open vault even for the same account',
      (tester) async {
    binding.localAccount = const Uuid().v4();
    addTearDown(() {
      binding.localAccount = null;
      binding.session = 0;
    });
    await tester.pumpWidget(const MaterialApp(home: MuMuVaultDialog()));
    await tester.pumpAndSettle();
    binding.session++;
    await tester.tap(find.text('开启加密同步'));
    await tester.pumpAndSettle();
    expect(find.text('登录状态已改变，请关闭后重新打开'), findsOneWidget);
  }, skip: !isWindows);

  testWidgets('Account devices exclude this PC and saved IDs and require confirmation',
      (tester) async {
    binding.localAccount = 'tester';
    final peers = gFFI.abModel.peersModel;
    final previous = peers.peers;
    peers.peers = [Peer.fromJson({'id': 'device01', 'alias': '书房电脑'})];
    gFFI.userModel.userName.value = 'tester';
    addTearDown(() {
      peers.peers = previous;
      binding.localAccount = null;
      binding.accountDevices = null;
      gFFI.userModel.userName.value = '';
    });
    binding.accountDevices = Future.value(jsonEncode({
      'status_code': 200,
      'headers': {'content-type': 'application/json'},
      'body': jsonEncode({'devices': [
        {'id': '123456', 'uuid': 'same'},
        {'id': 'device01'},
        {'id': 'device02', 'hostname': '客厅', 'uuid': 'same', 'last_seen': 1234567890},
      ]}),
    }));
    await tester.pumpWidget(MaterialApp(theme: mumuThemeData(),
        home: const Scaffold(body: MuMuDeskAccountPage())));
    await tester.pumpAndSettle();
    expect(find.text('客厅 · device02'), findsOneWidget);
    final add = find.text('加入地址簿');
    await tester.ensureVisible(add);
    await tester.tap(add);
    await tester.pumpAndSettle();
    expect(find.text('device02'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(peers.peers.single.id, 'device01');
    binding.accountDevices = Future.value(null);
    await tester.tap(find.byTooltip('刷新账号设备'));
    await tester.pumpAndSettle();
    expect(find.text('客厅 · device02'), findsNothing);
    expect(find.text('无法获取账号设备，请刷新重试'), findsOneWidget);
    expect(gFFI.userModel.isLogin, isTrue);
  }, skip: !isWindows);

  testWidgets('Saving an account device moves it to the address book',
      (tester) async {
    final previous = desktopType;
    desktopType = DesktopType.main;
    binding.localAccount = 'tester';
    binding.addressBook = null;
    binding.bookTag = '"empty"';
    gFFI.userModel.userName.value = 'tester';
    addTearDown(() async {
      binding.localAccount = null;
      binding.accountDevices = null;
      binding.bookTag = null;
      gFFI.userModel.userName.value = '';
      desktopType = previous;
      await gFFI.abModel.reset();
    });
    binding.accountDevices = Future.value(jsonEncode({
      'status_code': 200,
      'headers': {'content-type': 'application/json'},
      'body': jsonEncode({'devices': [{'id': 'secondPC'}]}),
    }));
    expect(await gFFI.abModel.refreshForLogin(), isTrue);
    await tester.pumpWidget(MaterialApp(theme: mumuThemeData(),
        home: const Scaffold(body: MuMuDeskAccountPage())));
    await tester.pumpAndSettle();
    final add = find.text('加入地址簿');
    await tester.ensureVisible(add);
    await tester.tap(add);
    await tester.pumpAndSettle();
    expect(binding.addressBook, isNull);
    await tester.tap(find.text('保存设备'));
    await tester.pumpAndSettle();
    expect(binding.addressBook?['peers'], [{'id': 'secondPC', 'alias': ''}]);
    expect(add, findsNothing);
    expect(find.text('地址簿 1 台'), findsOneWidget);
    expect(await gFFI.abModel.refreshForLogin(), isTrue);
    expect(gFFI.abModel.currentAbPeers.single.id, 'secondPC');
  }, skip: !isWindows);

  testWidgets('Batch sync merges selected IDs with the fresh cloud book',
      (tester) async {
    final previous = desktopType;
    desktopType = DesktopType.main;
    binding.localAccount = 'tester';
    binding.bookTag = '"before"';
    binding.addressBook = {'peers': [{'id': 'officePC', 'alias': '原备注'}]};
    binding.accountDevices = Future.value(jsonEncode({
      'status_code': 200,
      'headers': {'content-type': 'application/json'},
      'body': jsonEncode({'devices': [{'id': 'secondPC', 'hostname': '客厅'}]}),
    }));
    gFFI.userModel.userName.value = 'tester';
    addTearDown(() async {
      binding.localAccount = null;
      binding.accountDevices = null;
      binding.addressBook = null;
      binding.bookTag = null;
      gFFI.userModel.userName.value = '';
      desktopType = previous;
      await gFFI.abModel.reset();
    });
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: MuMuAccountDevices(onAdd: (_) {})),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('同步设备'));
    await tester.pumpAndSettle();
    expect(find.text('同步 1 台'), findsOneWidget);
    expect(find.byType(CheckboxListTile), findsNWidgets(2));
    expect(binding.bookTag, '"before"');
    await tester.tap(find.text('本机最近连接'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('同步 2 台'));
    await tester.pumpAndSettle();
    expect(binding.addressBook?['peers'], [
      {'id': 'officePC', 'alias': '原备注'},
      {'id': 'secondPC', 'alias': '客厅'},
      {'id': 'localPC', 'alias': '卧室'},
    ]);
    expect(gFFI.abModel.peersModel.peers.map((p) => p.id),
        ['officePC', 'secondPC', 'localPC']);
    expect(find.text('加入地址簿'), findsNothing);
  }, skip: !isWindows);

  testWidgets('A late device response stays with the previous account',
      (tester) async {
    final delayed = Completer<String?>();
    binding.localAccount = 'first';
    binding.accountDevices = delayed.future;
    gFFI.userModel.userName.value = 'first';
    addTearDown(() {
      binding.localAccount = null;
      binding.accountDevices = null;
      gFFI.userModel.userName.value = '';
    });
    String response(String id) => jsonEncode({
          'status_code': 200,
          'headers': {'content-type': 'application/json'},
          'body': jsonEncode({'devices': [{'id': id}]}),
        });
    await tester.pumpWidget(MaterialApp(theme: mumuThemeData(),
        home: const Scaffold(body: MuMuDeskAccountPage())));
    await tester.pumpAndSettle();
    expect(find.text('正在读取设备…'), findsOneWidget);
    binding.localAccount = 'second';
    binding.accountDevices = Future.value(response('secondPC'));
    gFFI.userModel.userName.value = 'second';
    await tester.pump();
    delayed.complete(response('firstPC'));
    await tester.pumpAndSettle();
    expect(find.text('secondPC'), findsOneWidget);
    expect(find.text('firstPC'), findsNothing);
    expect(find.text('上次上报 未知'), findsOneWidget);
  }, skip: !isWindows);

  for (final editing in [false, true]) {
    testWidgets('${editing ? 'Edit' : 'Add'} device fits at 720×500 and 130%',
        (tester) async {
      tester.view.physicalSize = const Size(720, 500);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final peers = gFFI.abModel.peersModel;
      final previous = peers.peers;
      peers.peers = [Peer.fromJson({'id': 'device01', 'alias': '书房电脑'})];
      gFFI.userModel.userName.value = 'tester';
      addTearDown(() {
        peers.peers = previous;
        gFFI.userModel.userName.value = '';
      });

      await tester.pumpWidget(MaterialApp(
        theme: mumuThemeData(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(1.3)),
          child: child!,
        ),
        home: const Scaffold(body: MuMuDeskAccountPage()),
      ));
      if (editing) {
        final menu = find.byTooltip('设备操作');
        await tester.ensureVisible(menu);
        await tester.tap(menu);
        await tester.pumpAndSettle();
      }
      final open = find.text(editing ? '编辑设备' : '添加设备');
      await tester.ensureVisible(open);
      await tester.tap(open);
      await tester.pumpAndSettle();

      final dialog = find.byType(Dialog);
      final fields =
          find.descendant(of: dialog, matching: find.byType(TextField));
      expect(fields, findsNWidgets(3));
      expect(tester.widget<TextField>(fields.first).readOnly, editing);
      expect(tester.widget<TextField>(fields.last).obscureText, isTrue);
      final editable = find.descendant(
          of: fields.at(editing ? 1 : 0), matching: find.byType(EditableText));
      expect(tester.widget<EditableText>(editable).focusNode.hasFocus, isTrue);
      expect(fields.last.hitTestable(), findsOneWidget);
      expect(find.text('保存设备').hitTestable(), findsOneWidget);
      if (!editing) {
        await tester.tap(find.text('保存设备'));
        await tester.pumpAndSettle();
        final error = find.text('请输入 6–16 位数字 ID，或以字母开头的自定义 ID');
        await tester.ensureVisible(error);
        await tester.pumpAndSettle();
        expect(error.hitTestable(), findsOneWidget);
        expect(find.text('保存设备').hitTestable(), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(dialog, findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('Account cards share a row at desktop width and stack at minimum width',
      (tester) async {
    tester.view.physicalSize = const Size(1040, 716);
    tester.view.devicePixelRatio = 1;
    gFFI.userModel.userName.value = 'tester';
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(() => gFFI.userModel.userName.value = '');
    await tester.pumpWidget(MaterialApp(
      theme: mumuThemeData(),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: const TextScaler.linear(1.3)),
        child: child!,
      ),
      home: const Scaffold(body: MuMuDeskAccountPage()),
    ));
    final points = find.text('贡献与积分');
    final invite = find.text('邀请码与奖励');
    expect(tester.getTopLeft(points).dy, tester.getTopLeft(invite).dy);
    tester.view.physicalSize = const Size(720, 500);
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(invite).dy, greaterThan(tester.getTopLeft(points).dy));
    expect(find.text('本机地址簿'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('history filters by route and confirms clearing even when filtered',
      (tester) async {
    tester.view.physicalSize = const Size(720, 500);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    binding.history.addAll([
      for (final incoming in [false, true])
        {
          'key': 'entry-$incoming',
          'peer': incoming ? 'deviceA' : 'deviceB',
          'kind': incoming ? 'file' : 'desktop',
          'incoming': incoming,
          'direct': incoming ? null : false,
          'started': 1700000000000,
          'seconds': incoming ? null : 64,
        }
    ]);
    addTearDown(binding.history.clear);
    await tester.pumpWidget(MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: const TextScaler.linear(1.3)),
        child: child!,
      ),
      home: const Scaffold(),
    ));
    showMuMuHistory(tester.element(find.byType(Scaffold)));
    await tester.pumpAndSettle();
    expect(find.textContaining('被控授权 · 文件传输'), findsOneWidget);
    expect(find.textContaining('1 分 4 秒'), findsOneWidget);
    expect(find.text('线路未知'), findsOneWidget);
    expect(find.text('未记录结束时间'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '中转');
    await tester.pumpAndSettle();
    expect(find.text('deviceB'), findsOneWidget);
    expect(find.text('deviceA'), findsNothing);
    expect(find.text('匹配 1 / 2 条'), findsOneWidget);
    await tester.tap(find.byTooltip('清空全部记录'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(binding.history, hasLength(2));
    await tester.tap(find.byTooltip('清空全部记录'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('确认删除'));
    await tester.pumpAndSettle();
    expect(binding.history, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('history import requires confirmation and excludes live sessions and addresses',
      (tester) async {
    if (!isWindows) return;
    binding.localAccount = 'tester';
    addTearDown(() {
      binding.localAccount = null;
      binding.history.clear();
      binding.uploadedHistory = null;
    });
    for (final id in ['deviceABC', '192.168.1.2', 'livePeer']) {
      binding.history.add({
        'key': '0001700000000000-${const Uuid().v4().replaceAll('-', '')}',
        'peer': id, 'kind': 'desktop', 'incoming': false, 'direct': null,
        'started': 1700000000000, 'seconds': id == 'livePeer' ? null : 64,
      });
    }
    await tester.pumpWidget(const MaterialApp(home: Scaffold()));
    showMuMuHistory(tester.element(find.byType(Scaffold)));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.cloud_upload_outlined));
    await tester.pumpAndSettle();
    expect(binding.uploadedHistory, isNull);
    await tester.tap(find.text('上传一次'));
    await tester.pumpAndSettle();
    expect(binding.uploadedHistory!.map((e) => e['tail']), ['eABC', '']);
    expect(jsonEncode(binding.uploadedHistory), isNot(matches(r'deviceABC|192\.168|livePeer')));
  });

  testWidgets('MuMuDesk only switches relay and reconnects after confirmation',
      (tester) async {
    const device = 'device01';
    const option = (device, kOptionForceAlwaysRelay);
    const otherDevice = ('device02', kOptionForceAlwaysRelay);
    binding.peerOptions[option] = 'Y';
    binding.peerOptions[otherDevice] = 'Y';
    addTearDown(binding.peerOptions.clear);
    addTearDown(binding.reconnects.clear);
    addTearDown(gFFI.dialogManager.dismissAll);
    await tester.pumpWidget(MaterialApp(
      navigatorKey: globalKey,
      home: Scaffold(
        body: PopupMenuButton<String>(
          itemBuilder: (_) => [MuMuRelaySwitch(device, session: gFFI)],
          child: const Text('控制操作'),
        ),
      ),
    ));

    Future<void> requestSwitch(bool active, List<bool> reconnects) async {
      await tester.tap(find.text('控制操作'));
      await tester.pumpAndSettle();
      expect(tester.widget<Switch>(find.byType(Switch)).value, active);
      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();
      expect(find.text('切换转发通道'), findsOneWidget);
      expect(binding.peerOptions, {option: active ? 'Y' : 'N', otherDevice: 'Y'});
      expect(binding.reconnects, reconnects);
    }

    await requestSwitch(true, []);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    await requestSwitch(true, []);
    await tester.tap(find.text('切换并重连'));
    await tester.pump();
    expect(binding.peerOptions, {option: 'N', otherDevice: 'Y'});
    expect(binding.reconnects, [false]);
    gFFI.dialogManager.dismissAll();
    await tester.pumpAndSettle();
    await requestSwitch(false, [false]);
    await tester.tap(find.text('切换并重连'));
    await tester.pump();
    expect(binding.peerOptions, {option: 'Y', otherDevice: 'Y'});
    expect(binding.reconnects, [false, true]);
    gFFI.dialogManager.dismissAll();
    await tester.pumpAndSettle();
  });

  testWidgets('MuMuDesk registers in the client and returns to password login',
      (tester) async {
    binding.registrationRequests.clear();
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(body: MuMuDeskAccountPage()),
    ));
    expect(find.text('账号中心'), findsNothing);
    await tester.tap(find.text('注册'));
    await tester.pumpAndSettle();
    final fields = find.byType(TextField);
    expect(fields, findsNWidgets(4));
    await tester.enterText(fields.first, 'person@notqq.com');
    await tester.tap(find.text('发送验证码'));
    await tester.pump();
    expect(find.text('仅支持 Gmail 和 QQ 邮箱'), findsOneWidget);
    expect(binding.registrationRequests, isEmpty);
    await tester.enterText(fields.first, ' Test@QQ.COM ');
    await tester.tap(find.text('发送验证码'));
    await tester.pumpAndSettle();
    expect(binding.registrationRequests.single, {
      'method': 'post',
      'path': '/api/client/register/send_code',
      'body': {'email': 'test@qq.com'},
    });
    await tester.enterText(fields.at(1), '012345');
    final password = 'p' * 10;
    await tester.enterText(fields.at(2), password);
    await tester.enterText(fields.at(3), ' Invite ');
    binding.registrationError = (400, '邀请码无效');
    await tester.tap(find.text('注册账号'));
    await tester.pumpAndSettle();
    expect(find.text('邀请码无效'), findsOneWidget);
    expect(binding.registrationRequests.last, {
      'method': 'post',
      'path': '/api/client/register',
      'body': {
        'email': 'test@qq.com',
        'code': '012345',
        'password': password,
        'invite_code': 'Invite'
      },
    });
    binding.registrationError = null;
    await tester.enterText(fields.at(3), 'Another');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(binding.registrationRequests, hasLength(3));
    expect(fields, findsNWidgets(2));
    expect(
        tester.widget<TextField>(fields.first).controller!.text, 'test@qq.com');
    expect(tester.widget<TextField>(fields.last).controller!.text, isEmpty);
    expect(find.text('注册成功，请使用新密码登录'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('MuMuDesk displays email-code and registration errors in place',
      (tester) async {
    binding.registrationRequests.clear();
    addTearDown(() => binding.registrationError = null);
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(body: MuMuDeskAccountPage()),
    ));
    await tester.tap(find.text('注册'));
    await tester.pumpAndSettle();
    final fields = find.byType(TextField);
    await tester.enterText(fields.first, ' Test@GMAIL.COM ');
    for (final failure in const [
      (400, '邮箱参数错误'),
      (409, '该邮箱已被注册'),
      (429, '验证码发送过于频繁'),
      (503, '邮件发送失败'),
    ]) {
      binding.registrationError = failure;
      await tester.tap(find.text('发送验证码'));
      await tester.pumpAndSettle();
      expect(find.text(failure.$2), findsOneWidget);
      expect(binding.registrationRequests.last['body'],
          {'email': 'test@gmail.com'});
    }
    binding.registrationError = null;
    await tester.tap(find.text('发送验证码'));
    await tester.pumpAndSettle();
    expect(find.text('验证码已发送，请查收邮件'), findsOneWidget);
    await tester.enterText(fields.at(1), '012345');
    await tester.enterText(fields.at(2), 'p' * 8);
    await tester.enterText(fields.at(3), 'Invite');
    for (final failure in const [(400, '验证码错误'), (409, '用户名或邮箱已占用')]) {
      binding.registrationError = failure;
      await tester.tap(find.text('注册账号'));
      await tester.pumpAndSettle();
      expect(find.text(failure.$2), findsOneWidget);
      expect(fields, findsNWidgets(4));
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final option in ['', 'N', 'Y']) {
    testWidgets('account password visibility with option "$option"',
        (tester) async {
      binding.hidePasswordLogin = option;
      binding.authenticatedProvider = null;
      await openLogin(tester);
      final hidden = option == 'Y';
      expect(find.byType(TextField), hidden ? findsNothing : findsNWidgets(2));
      expect(find.widgetWithText(ElevatedButton, 'Login'),
          hidden ? findsNothing : findsOneWidget);
      expect(find.text('or'), hidden ? findsNothing : findsOneWidget);
      expect(find.text('Continue with Microsoft'), findsOneWidget);
      final dialog =
          tester.widget<CustomAlertDialog>(find.byType(CustomAlertDialog));
      expect(dialog.onSubmit, hidden ? isNull : isNotNull);
      await tester.tap(find.text('Continue with Microsoft'));
      await tester.pump();
      expect(binding.authenticatedProvider, 'azure');
      gFFI.dialogManager.dismissAll();
      await tester.pumpAndSettle();
    });
  }

  testWidgets('OIDC-only login shows loading before an empty provider response',
      (tester) async {
    binding.hidePasswordLogin = 'Y';
    final response = Completer<String?>();
    binding.loginOptionsResponse = response.future;
    addTearDown(() async {
      binding.loginOptionsResponse = null;
      gFFI.dialogManager.dismissAll();
      await tester.pumpAndSettle();
    });
    await tester.pumpWidget(MaterialApp(
      navigatorKey: globalKey,
      home: const Scaffold(),
    ));
    loginDialog();
    final unavailable = find.text('username-login-disabled-oidc-unavailable');

    // Render the first frame before the zero-delay fetch timer runs.
    await tester.pump();
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(unavailable, findsNothing);

    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(unavailable, findsNothing);

    response.complete(
        jsonEncode({'body': '[]', 'headers': {}, 'status_code': 200}));
    await tester.pumpAndSettle();
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(unavailable, findsOneWidget);
    expect(find.text('Retry'), findsNothing);
  });
}
