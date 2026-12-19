import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart' hide Dialog;
import 'package:flutter_hbb/common/formatter/id_formatter.dart';
import 'package:flutter_hbb/common/hbbs/hbbs.dart';
import 'package:flutter_hbb/common/widgets/peer_card.dart';
import 'package:flutter_hbb/desktop/pages/desktop_setting_page.dart';
import 'package:flutter_hbb/models/mumudesk_password_sync.dart';
import 'package:flutter_hbb/models/peer_model.dart';
import 'package:flutter_hbb/models/peer_tab_model.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/models/user_model.dart';
import 'package:flutter_hbb/utils/http_service.dart' as http;
import 'package:flutter_hbb/utils/mumudesk_credentials.dart';
import 'package:get/get.dart';

import 'mumudesk_account_devices.dart';
import 'mumudesk_connect.dart';
import 'mumudesk_groups.dart';
import 'mumudesk_nav.dart';
import 'mumudesk_relay_switch.dart';
import 'mumudesk_theme.dart';
import 'mumudesk_vault_dialog.dart';

enum _LoginStep { credentials, code, register }

class MuMuDeskAccountPage extends StatefulWidget {
  const MuMuDeskAccountPage({Key? key}) : super(key: key);

  @override
  State<MuMuDeskAccountPage> createState() => _MuMuDeskAccountPageState();
}

class _MuMuDeskAccountPageState extends State<MuMuDeskAccountPage> {
  final _usernameController = TextEditingController();
  final _passwordController = TextEditingController();
  final _codeController = TextEditingController();
  final _inviteController = TextEditingController();
  final _passwordFocus = FocusNode();
  final _codeFocus = FocusNode();

  Timer? _onlineTimer;
  Worker? _loginWorker;
  bool _busy = false;
  bool _sendingCode = false;
  String? _notice;
  bool _obscurePassword = true;
  bool _remember = true;
  String? _error;
  _LoginStep _step = _LoginStep.credentials;
  bool _isEmailCode = true;
  String? _secret;
  String? _challengeUserName;
  String? _challengeEmail;

  @override
  void initState() {
    super.initState();
    final localInfo = UserModel.getLocalUserInfo();
    final savedName = (localInfo?['name'] ?? '').toString();
    if (savedName.isNotEmpty) {
      _usernameController.text = savedName;
    }
    _loginWorker = ever(gFFI.userModel.userName, (_) {
      final loggedIn = gFFI.userModel.isLogin;
      if (!mounted) return;
      if (loggedIn) {
        _step = _LoginStep.credentials;
        _error = _notice = null;
        _refreshOnlineStates();
      }
      setState(() {});
    });
    gFFI.abModel.peersModel.addListener(_onPeersLoaded);
    _onlineTimer = Timer.periodic(
      const Duration(seconds: 15),
      (_) => _refreshOnlineStates(),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) => _refreshOnlineStates());
  }

  @override
  void dispose() {
    gFFI.abModel.peersModel.removeListener(_onPeersLoaded);
    _onlineTimer?.cancel();
    _loginWorker?.dispose();
    _usernameController.dispose();
    _passwordController.dispose();
    _codeController.dispose();
    _inviteController.dispose();
    _passwordFocus.dispose();
    _codeFocus.dispose();
    super.dispose();
  }

  void _onPeersLoaded() {
    if (isWindows && gFFI.abModel.peersModel.event == UpdateEvent.load) {
      _refreshOnlineStates();
    }
  }

  void _refreshOnlineStates() {
    if (!mounted || !gFFI.userModel.isLogin) return;
    if (isWindows && appName == 'MuMuDesk') {
      unawaited(gFFI.abModel.peersModel.queryMuMuPresence());
      return;
    }
    final ids = <String>[];
    final seen = <String>{};
    for (final peer in gFFI.abModel.peersModel.peers) {
      if (peer.id.isNotEmpty && seen.add(peer.id)) ids.add(peer.id);
    }
    if (ids.isNotEmpty) {
      bind.queryOnlines(ids: ids);
    }
  }

  String _friendlyLoginError(String cause) {
    final normalized = cause.trim().toLowerCase();
    if (normalized.isEmpty) return '登录失败，请稍后重试';
    if (normalized.contains('wrong username or password')) {
      return '用户名或密码错误';
    }
    if (normalized.contains('invalid token')) {
      return '登录状态已失效，请重新登录';
    }
    if (normalized.contains('verification') || normalized.contains('code')) {
      return '验证码不正确或已过期';
    }
    if (normalized.contains('disabled')) return '账号已被禁用，请联系管理员';
    final translated = translate(cause);
    return translated == cause ? cause : translated;
  }

  Future<void> _finishLogin(LoginResponse resp) async {
    if (isWindows && appName == 'MuMuDesk') {
      await gFFI.userModel.acceptWindowsLogin(resp, remember: _remember);
    } else {
      if (resp.access_token == null || resp.access_token!.isEmpty) {
        throw RequestException(0, '服务器未返回登录凭据');
      }
      await bind.mainSetLocalOption(key: 'access_token', value: resp.access_token!);
      await bind.mainSetLocalOption(key: 'user_info', value: jsonEncode(resp.user ?? {}));
    }
    gFFI.userModel.startAccountReporting();
    var synced = true;
    try {
      synced = await UserModel.updateOtherModels();
    } catch (_) {
      synced = false;
    }
    if (!mounted) return;
    if (bind.mainGetLocalOption(key: 'access_token') != resp.access_token ||
        !gFFI.userModel.isLogin) {
      setState(() => _error = '登录状态已变化，请重新登录');
      return;
    }
    _passwordController.clear();
    _codeController.clear();
    setState(() {
      _step = _LoginStep.credentials;
      _secret = null;
      _error = null;
      _busy = false;
    });
    _refreshOnlineStates();
    showToast(synced ? '登录成功' : '已登录，地址簿同步未完成，请刷新设备列表');
  }

  Future<void> _submitCredentials() async {
    if (_busy) return;
    _notice = null;
    final username = _usernameController.text.trim();
    final password = _passwordController.text;
    if (username.isEmpty) {
      setState(() => _error = '请输入邮箱或用户名');
      return;
    }
    if (password.isEmpty) {
      setState(() => _error = '请输入密码');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final resp = await gFFI.userModel.login(LoginRequest(
        username: username,
        password: password,
        id: await bind.mainGetMyId(),
        uuid: await bind.mainGetUuid(),
        autoLogin: _remember,
        type: HttpType.kAuthReqTypeAccount,
      ), deferAccountUpdate: isWindows && appName == 'MuMuDesk');
      if (!mounted) return;
      if (resp.type == HttpType.kAuthResTypeToken) {
        await _finishLogin(resp);
        return;
      }
      if (resp.type == HttpType.kAuthResTypeEmailCheck ||
          resp.type == HttpType.kAuthResTypeTfaCheck) {
        setState(() {
          _isEmailCode = resp.type == HttpType.kAuthResTypeEmailCheck ||
              resp.tfa_type == null ||
              resp.tfa_type == HttpType.kAuthResTypeEmailCheck;
          _secret = resp.secret;
          _challengeUserName = resp.user?.name ?? username;
          _challengeEmail = resp.user?.email;
          _codeController.clear();
          _step = _LoginStep.code;
          _busy = false;
        });
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _codeFocus.requestFocus();
        });
        return;
      }
      setState(() => _error = '登录失败：服务器返回了无法识别的验证方式');
    } on RequestException catch (err) {
      if (mounted) setState(() => _error = _friendlyLoginError(err.cause));
    } catch (_) {
      if (mounted) setState(() => _error = '登录失败，请检查网络连接后重试');
    } finally {
      if (mounted && _step == _LoginStep.credentials) {
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _submitCode() async {
    if (_busy) return;
    final code = _codeController.text.trim();
    if (code.isEmpty) {
      setState(() => _error = '请输入验证码');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final resp = await gFFI.userModel.login(LoginRequest(
        verificationCode: code,
        tfaCode: _isEmailCode ? null : code,
        secret: _secret,
        username: _challengeUserName ?? _usernameController.text.trim(),
        id: await bind.mainGetMyId(),
        uuid: await bind.mainGetUuid(),
        autoLogin: _remember,
        type: HttpType.kAuthReqTypeEmailCode,
      ), deferAccountUpdate: isWindows && appName == 'MuMuDesk');
      if (!mounted) return;
      if (resp.type == HttpType.kAuthResTypeToken) {
        await _finishLogin(resp);
        return;
      }
      setState(() => _error = '验证失败：服务器返回的数据格式不正确');
    } on RequestException catch (err) {
      if (mounted) setState(() => _error = _friendlyLoginError(err.cause));
    } catch (_) {
      if (mounted) setState(() => _error = '验证失败，请检查网络连接后重试');
    } finally {
      if (mounted && _step == _LoginStep.code) {
        setState(() => _busy = false);
      }
    }
  }

  void _selectMode(_LoginStep step) {
    if (_busy || _step == step) return;
    setState(() {
      _step = step;
      _passwordController.clear();
      _codeController.clear();
      _inviteController.clear();
      _obscurePassword = true;
      _error = _notice = null;
    });
  }

  void _clearMessage(String _) {
    if (_error != null || _notice != null) {
      setState(() => _error = _notice = null);
    }
  }

  Future<void> _register({bool sendCode = false}) async {
    if (_busy || _step != _LoginStep.register) return;
    final email = _usernameController.text.trim().toLowerCase();
    final code = _codeController.text.trim();
    final password = _passwordController.text;
    final invite = _inviteController.text.trim();
    String? error;
    if (email.isEmpty) {
      error = '请输入邮箱地址';
    } else if (!RegExp(r'^[a-z0-9._%+-]+@(gmail|qq)\.com$').hasMatch(email)) {
      error = '仅支持 Gmail 和 QQ 邮箱';
    } else if (!sendCode) {
      if (code.isEmpty) {
        error = '请输入邮箱验证码';
      } else if (password.runes.length < 8 || password.runes.length > 128) {
        error = '密码长度应为 8–128 位';
      } else if (invite.isEmpty) {
        error = '请输入邀请码';
      }
    }
    if (error != null) {
      setState(() {
        _notice = null;
        _error = error;
      });
      return;
    }

    setState(() {
      _busy = true;
      _sendingCode = sendCode;
      _error = _notice = null;
    });
    final action = sendCode ? '发送验证码' : '注册';
    try {
      final server = await bind.mainGetApiServer();
      final endpoint = Uri.parse(server);
      if (endpoint.scheme != 'https' &&
          !(endpoint.scheme == 'http' && endpoint.host == '127.0.0.1')) {
        _error = '注册需要 HTTPS 连接';
        return;
      }
      final path =
          sendCode ? '/api/client/register/send_code' : '/api/client/register';
      final response = await http.post(
        Uri.parse('$server$path'),
        body: jsonEncode({
          'email': email,
          if (!sendCode) ...{
            'code': code,
            'password': password,
            'invite_code': invite,
          },
        }),
      );
      if (!mounted || _step != _LoginStep.register) return;
      final data = jsonDecode(decode_http_response(response));
      if (data is! Map ||
          data['ok'] != true ||
          data['error'] != null ||
          (sendCode
              ? response.statusCode != 200 ||
                  data['expires_in'] is! int ||
                  data['expires_in'] <= 0
              : response.statusCode != 201 ||
                  data['user'] is! Map ||
                  data['user']['email']?.toString().toLowerCase() != email)) {
        final message = data is Map ? data['error'] : null;
        _error =
            message is String && RegExp(r'[\u4e00-\u9fff]').hasMatch(message)
                ? message
                : switch (response.statusCode) {
                    409 => '该邮箱已注册，请直接登录',
                    429 => '操作过于频繁，请稍后重试',
                    _ => '$action失败，请稍后重试',
                  };
        return;
      }
      _usernameController.text = email;
      _codeController.clear();
      if (sendCode) {
        _notice = '验证码已发送，请查收邮件';
        _codeFocus.requestFocus();
      } else {
        _step = _LoginStep.credentials;
        _passwordController.clear();
        _inviteController.clear();
        _obscurePassword = true;
        _notice = '注册成功，请使用新密码登录';
        _passwordFocus.requestFocus();
      }
    } on FormatException {
      if (mounted) _error = '服务器响应异常，请稍后重试';
    } catch (_) {
      if (mounted) _error = '$action失败，请检查网络连接后重试';
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _sendingCode = false;
        });
      }
    }
  }

  void _backToCredentials() {
    setState(() {
      _step = _LoginStep.credentials;
      _error = null;
      _codeController.clear();
      _secret = null;
      _busy = false;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _passwordFocus.requestFocus();
    });
  }

  Future<void> _confirmLogout() async {
    final confirmed = await _showMuMuConfirmDialog(
      context,
      title: '退出登录',
      message: '退出后将停止同步设备地址簿，并停止账号在线状态上报。',
      confirmLabel: '退出登录',
      destructive: true,
    );
    if (confirmed == true) {
      await gFFI.userModel.logOut();
      if (mounted) {
        setState(() {
          _step = _LoginStep.credentials;
          _error = null;
          _codeController.clear();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color(0xFFF8F4EC),
            MuMuPalette.cream,
            Color(0xFFF1E9DC),
          ],
        ),
      ),
      child: Obx(() {
        if (gFFI.userModel.isLogin) {
          return _buildDashboard(context);
        }
        return _buildLogin(context);
      }),
    );
  }

  Widget _buildLogin(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 860;
        final short = constraints.maxHeight < 510;
        final form = _buildLoginCard(compact: !wide, short: short);
        return Center(
          child: SingleChildScrollView(
            padding:
                EdgeInsets.symmetric(horizontal: 20, vertical: short ? 6 : 14),
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: wide ? 980 : 492),
              child: wide
                  ? Row(
                      children: [
                        Expanded(flex: 5, child: _buildBrandPanel()),
                        const SizedBox(width: 26),
                        Expanded(flex: 6, child: form),
                      ],
                    )
                  : form,
            ),
          ),
        );
      },
    );
  }

  Widget _buildBrandPanel() {
    return Container(
      padding: const EdgeInsets.fromLTRB(30, 32, 30, 30),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color(0xFF1C5146),
            MuMuPalette.forest,
            MuMuPalette.forestDeep
          ],
        ),
        borderRadius: BorderRadius.circular(28),
        boxShadow: const [
          BoxShadow(
            color: Color(0x33132F2A),
            blurRadius: 30,
            offset: Offset(0, 14),
          ),
        ],
      ),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned(
            right: -58,
            top: -48,
            child: IgnorePointer(
              child: Container(
                width: 210,
                height: 210,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: MuMuPalette.mint.withOpacity(0.12),
                    width: 18,
                  ),
                ),
              ),
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              const MuMuBrandMark(
                size: 58,
                padding: 6,
                radius: 18,
              ),
              const SizedBox(height: 24),
              Text(
                kMuMuAppDisplayName,
                style: muMuText(
                  fontSize: 30,
                  fontWeight: FontWeight.w800,
                  color: Colors.white,
                  letterSpacing: -0.6,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                '登录账号，让常用设备跟着你走',
                style: muMuText(
                  fontSize: 14,
                  color: MuMuPalette.mint.withOpacity(0.86),
                  height: 1.5,
                ),
              ),
              const SizedBox(height: 30),
              _brandFeature(
                Icons.devices_rounded,
                '多设备地址簿',
                '家和公司电脑一处管理，登录后自动同步。',
              ),
              const SizedBox(height: 18),
              _brandFeature(
                Icons.fiber_manual_record_rounded,
                '在线状态一目了然',
                '在线设备实时标记，双击即可发起远控。',
              ),
              const SizedBox(height: 18),
              _brandFeature(
                Icons.lock_outline_rounded,
                '加密远控',
                '远程会话使用端到端加密。',
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _brandFeature(IconData icon, String title, String description) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            color: Colors.white.withOpacity(0.1),
            borderRadius: BorderRadius.circular(11),
          ),
          child: Icon(icon, size: 18, color: MuMuPalette.mint),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: muMuText(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: Colors.white,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                description,
                style: muMuText(
                  fontSize: 12,
                  color: MuMuPalette.mint.withOpacity(0.7),
                  height: 1.55,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _modeButton(_LoginStep step, String label) {
    final selected = _step == step;
    return Semantics(
      selected: selected,
      child: TextButton(
        onPressed: _busy ? null : () => _selectMode(step),
        style: TextButton.styleFrom(
          backgroundColor: selected ? MuMuPalette.forest : Colors.transparent,
          minimumSize: const Size(60, 32),
          padding: const EdgeInsets.symmetric(horizontal: 12),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        ),
        child: Text(label,
            style: muMuText(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: selected ? Colors.white : MuMuPalette.inkMuted,
            )),
      ),
    );
  }

  Widget _buildLoginCard({required bool compact, required bool short}) {
    final codeStep = _step == _LoginStep.code;
    final registering = _step == _LoginStep.register;
    final title = codeStep
        ? '安全验证'
        : registering
            ? '创建账号'
            : '登录账号';
    final subtitle = codeStep
        ? (_isEmailCode ? '请输入发至邮箱的验证码' : '请输入身份验证器中的动态码')
        : registering
            ? '使用 Gmail 或 QQ 邮箱，凭邀请码注册'
            : '登录后同步地址簿，查看设备在线状态';
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 22 : 26,
        vertical: short ? 10 : 22,
      ),
      decoration: BoxDecoration(
        color: MuMuPalette.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: MuMuPalette.border),
        boxShadow: const [
          BoxShadow(
            color: MuMuPalette.shadow,
            blurRadius: 26,
            offset: Offset(0, 12),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: const Color(0xFFE6F4EE),
                  borderRadius: BorderRadius.circular(13),
                ),
                child: Icon(
                  codeStep
                      ? Icons.verified_user_outlined
                      : registering
                          ? Icons.person_add_alt_1_outlined
                          : Icons.person_outline_rounded,
                  size: 23,
                  color: MuMuPalette.teal,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style:
                          muMuText(fontSize: 19, fontWeight: FontWeight.w800),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: muMuText(
                          fontSize: 12,
                          color: MuMuPalette.inkMuted,
                          height: 1.4),
                    ),
                  ],
                ),
              ),
              if (!codeStep) ...[
                const SizedBox(width: 10),
                Container(
                  padding: const EdgeInsets.all(3),
                  decoration: BoxDecoration(
                    color: MuMuPalette.cream,
                    borderRadius: BorderRadius.circular(13),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _modeButton(_LoginStep.credentials, '登录'),
                      _modeButton(_LoginStep.register, '注册'),
                    ],
                  ),
                ),
              ],
            ],
          ),
          SizedBox(height: short ? 10 : 18),
          if (codeStep)
            ..._codeFields(compact: compact)
          else
            ..._credentialFields(registering: registering, short: short),
          if (!registering && !codeStep) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                SizedBox(
                  width: 20,
                  height: 20,
                  child: Checkbox(
                    value: _remember,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    visualDensity: VisualDensity.compact,
                    onChanged: _busy
                        ? null
                        : (value) => setState(() => _remember = value ?? true),
                  ),
                ),
                const SizedBox(width: 6),
                GestureDetector(
                  onTap: _busy
                      ? null
                      : () => setState(() => _remember = !_remember),
                  child: Text('记住登录状态',
                      style:
                          muMuText(fontSize: 12, color: MuMuPalette.inkMuted)),
                ),
              ],
            ),
          ],
          if (_error != null || _notice != null) ...[
            const SizedBox(height: 10),
            Semantics(
              liveRegion: true,
              child: Row(
                children: [
                  Icon(
                      _error != null
                          ? Icons.error_outline
                          : Icons.check_circle_outline,
                      size: 16,
                      color: _error != null
                          ? const Color(0xFF9E4530)
                          : MuMuPalette.teal),
                  const SizedBox(width: 6),
                  Expanded(
                      child: Text(_error ?? _notice!,
                          style: muMuText(
                            fontSize: 12,
                            color: _error != null
                                ? const Color(0xFF9E4530)
                                : MuMuPalette.tealDark,
                          ))),
                ],
              ),
            ),
          ],
          SizedBox(height: short ? 10 : 16),
          if (registering)
            _primaryButton(
              label: _busy && !_sendingCode ? '注册中…' : '注册账号',
              icon: Icons.person_add_alt_1_outlined,
              busy: _busy && !_sendingCode,
              compact: compact,
              onPressed: _busy ? null : () => _register(),
            )
          else if (!codeStep)
            _primaryButton(
              label: _busy ? '登录中…' : '登录',
              icon: Icons.login_rounded,
              busy: _busy,
              compact: compact,
              onPressed: _busy ? null : _submitCredentials,
            )
          else ...[
            _primaryButton(
              label: _busy ? '验证中…' : '验证并登录',
              icon: Icons.verified_user_outlined,
              busy: _busy,
              compact: compact,
              onPressed: _busy ? null : _submitCode,
            ),
            const SizedBox(height: 6),
            TextButton.icon(
              onPressed: _busy ? null : _backToCredentials,
              icon: const Icon(Icons.arrow_back_rounded, size: 16),
              label: const Text('返回重新登录'),
            ),
          ],
        ],
      ),
    );
  }

  List<Widget> _credentialFields(
      {required bool registering, required bool short}) {
    final gap = SizedBox(height: short ? 6 : 10);
    return [
      _dialogFieldLabel(registering ? '邮箱' : '邮箱或用户名'),
      TextField(
        controller: _usernameController,
        readOnly: _busy,
        textInputAction: TextInputAction.next,
        keyboardType:
            registering ? TextInputType.emailAddress : TextInputType.text,
        autofillHints: [
          registering ? AutofillHints.email : AutofillHints.username
        ],
        style: muMuText(fontSize: 14),
        decoration: InputDecoration(
          hintText: registering ? '请输入邮箱地址' : '请输入邮箱或用户名',
          prefixIcon: Icon(
            registering
                ? Icons.mail_outline_rounded
                : Icons.person_outline_rounded,
            size: 19,
            color: MuMuPalette.inkMuted,
          ),
        ),
        onChanged: (value) {
          if (registering) _codeController.clear();
          _clearMessage(value);
        },
        onSubmitted: (_) => registering
            ? _codeFocus.requestFocus()
            : _passwordFocus.requestFocus(),
      ),
      gap,
      if (registering) ...[
        _dialogFieldLabel('邮箱验证码'),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _codeController,
                focusNode: _codeFocus,
                readOnly: _busy,
                keyboardType: TextInputType.number,
                textInputAction: TextInputAction.next,
                autofillHints: const [AutofillHints.oneTimeCode],
                style: muMuText(fontSize: 14),
                decoration: const InputDecoration(
                  hintText: '请输入邮箱验证码',
                  prefixIcon: Icon(Icons.mark_email_read_outlined,
                      size: 19, color: MuMuPalette.inkMuted),
                ),
                onChanged: _clearMessage,
                onSubmitted: (_) => _passwordFocus.requestFocus(),
              ),
            ),
            const SizedBox(width: 10),
            SizedBox(
              height: 46,
              child: OutlinedButton(
                onPressed: _busy ? null : () => _register(sendCode: true),
                style: OutlinedButton.styleFrom(
                  backgroundColor: const Color(0xFFE6F4EE),
                  foregroundColor: MuMuPalette.tealDark,
                  side: const BorderSide(color: Color(0xFFBCDCD1)),
                ),
                child: Text(_sendingCode ? '发送中…' : '发送验证码'),
              ),
            ),
          ],
        ),
        gap,
      ],
      _dialogFieldLabel('密码'),
      TextField(
        controller: _passwordController,
        focusNode: _passwordFocus,
        readOnly: _busy,
        obscureText: _obscurePassword,
        textInputAction:
            registering ? TextInputAction.next : TextInputAction.done,
        autofillHints: [
          registering ? AutofillHints.newPassword : AutofillHints.password
        ],
        style: muMuText(fontSize: 14),
        decoration: InputDecoration(
          hintText: registering ? '设置 8–128 位登录密码' : '请输入登录密码',
          prefixIcon: const Icon(
            Icons.lock_outline_rounded,
            size: 19,
            color: MuMuPalette.inkMuted,
          ),
          suffixIcon: IconButton(
            tooltip: _obscurePassword ? '显示密码' : '隐藏密码',
            onPressed: () =>
                setState(() => _obscurePassword = !_obscurePassword),
            icon: Icon(
              _obscurePassword
                  ? Icons.visibility_outlined
                  : Icons.visibility_off_outlined,
              size: 19,
              color: MuMuPalette.inkMuted,
            ),
          ),
        ),
        onChanged: _clearMessage,
        onSubmitted: registering ? null : (_) => _submitCredentials(),
      ),
      if (registering) ...[
        gap,
        _dialogFieldLabel('邀请码'),
        TextField(
          controller: _inviteController,
          readOnly: _busy,
          textInputAction: TextInputAction.done,
          style: muMuText(fontSize: 14),
          decoration: const InputDecoration(
            hintText: '请输入邀请码',
            prefixIcon: Icon(Icons.confirmation_number_outlined,
                size: 19, color: MuMuPalette.inkMuted),
          ),
          onChanged: _clearMessage,
          onSubmitted: (_) => _register(),
        ),
      ],
    ];
  }

  List<Widget> _codeFields({bool compact = false}) {
    return [
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: MuMuPalette.surfaceMuted,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: MuMuPalette.border),
        ),
        child: Row(
          children: [
            const Icon(
              Icons.alternate_email_rounded,
              size: 18,
              color: MuMuPalette.teal,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                _challengeEmail != null && _challengeEmail!.isNotEmpty
                    ? _challengeEmail!
                    : (_challengeUserName ?? _usernameController.text.trim()),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: muMuText(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  color: MuMuPalette.ink,
                ),
              ),
            ),
          ],
        ),
      ),
      SizedBox(height: compact ? 10 : 16),
      Text(
        '验证码',
        style: muMuText(
          fontSize: 12,
          fontWeight: FontWeight.w700,
          color: MuMuPalette.ink,
        ),
      ),
      SizedBox(height: compact ? 4 : 7),
      TextField(
        controller: _codeController,
        focusNode: _codeFocus,
        keyboardType: TextInputType.number,
        textInputAction: TextInputAction.done,
        maxLength: 6,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        style: muMuText(
          fontSize: 18,
          fontWeight: FontWeight.w700,
          letterSpacing: 4,
          mono: true,
        ),
        textAlign: TextAlign.center,
        decoration: const InputDecoration(
          counterText: '',
          hintText: '000000',
          prefixIcon: Icon(
            Icons.pin_outlined,
            size: 19,
            color: MuMuPalette.inkMuted,
          ),
        ),
        onChanged: (_) {
          if (_error != null) setState(() => _error = null);
        },
        onSubmitted: (_) => _submitCode(),
      ),
      const SizedBox(height: 9),
      Text(
        _isEmailCode
            ? '验证码 10 分钟内有效；未收到可返回重新登录以再次发送。'
            : '打开身份验证器 App，输入当前显示的 6 位验证码。',
        style: muMuText(
          fontSize: 11.5,
          color: MuMuPalette.inkMuted,
          height: 1.5,
        ),
      ),
    ];
  }

  Widget _primaryButton({
    required String label,
    required IconData icon,
    required bool busy,
    required VoidCallback? onPressed,
    bool compact = false,
  }) {
    return SizedBox(
      height: compact ? 40 : 48,
      child: ElevatedButton(
        onPressed: onPressed,
        style: ElevatedButton.styleFrom(
          backgroundColor: MuMuPalette.teal,
          foregroundColor: Colors.white,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (busy)
              const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: Colors.white,
                ),
              )
            else
              Icon(icon, size: compact ? 16 : 18),
            const SizedBox(width: 8),
            Text(
              label,
              style: muMuText(
                fontSize: compact ? 13.5 : 14.5,
                fontWeight: FontWeight.w700,
                color: Colors.white,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDashboard(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final horizontal = constraints.maxWidth >= 1100 ? 42.0 : 26.0;
        return SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(horizontal, 28, horizontal, 40),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1160),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _buildDashboardHeader(),
                  const SizedBox(height: 20),
                  _buildProfileCard(),
                  const SizedBox(height: 26),
                  _buildMyDevices(),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildDashboardHeader() {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: MuMuPalette.amberSoft.withOpacity(0.8),
                  borderRadius: BorderRadius.circular(99),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.verified_user_rounded,
                      size: 14,
                      color: MuMuPalette.amber,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      '$kMuMuAppDisplayName账号',
                      style: muMuText(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: MuMuPalette.forestSoft,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Text(
                '我的账号',
                style: muMuText(
                  fontSize: 30,
                  fontWeight: FontWeight.w800,
                  color: MuMuPalette.ink,
                  height: 1.15,
                  letterSpacing: -0.5,
                ),
              ),
              const SizedBox(height: 7),
              Text(
                '管理登录信息，并查看已同步到地址簿的常用设备。',
                style: muMuText(
                  fontSize: 13,
                  color: MuMuPalette.inkMuted,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 16),
        Wrap(
          spacing: 8,
          children: [
            SizedBox(
              height: 40,
              child: OutlinedButton.icon(
                onPressed: () async {
                  await gFFI.userModel.refreshCurrentUser();
                  if (mounted) showToast('已刷新账号信息');
                },
                icon: const Icon(Icons.refresh_rounded, size: 17),
                label: Text(
                  '刷新信息',
                  style: muMuText(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: MuMuPalette.forest,
                  ),
                ),
              ),
            ),
            SizedBox(
              height: 40,
              child: OutlinedButton.icon(
                onPressed: _confirmLogout,
                style: OutlinedButton.styleFrom(
                  foregroundColor: const Color(0xFFB8553E),
                  side: BorderSide(
                    color: MuMuPalette.coral.withOpacity(0.35),
                  ),
                ),
                icon: const Icon(Icons.logout_rounded, size: 17),
                label: Text(
                  '退出登录',
                  style: muMuText(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: const Color(0xFFB8553E),
                  ),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildProfileCard() {
    return Obx(() {
      final user = gFFI.userModel;
      final email = user.email.value.trim();
      return Container(
        padding: const EdgeInsets.fromLTRB(26, 24, 26, 24),
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Color(0xFF1D5147),
              MuMuPalette.forest,
              MuMuPalette.forestDeep,
            ],
          ),
          borderRadius: BorderRadius.circular(26),
          boxShadow: const [
            BoxShadow(
              color: Color(0x2E132F2A),
              blurRadius: 28,
              offset: Offset(0, 14),
            ),
          ],
        ),
        child: Row(
          children: [
            _avatar(user, size: 74),
            const SizedBox(width: 18),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          user.displayNameOrUserName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: muMuText(
                            fontSize: 23,
                            fontWeight: FontWeight.w800,
                            color: Colors.white,
                            letterSpacing: -0.3,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 9,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: MuMuPalette.mint.withOpacity(0.16),
                          borderRadius: BorderRadius.circular(99),
                          border: Border.all(
                            color: MuMuPalette.mint.withOpacity(0.24),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 6,
                              height: 6,
                              decoration: const BoxDecoration(
                                color: MuMuPalette.mint,
                                shape: BoxShape.circle,
                              ),
                            ),
                            const SizedBox(width: 5),
                            Text(
                              '已登录',
                              style: muMuText(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w700,
                                color: MuMuPalette.mint,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 5),
                  Text(
                    '@${user.userName.value}',
                    style: muMuText(
                      fontSize: 13,
                      color: MuMuPalette.mint.withOpacity(0.72),
                    ),
                  ),
                  if (email.isNotEmpty) ...[
                    const SizedBox(height: 9),
                    Row(
                      children: [
                        Icon(
                          Icons.alternate_email_rounded,
                          size: 14,
                          color: MuMuPalette.mint.withOpacity(0.6),
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            email,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: muMuText(
                              fontSize: 12.5,
                              color: MuMuPalette.mint.withOpacity(0.82),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                  if (gFFI.userModel.networkError.value.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text(
                      '账号信息刷新失败，当前显示的是本地缓存。',
                      style: muMuText(
                        fontSize: 11.5,
                        color: MuMuPalette.amberSoft,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(
                color: Colors.white.withOpacity(0.08),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: Colors.white.withOpacity(0.08)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '地址簿设备',
                    style: muMuText(
                      fontSize: 11,
                      color: MuMuPalette.mint.withOpacity(0.65),
                    ),
                  ),
                  const SizedBox(height: 3),
                  AnimatedBuilder(
                    animation: gFFI.abModel.peersModel,
                    builder: (context, _) {
                      return Text(
                        '${gFFI.abModel.peersModel.peers.length} 台',
                        style: muMuText(
                          fontSize: 20,
                          fontWeight: FontWeight.w800,
                          color: Colors.white,
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    });
  }

  Widget _avatar(dynamic user, {double size = 44}) {
    final display = user.displayNameOrUserName.toString();
    final fallback = Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: MuMuPalette.mint,
        shape: BoxShape.circle,
        border: Border.all(
          color: Colors.white.withOpacity(0.25),
          width: 2,
        ),
      ),
      child: Text(
        display.isEmpty ? 'M' : display.characters.first.toUpperCase(),
        style: muMuText(
          fontSize: size * 0.38,
          fontWeight: FontWeight.w800,
          color: MuMuPalette.forest,
        ),
      ),
    );
    final resolved = bind.mainResolveAvatarUrl(avatar: user.avatar.value);
    final avatarWidget = buildAvatarWidget(
      avatar: resolved,
      size: size,
      borderRadius: size / 2,
      fallback: fallback,
    );
    return Container(
      width: size + 4,
      height: size + 4,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: Colors.white.withOpacity(0.12),
        border: Border.all(color: Colors.white.withOpacity(0.24), width: 2),
      ),
      child: avatarWidget ?? fallback,
    );
  }

  Future<void> _openVault() async {
    final message = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const MuMuVaultDialog(),
    );
    if (!mounted) return;
    setState(() {});
    if (message != null) showToast(message);
  }

  Widget _buildMyDevices() {
    final sync = gFFI.abModel.passwordSync;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '我的设备',
                        style: muMuText(
                          fontSize: 21,
                          fontWeight: FontWeight.w800,
                          color: MuMuPalette.ink,
                          letterSpacing: -0.3,
                        ),
                      ),
                      const SizedBox(width: 9),
                      AnimatedBuilder(
                        animation: gFFI.abModel.peersModel,
                        builder: (context, _) {
                          return Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: MuMuPalette.creamDeep,
                              borderRadius: BorderRadius.circular(99),
                            ),
                            child: Text(
                              '地址簿 ${gFFI.abModel.peersModel.peers.length} 台',
                              style: muMuText(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w700,
                                color: MuMuPalette.inkMuted,
                              ),
                            ),
                          );
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '本机与地址簿中的常用设备；在线状态每 15 秒自动刷新。',
                    style: muMuText(
                      fontSize: 12.5,
                      color: MuMuPalette.inkMuted,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Wrap(
              spacing: 5,
              children: [
                IconButton(
                  icon: const Icon(Icons.sync_rounded, size: 19),
                  tooltip: '刷新在线状态',
                  onPressed: () {
                    _refreshOnlineStates();
                    showToast('正在刷新设备在线状态');
                  },
                ),
                if (isWindows)
                  _outlineAction(
                    icon: sync.enabled
                        ? Icons.enhanced_encryption_outlined
                        : Icons.lock_outline_rounded,
                    label: '密码同步',
                    onTap: _openVault,
                  ),
                _filledAction(
                  icon: Icons.add_rounded,
                  label: '添加设备',
                  onTap: _showDeviceDialog,
                ),
              ],
            ),
          ],
        ),
        if (isWindows)
          ValueListenableBuilder<String?>(
            valueListenable: sync.error,
            builder: (_, error, __) => error == null
                ? const SizedBox.shrink()
                : Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: _dialogError(error),
                  ),
          ),
        const SizedBox(height: 15),
        if (isWindows && MuMuDeskCredential.currentAccount != null)
          MuMuAccountDevices(onAdd: (id) => _showDeviceDialog(null, id)),
        AnimatedBuilder(
          animation: gFFI.abModel.peersModel,
          builder: (context, _) {
            final peers = List<Peer>.from(gFFI.abModel.peersModel.peers)
              ..sort((a, b) {
                if (a.online != b.online) return a.online ? -1 : 1;
                return a.getId().compareTo(b.getId());
              });
            return MuMuDeviceGrid(
              account: MuMuDeskCredential.currentAccount,
              peers: peers,
              localCard: _buildLocalDeviceCard,
              peerCard: _buildPeerCard,
            );
          },
        ),
        AnimatedBuilder(
          animation: gFFI.abModel.peersModel,
          builder: (context, _) {
            if (gFFI.abModel.peersModel.peers.isNotEmpty) {
              return const SizedBox.shrink();
            }
            return Padding(
              padding: const EdgeInsets.only(top: 14),
              child: Container(
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                  color: MuMuPalette.surface.withOpacity(0.72),
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: MuMuPalette.border),
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.devices_other_rounded,
                      color: MuMuPalette.inkFaint,
                      size: 21,
                    ),
                    const SizedBox(width: 11),
                    Expanded(
                      child: Text(
                        '地址簿里还没有其他设备。点击“添加设备”保存常用电脑的 ID、备注名或连接密码。',
                        style: muMuText(
                          fontSize: 12.5,
                          color: MuMuPalette.inkMuted,
                          height: 1.5,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ],
    );
  }

  Widget _outlineAction({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    return SizedBox(
      height: 38,
      child: OutlinedButton.icon(
        onPressed: onTap,
        icon: Icon(icon, size: 16),
        label: Text(
          label,
          style: muMuText(
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
            color: MuMuPalette.forest,
          ),
        ),
      ),
    );
  }

  Widget _filledAction({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    return SizedBox(
      height: 38,
      child: ElevatedButton.icon(
        onPressed: onTap,
        icon: Icon(icon, size: 16),
        label: Text(
          label,
          style: muMuText(
            fontSize: 12.5,
            fontWeight: FontWeight.w700,
            color: Colors.white,
          ),
        ),
      ),
    );
  }

  Widget _buildLocalDeviceCard() {
    return AnimatedBuilder(
      animation: gFFI.serverModel,
      builder: (context, _) {
        final rawId = gFFI.serverModel.serverId.text.trim();
        final status = gFFI.serverModel.connectStatus;
        final issue = gFFI.serverModel.localServiceIssue;
        final online = status == 1;
        final connecting = issue == null && status == 0;
        final statusColor = online
            ? MuMuPalette.online
            : connecting
                ? MuMuPalette.amber
                : MuMuPalette.coral;
        return Container(
          padding: const EdgeInsets.fromLTRB(18, 17, 18, 15),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                Color(0xFF1B4B42),
                MuMuPalette.forest,
                MuMuPalette.forestDeep
              ],
            ),
            borderRadius: BorderRadius.circular(20),
            boxShadow: const [
              BoxShadow(
                color: Color(0x24132F2A),
                blurRadius: 20,
                offset: Offset(0, 9),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const MuMuBrandMark(
                    size: 38,
                    padding: 5,
                    radius: 12,
                    background: Color(0x1FFFFFFF),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '本机设备',
                          style: muMuText(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                          ),
                        ),
                        const SizedBox(height: 16 - 13),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 7,
                              height: 7,
                              decoration: BoxDecoration(
                                color: statusColor,
                                shape: BoxShape.circle,
                              ),
                            ),
                            const SizedBox(width: 6),
                            Text(
                              online
                                  ? '本机在线'
                                  : connecting
                                      ? '正在连接服务'
                                      : issue?.label ?? '本机服务未就绪',
                              style: muMuText(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: MuMuPalette.mint.withOpacity(0.82),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                    decoration: BoxDecoration(
                      color: Colors.white.withOpacity(0.1),
                      borderRadius: BorderRadius.circular(99),
                    ),
                    child: Text(
                      'Windows',
                      style: muMuText(
                        fontSize: 10,
                        fontWeight: FontWeight.w600,
                        color: MuMuPalette.mint.withOpacity(0.85),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Text(
                rawId.isEmpty ? '正在获取…' : formatID(rawId),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: muMuText(
                  fontSize: 19,
                  fontWeight: FontWeight.w700,
                  color: Colors.white,
                  letterSpacing: 1.0,
                  mono: true,
                ),
              ),
              const Spacer(),
              Row(
                children: [
                  Expanded(
                    child: _ghostCardButton(
                      icon: Icons.copy_rounded,
                      label: '复制 ID',
                      onTap: () async {
                        final id = rawId;
                        if (id.isEmpty || id.startsWith('正在')) return;
                        await Clipboard.setData(ClipboardData(text: id));
                        showToast('已复制本机 ID');
                      },
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _ghostCardButton(
                      icon: Icons.settings_rounded,
                      label: '安全设置',
                      onTap: () {
                        mumuSection.value = MuMuSection.tabs;
                        DesktopSettingPage.switch2page(SettingsTabKey.safety);
                      },
                    ),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _ghostCardButton({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    return SizedBox(
      height: 34,
      child: OutlinedButton.icon(
        onPressed: onTap,
        style: OutlinedButton.styleFrom(
          backgroundColor: Colors.white.withOpacity(0.08),
          side: BorderSide(color: Colors.white.withOpacity(0.12)),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 0),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
        ),
        icon: Icon(icon, size: 14, color: MuMuPalette.mint),
        label: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: muMuText(
            fontSize: 11.5,
            fontWeight: FontWeight.w600,
            color: Colors.white.withOpacity(0.92),
          ),
        ),
      ),
    );
  }

  Widget _buildPeerCard(Peer peer, String? group, VoidCallback? move) {
    final name = peer.alias.isNotEmpty
        ? peer.alias
        : peer.hostname.isNotEmpty
            ? peer.hostname
            : peer.username.isNotEmpty
                ? peer.username
                : '未命名设备';
    final subtitle = peer.hostname.isNotEmpty && peer.hostname != name
        ? peer.hostname
        : (peer.username.isNotEmpty ? peer.username : '地址簿设备');
    final statusColor = peer.online ? MuMuPalette.online : MuMuPalette.offline;
    return Container(
      padding: const EdgeInsets.fromLTRB(17, 15, 12, 13),
      decoration: BoxDecoration(
        color: MuMuPalette.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: MuMuPalette.border),
        boxShadow: const [
          BoxShadow(
            color: Color(0x121F322C),
            blurRadius: 16,
            offset: Offset(0, 7),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 42,
                height: 42,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: peer.online
                      ? const Color(0xFFE6F4EE)
                      : MuMuPalette.surfaceMuted,
                  borderRadius: BorderRadius.circular(13),
                ),
                child: peer.platform.isEmpty
                    ? const Icon(
                        Icons.desktop_windows_rounded,
                        size: 22,
                        color: MuMuPalette.teal,
                      )
                    : getPlatformImage(peer.platform, size: 27),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: muMuText(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                        color: MuMuPalette.ink,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      group == null ? subtitle : '$group · $subtitle',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: muMuText(
                        fontSize: 11.5,
                        color: MuMuPalette.inkMuted,
                      ),
                    ),
                  ],
                ),
              ),
              PopupMenuButton<String>(
                tooltip: '设备操作',
                padding: EdgeInsets.zero,
                iconSize: 19,
                color: MuMuPalette.surface,
                icon: const Icon(
                  Icons.more_horiz_rounded,
                  color: MuMuPalette.inkMuted,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                  side: const BorderSide(color: MuMuPalette.border),
                ),
                onSelected: (action) {
                  for (final mode in MuMuConnection.menu(peer)) {
                    if (mode.name == action) {
                      mode.open(context, peer.id, peer: peer);
                      return;
                    }
                  }
                  if (action == 'rename') _showDeviceDialog(peer);
                  if (action == 'group') move?.call();
                  if (action == 'delete') _confirmDeletePeer(peer);
                  if (action == 'copy') {
                    Clipboard.setData(ClipboardData(text: peer.id));
                    showToast('已复制设备 ID');
                  }
                },
                itemBuilder: (context) => [
                  _peerMenuItem(
                    'copy',
                    Icons.copy_rounded,
                    '复制设备 ID',
                  ),
                  _peerMenuItem(
                    'rename',
                    Icons.drive_file_rename_outline_rounded,
                    '编辑设备',
                  ),
                  if (move != null)
                    _peerMenuItem(
                      'group',
                      Icons.drive_file_move_outline,
                      '移至分组',
                    ),
                  const PopupMenuDivider(height: 9),
                  MuMuRelaySwitch(peer.id),
                  for (final mode in MuMuConnection.menu(peer))
                    _peerMenuItem(mode.name, mode.icon, mode.label),
                  const PopupMenuDivider(height: 9),
                  _peerMenuItem(
                    'delete',
                    Icons.delete_outline_rounded,
                    '从地址簿删除',
                    destructive: true,
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 9),
          Row(
            children: [
              Container(
                width: 7,
                height: 7,
                decoration: BoxDecoration(
                  color: statusColor,
                  shape: BoxShape.circle,
                  boxShadow: peer.online
                      ? [
                          BoxShadow(
                            color: statusColor.withOpacity(0.22),
                            blurRadius: 0,
                            spreadRadius: 2.5,
                          ),
                        ]
                      : null,
                ),
              ),
              const SizedBox(width: 7),
              Text(
                isWindows && appName == 'MuMuDesk'
                    ? gFFI.abModel.peersModel.presence.status(peer.id).label
                    : peer.online ? '在线' : '离线',
                style: muMuText(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: peer.online
                      ? const Color(0xFF27785F)
                      : MuMuPalette.inkFaint,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  formatID(peer.id),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: muMuText(
                    fontSize: 10.5,
                    color: MuMuPalette.inkMuted,
                    mono: true,
                    letterSpacing: 0.2,
                  ),
                ),
              ),
            ],
          ),
          const Spacer(),
          Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: 34,
                  child: ElevatedButton.icon(
                    onPressed: () =>
                        connectInPeerTab(context, peer, PeerTabIndex.ab),
                    style: ElevatedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    icon: const Icon(Icons.desktop_windows_rounded, size: 14),
                    label: Text(
                      '远程控制',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: muMuText(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 7),
              Expanded(
                child: SizedBox(
                  height: 34,
                  child: OutlinedButton.icon(
                    onPressed: () => connectInPeerTab(
                      context,
                      peer,
                      PeerTabIndex.ab,
                      isFileTransfer: true,
                    ),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    icon: const Icon(Icons.folder_open_rounded, size: 14),
                    label: Text(
                      '传文件',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: muMuText(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: MuMuPalette.forest,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  PopupMenuItem<String> _peerMenuItem(
    String value,
    IconData icon,
    String label, {
    bool destructive = false,
  }) {
    final color = destructive ? const Color(0xFFB8553E) : MuMuPalette.ink;
    return PopupMenuItem<String>(
      value: value,
      height: 38,
      child: Row(
        children: [
          Icon(icon, size: 17, color: color),
          const SizedBox(width: 9),
          Text(
            label,
            style: muMuText(
              fontSize: 13,
              fontWeight: FontWeight.w500,
              color: color,
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _showDeviceDialog([Peer? peer, String? suggestedId]) async {
    final editing = peer != null;
    final account = MuMuDeskCredential.currentAccount;
    final token = bind.mainGetLocalOption(key: 'access_token');
    bool sameAccount() =>
        account == MuMuDeskCredential.currentAccount &&
        token == bind.mainGetLocalOption(key: 'access_token');
    final errorKey = GlobalKey();
    var idText = peer?.id ?? suggestedId ?? '';
    var aliasText = peer?.alias ?? '';
    var password = '';
    var clearPassword = false;
    var savedId = peer?.id;
    var savedAlias = peer?.alias;
    var busy = false;
    String? error;
    final result = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) {
          void fail(String message) {
            if (!dialogContext.mounted) return;
            setDialogState(() {
              busy = false;
              error = message;
            });
            WidgetsBinding.instance.addPostFrameCallback((_) {
              final target = errorKey.currentContext;
              if (target != null) {
                Scrollable.ensureVisible(target, alignment: 1);
              }
            });
          }

          Future<void> submit() async {
            if (busy) return;
            final id = idText.replaceAll(' ', '').trim();
            final alias = aliasText.trim();
            final book = gFFI.abModel;
            if (savedId == null) {
              if (!RegExp(r'^(?:[0-9]{6,16}|[A-Za-z][A-Za-z0-9_-]{5,15})$')
                  .hasMatch(id)) {
                fail('请输入 6–16 位数字 ID，或以字母开头的自定义 ID');
                return;
              }
              if (book.currentAbPeers.any((p) => p.id == id)) {
                fail('该设备已在地址簿中，请选择编辑设备');
                return;
              }
            }
            final credential = MuMuDeskCredential.forDevice(id);
            if (!sameAccount() ||
                !book.current.initialized ||
                book.current.abPulling ||
                (savedId != null &&
                    !book.currentAbPeers.any((p) => p.id == id))) {
              fail('地址簿尚未就绪或设备已移除，请刷新信息后重试');
              return;
            }
            if ((password.isNotEmpty || clearPassword) && credential == null) {
              fail('本机凭据管理器不可用，请在 Windows 客户端登录后保存密码');
              return;
            }
            if (password.length > 1280) {
              fail('连接密码过长，无法保存在 Windows 凭据管理器');
              return;
            }
            setDialogState(() {
              busy = true;
              error = null;
            });
            try {
              if (savedId == null) {
                final err = await book.addIdToCurrent(id, alias, '', [], '');
                if (err != null) {
                  fail(book.currentAbPushError.value.isNotEmpty
                      ? book.currentAbPushError.value
                      : '设备同步失败，请检查网络和登录状态后重试');
                  return;
                }
              } else if (alias != savedAlias &&
                  !await book.changeAlias(id: id, alias: alias)) {
                fail(book.currentAbPushError.value.isNotEmpty
                    ? book.currentAbPushError.value
                    : '备注同步失败，请检查网络和登录状态后重试');
                return;
              }
              savedId = id;
              savedAlias = alias;
              if (!sameAccount()) {
                fail('登录状态已变化，请重新打开地址簿');
                return;
              }
              if (clearPassword) {
                await book.passwordSync.remove(id);
              } else if (password.isNotEmpty) {
                await book.passwordSync.save(id, password);
              }
              if (!sameAccount()) {
                fail('登录状态已变化，请重新打开地址簿');
                return;
              }
              if (dialogContext.mounted) Navigator.of(dialogContext).pop(true);
            } on PasswordSyncError catch (e) {
              fail('设备信息已保存。${e.message}');
            } catch (_) {
              fail('保存未完成，请检查地址簿和本机凭据管理器后重试');
            }
          }

          return PopScope(
            canPop: !busy,
            child: _muMuDialogShell(
              title: editing ? '编辑设备' : '添加设备',
              subtitle: gFFI.abModel.passwordSync.enabled
                  ? '设备 ID 和备注随账号同步，连接密码会加密同步。'
                  : '设备 ID 和备注随账号同步，连接密码只保存在本机。',
              icon: editing ? Icons.edit_rounded : Icons.add_to_queue_rounded,
              width: 440,
              actions: Wrap(
                alignment: WrapAlignment.end,
                spacing: 10,
                runSpacing: 8,
                children: [
                  OutlinedButton(
                    onPressed: busy
                        ? null
                        : () => Navigator.of(dialogContext).pop(false),
                    child: const Text('取消'),
                  ),
                  ElevatedButton(
                    onPressed: busy ? null : submit,
                    child: Text(busy ? '保存中…' : '保存设备'),
                  ),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _dialogFieldLabel('设备 ID'),
                  TextFormField(
                    initialValue: idText,
                    readOnly: savedId != null || busy,
                    autofocus: !editing,
                    style: muMuText(fontSize: 14, mono: true),
                    decoration: const InputDecoration(
                      hintText: '输入数字 ID 或自定义 ID',
                    ),
                    textInputAction: TextInputAction.next,
                    onChanged: (text) => idText = text,
                  ),
                  const SizedBox(height: 12),
                  _dialogFieldLabel('备注名'),
                  TextFormField(
                    initialValue: aliasText,
                    readOnly: busy,
                    autofocus: editing,
                    style: muMuText(fontSize: 14),
                    decoration: const InputDecoration(
                      hintText: '选填，例如办公室电脑',
                    ),
                    textInputAction: TextInputAction.next,
                    onChanged: (text) => aliasText = text,
                  ),
                  const SizedBox(height: 12),
                  _dialogFieldLabel('连接密码'),
                  TextFormField(
                    key: ValueKey(clearPassword),
                    readOnly: busy || clearPassword,
                    obscureText: true,
                    autocorrect: false,
                    enableSuggestions: false,
                    enableIMEPersonalizedLearning: false,
                    style: muMuText(fontSize: 14),
                    decoration: InputDecoration(
                      hintText: clearPassword
                          ? '保存后移除地址簿密码'
                          : savedId == null
                          ? '选填，保存后下次连接自动使用'
                          : '留空保留原密码，输入新密码可替换',
                      suffixIcon:
                          const Icon(Icons.lock_outline_rounded, size: 18),
                    ),
                    onChanged: (text) => password = text,
                    onFieldSubmitted: (_) => submit(),
                  ),
                  if (editing && isWindows)
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      controlAffinity: ListTileControlAffinity.leading,
                      value: clearPassword,
                      title: Text(gFFI.abModel.passwordSync.enabled
                          ? '删除本机和云端的该设备地址簿密码'
                          : '删除本机的该设备地址簿密码'),
                      subtitle: clearPassword
                          ? const Text('保留设备与备注。原生“记住密码”单独管理。')
                          : null,
                      onChanged: busy ? null : (value) => setDialogState(() {
                        password = '';
                        clearPassword = value == true;
                      }),
                    ),
                  if (error != null) ...[
                    const SizedBox(height: 12),
                    KeyedSubtree(key: errorKey, child: _dialogError(error!)),
                  ],
                ],
              ),
            ),
          );
        },
      ),
    );
    password = '';
    if (mounted && result == true) {
      showToast(clearPassword ? '已移除地址簿密码' : editing ? '设备信息已更新' : '设备已添加到地址簿');
    }
  }

  Future<void> _confirmDeletePeer(Peer peer) async {
    final token = bind.mainGetLocalOption(key: 'access_token');
    final name = peer.alias.isNotEmpty
        ? peer.alias
        : peer.hostname.isNotEmpty
            ? peer.hostname
            : formatID(peer.id);
    final confirmed = await _showMuMuConfirmDialog(
      context,
      title: '删除设备',
      message: '确定移除“$name”及本机和云端保存的连接密码吗？当前连接不会中断。',
      confirmLabel: '删除设备',
      destructive: true,
    );
    if (confirmed != true ||
        token != bind.mainGetLocalOption(key: 'access_token')) return;
    final ok = await gFFI.abModel.deletePeers([peer.id]);
    if (!mounted) return;
    if (!ok) {
      final error = gFFI.abModel.currentAbPushError.value;
      showToast(error.isEmpty ? '删除失败，请稍后重试' : error);
    } else {
      showToast('已从地址簿移除');
    }
  }

  Widget _dialogFieldLabel(String label) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 7),
      child: Text(
        label,
        style: muMuText(
          fontSize: 12.5,
          fontWeight: FontWeight.w700,
          color: MuMuPalette.ink,
        ),
      ),
    );
  }

  Widget _dialogError(String message) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: MuMuPalette.coralSoft,
        borderRadius: BorderRadius.circular(11),
      ),
      child: Text(
        message,
        style: muMuText(
          fontSize: 12,
          color: const Color(0xFF9E4530),
          height: 1.4,
        ),
      ),
    );
  }

  Widget _muMuDialogShell({
    required String title,
    required String subtitle,
    required IconData icon,
    required double width,
    required Widget child,
    required Widget actions,
  }) {
    final compact =
        MediaQuery.sizeOf(context).height <= kMuMuMainWindowMinSize.height;
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding:
          EdgeInsets.symmetric(horizontal: 24, vertical: compact ? 12 : 24),
      child: Container(
        width: width,
        padding:
            EdgeInsets.symmetric(horizontal: 24, vertical: compact ? 16 : 22),
        decoration: BoxDecoration(
          color: MuMuPalette.surface,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: MuMuPalette.border),
          boxShadow: const [
            BoxShadow(
              color: Color(0x3322352F),
              blurRadius: 36,
              offset: Offset(0, 16),
            ),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: MuMuPalette.amberSoft,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(icon, size: 20, color: MuMuPalette.amber),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: muMuText(
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                          color: MuMuPalette.ink,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: muMuText(
                          fontSize: 11.5,
                          color: MuMuPalette.inkMuted,
                          height: 1.45,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            SizedBox(height: compact ? 12 : 18),
            Flexible(
              child: SingleChildScrollView(
                primary: false,
                child: child,
              ),
            ),
            SizedBox(height: compact ? 12 : 18),
            actions,
          ],
        ),
      ),
    );
  }
}

Future<bool?> _showMuMuConfirmDialog(
  BuildContext context, {
  required String title,
  required String message,
  required String confirmLabel,
  bool destructive = false,
}) {
  return showDialog<bool>(
    context: context,
    builder: (dialogContext) {
      return Dialog(
        backgroundColor: Colors.transparent,
        elevation: 0,
        child: Container(
          width: 380,
          padding: const EdgeInsets.fromLTRB(24, 24, 24, 20),
          decoration: BoxDecoration(
            color: MuMuPalette.surface,
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: MuMuPalette.border),
            boxShadow: const [
              BoxShadow(
                color: Color(0x3322352F),
                blurRadius: 36,
                offset: Offset(0, 16),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                title,
                style: muMuText(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  color: MuMuPalette.ink,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                message,
                style: muMuText(
                  fontSize: 13,
                  color: MuMuPalette.inkMuted,
                  height: 1.6,
                ),
              ),
              const SizedBox(height: 22),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  SizedBox(
                    height: 40,
                    child: OutlinedButton(
                      onPressed: () => Navigator.of(dialogContext).pop(false),
                      child: Text(
                        '取消',
                        style: muMuText(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: MuMuPalette.ink,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  SizedBox(
                    height: 40,
                    child: ElevatedButton(
                      onPressed: () => Navigator.of(dialogContext).pop(true),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: destructive
                            ? const Color(0xFFC35A45)
                            : MuMuPalette.teal,
                        foregroundColor: Colors.white,
                      ),
                      child: Text(
                        confirmLabel,
                        style: muMuText(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    },
  );
}
