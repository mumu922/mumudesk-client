import 'dart:async';
import 'dart:convert';

import 'package:bot_toast/bot_toast.dart';
import 'package:flutter/material.dart';
import 'package:flutter_hbb/common/hbbs/hbbs.dart';
import 'package:get/get.dart';

import '../common.dart';
import '../utils/http_service.dart' as http;
import '../utils/mumudesk_account_reporter.dart';
import '../utils/mumudesk_api.dart';
import 'model.dart';
import 'platform_model.dart';

bool refreshingUser = false;

class UserModel {
  late final _accountReporter =
      MuMuDeskAccountReporter(() => reset(resetOther: true));

  void startAccountReporting() => _accountReporter.start();

  final RxString userName = ''.obs;
  final RxString displayName = ''.obs;
  final RxString avatar = ''.obs;
  final RxString email = ''.obs;
  final RxBool isAdmin = false.obs;
  final RxString networkError = ''.obs;
  // True when networkError carries a server-reported error rather than a
  // connectivity failure; netWorkErrorWidget hides the network tip then.
  final RxBool networkErrorFromServer = false.obs;
  bool get isLogin => userName.isNotEmpty;
  bool get _windowsAccount => isWindows && appName == 'MuMuDesk';
  String get displayNameOrUserName =>
      displayName.value.trim().isEmpty ? userName.value : displayName.value;
  String get accountLabelWithHandle {
    final username = userName.value.trim();
    if (username.isEmpty) {
      return '';
    }
    final preferred = displayName.value.trim();
    if (preferred.isEmpty || preferred == username) {
      return username;
    }
    return '$preferred (@$username)';
  }

  WeakReference<FFI> parent;

  UserModel(this.parent) {
    userName.listen((p0) {
      // When user name becomes empty, show login button
      // When user name becomes non-empty:
      //  For _updateLocalUserInfo, network error will be set later
      //  For login success, should clear network error
      networkError.value = '';
    });
  }

  Future<void> refreshCurrentUser() async {
    if (bind.isDisableAccount()) return;
    networkError.value = '';
    networkErrorFromServer.value = false;
    final token = bind.mainGetLocalOption(key: 'access_token');
    if (token == '') {
      _accountReporter.stop();
      if (_windowsAccount && isLogin) {
        await reset(resetOther: true);
        return;
      }
      await updateOtherModels();
      return;
    }
    _updateLocalUserInfo();
    final url = await bind.mainGetApiServer();
    final body = {
      'id': await bind.mainGetMyId(),
      'uuid': await bind.mainGetUuid()
    };
    if (refreshingUser) return;
    try {
      refreshingUser = true;
      final http.Response response;
      try {
        response = await http.post(Uri.parse('$url/api/currentUser'),
            headers: {
              'Content-Type': 'application/json',
              'Authorization': 'Bearer $token'
            },
            body: json.encode(body));
      } catch (e) {
        if (_windowsAccount && bind.mainGetLocalOption(key: 'access_token') != token) return;
        networkError.value = e.toString();
        rethrow;
      }
      refreshingUser = false;
      if (bind.mainGetLocalOption(key: 'access_token') != token) return;
      final status = response.statusCode;
      if (_windowsAccount
          ? muMuSessionError(status, response.bodyBytes) != null
          : status == 401 || status == 400) {
        await reset(resetOther: _windowsAccount || status == 401);
        return;
      }
      if (status != 200) throw RequestException(status, '账号信息获取失败');
      final data = json.decode(decode_http_response(response));
      final error = data['error'];
      if (error != null) {
        // The only failure known to come from the server itself, so the
        // check-your-network tip does not apply. Flag before the message is
        // set in the catch below so rebuilds read a consistent pair.
        networkErrorFromServer.value = true;
        throw error;
      }

      final user = UserPayload.fromJson(data);
      if (_windowsAccount) {
        if (user.status != UserStatus.kNormal) {
          await reset(resetOther: true);
          return;
        }
        if (user.name.trim().isEmpty) throw RequestException(200, '账号信息不完整');
      }
      _parseAndUpdateUser(user);
      if (bind.mainGetLocalOption(key: 'access_token') == token) {
        startAccountReporting();
      }
    } catch (e) {
      debugPrint('Failed to refreshCurrentUser: $e');
      // Surface failures in the address book / group tabs, which offer a
      // retry. Anything not flagged above -- transport errors, non-JSON or
      // unexpected-schema bodies (e.g. a filter's block page) -- keeps the
      // check-your-network tip.
      if (networkError.value.isEmpty) {
        networkError.value = e.toString();
      }
    } finally {
      refreshingUser = false;
      if (!_windowsAccount || bind.mainGetLocalOption(key: 'access_token') == token) {
        await updateOtherModels();
      }
    }
  }

  static Map<String, dynamic>? getLocalUserInfo() {
    final userInfo = bind.mainGetLocalOption(key: 'user_info');
    if (userInfo == '') {
      return null;
    }
    try {
      return json.decode(userInfo);
    } catch (_) {
      debugPrint('Failed to get local user info');
    }
    return null;
  }

  _updateLocalUserInfo() {
    final userInfo = getLocalUserInfo();
    if (userInfo != null) {
      userName.value = (userInfo['name'] ?? '').toString();
      displayName.value = (userInfo['display_name'] ?? '').toString();
      avatar.value = (userInfo['avatar'] ?? '').toString();
      email.value = (userInfo['email'] ?? '').toString();
    }
  }

  Future<void> reset({bool resetOther = false}) async {
    _accountReporter.stop();
    await bind.mainSetLocalOption(key: 'access_token', value: '');
    await bind.mainSetLocalOption(key: 'user_info', value: '');
    if (resetOther) {
      await gFFI.abModel.reset();
      await gFFI.groupModel.reset();
    }
    userName.value = '';
    displayName.value = '';
    avatar.value = '';
    email.value = '';
    isAdmin.value = false;
  }

  void _publishUser(UserPayload user) {
    displayName.value = user.displayName;
    avatar.value = user.avatar;
    email.value = user.email;
    isAdmin.value = user.isAdmin;
    userName.value = user.name;
  }

  static UserPayload requireActiveAccount(LoginResponse response) {
    final token = response.access_token;
    final user = response.user;
    if (response.type != HttpType.kAuthResTypeToken ||
        token == null || token.trim().isEmpty || token.trim() != token ||
        user == null || user.name.trim().isEmpty) {
      throw RequestException(0, '服务器未返回完整的账号和登录凭据');
    }
    if (user.status != UserStatus.kNormal) {
      throw RequestException(0, '账号未启用或尚未完成验证');
    }
    return user;
  }

  Future<void> acceptWindowsLogin(LoginResponse response, {required bool remember}) async {
    final user = requireActiveAccount(response);
    final token = response.access_token!;
    final info = jsonEncode(user);
    if (bind.mainGetLocalOption(key: 'access_token').isNotEmpty) {
      throw RequestException(0, '当前登录已变化，请刷新账号信息');
    }
    await bind.mainSetCommon(key: 'mumudesk-account-session', value: jsonEncode({
      'token': token,
      'user': info,
      'remember': remember,
    }));
    final temporary = bind.mainGetLocalOption(key: 'mumudesk-temporary-login') == 'Y';
    if (bind.mainGetLocalOption(key: 'access_token') != token ||
        bind.mainGetLocalOption(key: 'user_info') != info ||
        temporary == remember) {
      throw RequestException(0, '未能确认本机登录状态，请检查配置目录或重试');
    }
    networkError.value = '';
    networkErrorFromServer.value = false;
    _publishUser(user);
  }

  _parseAndUpdateUser(UserPayload user) {
    _publishUser(user);
    bind.mainSetLocalOption(key: 'user_info', value: jsonEncode(user));
    if (isWeb) {
      // ugly here, tmp solution
      bind.mainSetLocalOption(key: 'verifier', value: user.verifier ?? '');
    }
  }

  // update ab and group status
  static Future<bool> updateOtherModels() async {
    final book = gFFI.abModel;
    final pulled = book.refreshForLogin();
    await Future.wait<void>([pulled, gFFI.groupModel.pull()]);
    if (isWindows && appName == 'MuMuDesk') return pulled;
    return book.abPullError.value.isEmpty;
  }

  Future<void> logOut({String? apiServer}) async {
    _accountReporter.stop();
    final tag = gFFI.dialogManager.showLoading(translate('Waiting'));
    final authHeaders = getHttpHeaders();
    try {
      final url = apiServer ?? await bind.mainGetApiServer();
      authHeaders['Content-Type'] = "application/json";
      await http
          .post(Uri.parse('$url/api/logout'),
              body: jsonEncode({
                'id': await bind.mainGetMyId(),
                'uuid': await bind.mainGetUuid(),
              }),
              headers: authHeaders)
          .timeout(Duration(seconds: 2));
    } catch (e) {
      debugPrint("request /api/logout failed: err=$e");
    } finally {
      if (!_windowsAccount ||
          authHeaders['Authorization'] == getHttpHeaders()['Authorization']) {
        await reset(resetOther: true);
      }
      gFFI.dialogManager.dismissByTag(tag);
    }
  }

  /// throw [RequestException]
  Future<LoginResponse> login(LoginRequest loginRequest, {bool deferAccountUpdate = false}) async {
    final url = await bind.mainGetApiServer();
    if (_windowsAccount) {
      final server = Uri.parse(url);
      if (server.scheme != 'https' &&
          !(server.scheme == 'http' && server.host == '127.0.0.1')) {
        throw RequestException(0, '登录需要 HTTPS 连接');
      }
    }
    final resp = await http.post(Uri.parse('$url/api/login'),
        body: jsonEncode(loginRequest.toJson()));

    final Map<String, dynamic> body;
    try {
      body = jsonDecode(decode_http_response(resp));
    } catch (e) {
      debugPrint("login: jsonDecode resp body failed: ${e.toString()}");
      if (resp.statusCode != 200) {
        BotToast.showText(
            contentColor: Colors.red, text: 'HTTP ${resp.statusCode}');
      }
      rethrow;
    }
    if (resp.statusCode != 200) {
      throw RequestException(resp.statusCode, body['error'] ?? '');
    }
    if (body['error'] != null) {
      throw RequestException(0, body['error']);
    }

    if (deferAccountUpdate) return LoginResponse.fromJson(body);
    return getLoginResponseFromAuthBody(body);
  }

  LoginResponse getLoginResponseFromAuthBody(Map<String, dynamic> body) {
    final LoginResponse loginResponse;
    try {
      loginResponse = LoginResponse.fromJson(body);
    } catch (e) {
      debugPrint("login: jsonDecode LoginResponse failed: ${e.toString()}");
      rethrow;
    }

    final isLogInDone = loginResponse.type == HttpType.kAuthResTypeToken &&
        loginResponse.access_token != null;
    if (isLogInDone && loginResponse.user != null) {
      _parseAndUpdateUser(loginResponse.user!);
    }

    return loginResponse;
  }

  /// Throws on network failures, non-success responses, and invalid response
  /// data. Returns an empty list when no API server is configured or a
  /// successful response contains no third-party login options.
  static Future<List<dynamic>> queryOidcLoginOptions() async {
    final url = await bind.mainGetApiServer();
    if (url.trim().isEmpty) return [];
    final resp = await http.post(Uri.parse('$url/api/login-options'),
        body: '{}');
    const successStatusCodeStart = 200;
    const successStatusCodeEnd = 300;
    if (resp.statusCode < successStatusCodeStart ||
        resp.statusCode >= successStatusCodeEnd) {
      throw RequestException(
          resp.statusCode, resp.reasonPhrase ?? 'Request failed');
    }
    final List<String> ops = [];
    for (final item in jsonDecode(resp.body)) {
      ops.add(item as String);
    }
    for (final item in ops) {
      if (item.startsWith('common-oidc/')) {
        return jsonDecode(item.substring('common-oidc/'.length));
      }
    }
    return ops
        .where((item) => item.startsWith('oidc/'))
        .map((item) => {'name': item.substring('oidc/'.length)})
        .toList();
  }
}
