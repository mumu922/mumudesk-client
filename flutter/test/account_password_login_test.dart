import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/common/widgets/login.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/desktop/mumudesk/mumudesk_account.dart';
import 'package:flutter_hbb/generated_bridge.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_test/flutter_test.dart';

class _Binding extends Fake implements RustdeskImpl {
  String hidePasswordLogin = '';
  String? authenticatedProvider;
  Future<String?>? loginOptionsResponse;
  final registrationRequests = <Map<String, dynamic>>[];
  String? registrationError;

  @override
  String translate(
          {required String name, required String locale, dynamic hint}) =>
      name.replaceAll('{', '').replaceAll('}', '');

  @override
  String mainGetBuildinOption({required String key, dynamic hint}) =>
      key == kOptionHideAccountPasswordLogin ? hidePasswordLogin : '';

  @override
  String mainGetLocalOption({required String key, dynamic hint}) =>
      key == kOptionEnableFlutterHttpOnRust ? 'Y' : '';

  @override
  String getLocalFlutterOption({required String k, dynamic hint}) => '';

  @override
  bool isDisableAb({dynamic hint}) => false;

  @override
  bool isDisableAccount({dynamic hint}) => false;

  @override
  bool isDisableGroupPanel({dynamic hint}) => false;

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
    if (path.startsWith('/api/client/register')) {
      registrationRequests
          .add({'method': method, 'path': path, 'body': jsonDecode(body!)});
      return;
    }
    expectSync(path, '/api/login-options');
  }

  @override
  Future<String?> mainGetHttpStatus({required String url, dynamic hint}) async {
    if (Uri.parse(url).path.startsWith('/api/client/register')) {
      return jsonEncode({
        'body': jsonEncode(registrationError == null
            ? {'ok': true}
            : {'error': registrationError}),
        'headers': {'content-type': 'application/json; charset=utf-8'},
        'status_code': registrationError == null
            ? (url.endsWith('send_code') ? 200 : 201)
            : 400,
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

  testWidgets('MuMuDesk registers in the client and returns to password login',
      (tester) async {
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
    binding.registrationError = '邀请码无效';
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
