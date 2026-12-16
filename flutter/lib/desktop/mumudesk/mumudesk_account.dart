import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart' hide Dialog;
import 'package:flutter_hbb/common/formatter/id_formatter.dart';
import 'package:flutter_hbb/common/hbbs/hbbs.dart';
import 'package:flutter_hbb/common/widgets/peer_card.dart';
import 'package:flutter_hbb/desktop/pages/desktop_setting_page.dart';
import 'package:flutter_hbb/models/peer_model.dart';
import 'package:flutter_hbb/models/peer_tab_model.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/models/user_model.dart';
import 'package:get/get.dart';
import 'package:url_launcher/url_launcher_string.dart';

import 'mumudesk_nav.dart';
import 'mumudesk_theme.dart';

const String _kAccountRegisterUrl = 'https://desk.521015.xyz/register';
const String _kAccountCenterUrl = 'https://desk.521015.xyz';

enum _LoginStep { credentials, code }

class MuMuDeskAccountPage extends StatefulWidget {
  const MuMuDeskAccountPage({Key? key}) : super(key: key);

  @override
  State<MuMuDeskAccountPage> createState() => _MuMuDeskAccountPageState();
}

class _MuMuDeskAccountPageState extends State<MuMuDeskAccountPage> {
  final _usernameController = TextEditingController();
  final _passwordController = TextEditingController();
  final _codeController = TextEditingController();
  final _passwordFocus = FocusNode();
  final _codeFocus = FocusNode();

  Timer? _onlineTimer;
  Worker? _loginWorker;
  bool _busy = false;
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
        _error = null;
        _refreshOnlineStates();
      }
      setState(() {});
    });
    _onlineTimer = Timer.periodic(
      const Duration(seconds: 15),
      (_) => _refreshOnlineStates(),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) => _refreshOnlineStates());
  }

  @override
  void dispose() {
    _onlineTimer?.cancel();
    _loginWorker?.dispose();
    _usernameController.dispose();
    _passwordController.dispose();
    _codeController.dispose();
    _passwordFocus.dispose();
    _codeFocus.dispose();
    super.dispose();
  }

  void _refreshOnlineStates() {
    if (!gFFI.userModel.isLogin) return;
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
    if (resp.access_token == null || resp.access_token!.isEmpty) {
      if (mounted) {
        setState(() => _error = '登录失败：服务器未返回登录凭据');
      }
      return;
    }
    await bind.mainSetLocalOption(
        key: 'access_token', value: resp.access_token!);
    await bind.mainSetLocalOption(
        key: 'user_info', value: jsonEncode(resp.user ?? {}));
    gFFI.userModel.startAccountReporting();
    await UserModel.updateOtherModels();
    if (!mounted) return;
    _passwordController.clear();
    _codeController.clear();
    setState(() {
      _step = _LoginStep.credentials;
      _secret = null;
      _error = null;
      _busy = false;
    });
    _refreshOnlineStates();
    showToast('登录成功');
  }

  Future<void> _submitCredentials() async {
    if (_busy) return;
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
      ));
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
      ));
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

  Future<void> _openUrl(String url) async {
    try {
      await launchUrlString(url, mode: LaunchMode.externalApplication);
    } catch (_) {
      showToast('无法打开浏览器，请手动访问 $url');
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
        final horizontal = constraints.maxWidth >= 1100 ? 48.0 : 22.0;
        return SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
              horizontal, wide ? 34 : 14, horizontal, wide ? 40 : 14),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1000),
              child: wide
                  ? Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(flex: 5, child: _buildBrandPanel()),
                        const SizedBox(width: 26),
                        Expanded(flex: 6, child: _buildLoginCard()),
                      ],
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _buildCompactBrandHeader(),
                        const SizedBox(height: 10),
                        _buildLoginCard(compact: true),
                      ],
                    ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildCompactBrandHeader() {
    return Row(
      children: [
        const MuMuBrandMark(size: 34, padding: 4, radius: 11),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                kMuMuAppDisplayName,
                style: muMuText(
                  fontSize: 19,
                  fontWeight: FontWeight.w800,
                  color: MuMuPalette.ink,
                  letterSpacing: -0.3,
                  height: 1.15,
                ),
              ),
              const SizedBox(height: 1),
              Text(
                '登录账号，让常用设备跟着你走 · 账号服务 desk.521015.xyz',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: muMuText(
                  fontSize: 10.5,
                  color: MuMuPalette.inkMuted,
                ),
              ),
            ],
          ),
        ),
      ],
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
                '复用 RustDesk 端到端加密与自有中转服务。',
              ),
              const SizedBox(height: 30),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: Colors.white.withOpacity(0.08),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: Colors.white.withOpacity(0.08)),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.dns_outlined,
                      size: 14,
                      color: MuMuPalette.mint,
                    ),
                    const SizedBox(width: 7),
                    Flexible(
                      child: Text(
                        '账号服务  desk.521015.xyz',
                        style: muMuText(
                          fontSize: 11.5,
                          color: MuMuPalette.mint.withOpacity(0.82),
                          mono: true,
                        ),
                      ),
                    ),
                  ],
                ),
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

  Widget _buildLoginCard({bool compact = false}) {
    final codeStep = _step == _LoginStep.code;
    return Container(
      padding: compact
          ? const EdgeInsets.fromLTRB(20, 15, 20, 13)
          : const EdgeInsets.fromLTRB(30, 30, 30, 28),
      decoration: BoxDecoration(
        color: MuMuPalette.surface,
        borderRadius: BorderRadius.circular(compact ? 20 : 28),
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
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      codeStep ? '安全验证' : '登录$kMuMuAppDisplayName',
                      style: muMuText(
                        fontSize: compact ? 18 : 22,
                        fontWeight: FontWeight.w800,
                        color: MuMuPalette.ink,
                        letterSpacing: -0.3,
                      ),
                    ),
                    SizedBox(height: compact ? 3 : 5),
                    Text(
                      codeStep
                          ? (_isEmailCode
                              ? '请输入发送到邮箱的 6 位验证码'
                              : '请输入身份验证器中的 6 位动态码')
                          : '使用注册的$kMuMuAppDisplayName账号登录，同步设备与地址簿',
                      style: muMuText(
                        fontSize: compact ? 11.5 : 12.5,
                        color: MuMuPalette.inkMuted,
                        height: compact ? 1.35 : 1.5,
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                width: compact ? 32 : 40,
                height: compact ? 32 : 40,
                decoration: BoxDecoration(
                  color: MuMuPalette.amberSoft.withOpacity(0.75),
                  borderRadius: BorderRadius.circular(compact ? 10 : 13),
                ),
                child: Icon(
                  codeStep
                      ? Icons.mark_email_read_outlined
                      : Icons.lock_open_rounded,
                  size: compact ? 17 : 20,
                  color: MuMuPalette.amber,
                ),
              ),
            ],
          ),
          SizedBox(height: compact ? 12 : 24),
          if (_error != null) ...[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
              decoration: BoxDecoration(
                color: MuMuPalette.coralSoft,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: MuMuPalette.coral.withOpacity(0.25),
                ),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(
                    Icons.error_outline_rounded,
                    size: 17,
                    color: Color(0xFFB8553E),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _error!,
                      style: muMuText(
                        fontSize: 12.5,
                        color: const Color(0xFF9E4530),
                        height: 1.4,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            SizedBox(height: compact ? 10 : 16),
          ],
          if (!codeStep)
            ..._credentialFields(compact: compact)
          else
            ..._codeFields(compact: compact),
          SizedBox(height: compact ? 8 : 22),
          if (!codeStep) ...[
            Row(
              children: [
                SizedBox(
                  width: 20,
                  height: 20,
                  child: Checkbox(
                    value: _remember,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    visualDensity: VisualDensity.compact,
                    onChanged: (value) =>
                        setState(() => _remember = value ?? true),
                  ),
                ),
                const SizedBox(width: 6),
                GestureDetector(
                  onTap: () => setState(() => _remember = !_remember),
                  child: Text(
                    '记住登录状态',
                    style: muMuText(
                      fontSize: 12,
                      color: MuMuPalette.inkMuted,
                    ),
                  ),
                ),
                const Spacer(),
                TextButton(
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    minimumSize: const Size(0, 30),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  onPressed: () => _openUrl(_kAccountCenterUrl),
                  child: Text(
                    '账号中心',
                    style: muMuText(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: MuMuPalette.teal,
                    ),
                  ),
                ),
              ],
            ),
            SizedBox(height: compact ? 2 : 8),
            _primaryButton(
              label: _busy ? '登录中…' : '登录',
              icon: Icons.login_rounded,
              busy: _busy,
              compact: compact,
              onPressed: _busy ? null : _submitCredentials,
            ),
            SizedBox(height: compact ? 10 : 22),
            Container(height: 1, color: MuMuPalette.border),
            SizedBox(height: compact ? 8 : 18),
            if (compact)
              Container(
                padding: const EdgeInsets.fromLTRB(11, 8, 8, 8),
                decoration: BoxDecoration(
                  color: MuMuPalette.cream,
                  borderRadius: BorderRadius.circular(13),
                  border: Border.all(color: MuMuPalette.border),
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.person_add_alt_1_rounded,
                      size: 16,
                      color: MuMuPalette.teal,
                    ),
                    const SizedBox(width: 7),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            '还没有账号？',
                            style: muMuText(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: MuMuPalette.ink,
                            ),
                          ),
                          Text(
                            '浏览器注册，完成后回客户端登录',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: muMuText(
                              fontSize: 10.5,
                              color: MuMuPalette.inkMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 6),
                    SizedBox(
                      height: 28,
                      child: OutlinedButton(
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          minimumSize: const Size(0, 28),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          side:
                              const BorderSide(color: MuMuPalette.borderStrong),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(9),
                          ),
                        ),
                        onPressed: () => _openUrl(_kAccountRegisterUrl),
                        child: Text(
                          '浏览器注册',
                          style: muMuText(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: MuMuPalette.forest,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              )
            else
              Container(
                padding: const EdgeInsets.fromLTRB(16, 15, 16, 15),
                decoration: BoxDecoration(
                  color: MuMuPalette.cream,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: MuMuPalette.border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(
                          Icons.person_add_alt_1_rounded,
                          size: 17,
                          color: MuMuPalette.teal,
                        ),
                        const SizedBox(width: 8),
                        Text(
                          '还没有账号？',
                          style: muMuText(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: MuMuPalette.ink,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 5),
                    Text(
                      '点击下方按钮会在浏览器打开注册页，完成邮箱验证码和人机验证并注册后，回到客户端登录。注册需要邀请码。',
                      style: muMuText(
                        fontSize: 11.5,
                        color: MuMuPalette.inkMuted,
                        height: 1.55,
                      ),
                    ),
                    const SizedBox(height: 11),
                    SizedBox(
                      width: double.infinity,
                      height: 38,
                      child: OutlinedButton.icon(
                        onPressed: () => _openUrl(_kAccountRegisterUrl),
                        icon: const Icon(Icons.mail_outline_rounded, size: 16),
                        label: Text(
                          '打开浏览器注册',
                          style: muMuText(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: MuMuPalette.forest,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
          ] else ...[
            _primaryButton(
              label: _busy ? '验证中…' : '验证并登录',
              icon: Icons.verified_user_outlined,
              busy: _busy,
              compact: compact,
              onPressed: _busy ? null : _submitCode,
            ),
            SizedBox(height: compact ? 6 : 12),
            SizedBox(
              height: compact ? 32 : 40,
              child: TextButton.icon(
                onPressed: _busy ? null : _backToCredentials,
                icon: const Icon(Icons.arrow_back_rounded, size: 16),
                label: Text(
                  '返回重新登录',
                  style: muMuText(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: MuMuPalette.inkMuted,
                  ),
                ),
              ),
            ),
          ],
          SizedBox(height: compact ? 7 : 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(
                Icons.shield_outlined,
                size: 12,
                color: MuMuPalette.inkFaint,
              ),
              const SizedBox(width: 5),
              Flexible(
                child: Text(
                  '密码仅用于 HTTPS 登录，不会保存在地址簿或日志中',
                  textAlign: TextAlign.center,
                  style: muMuText(
                    fontSize: compact ? 10 : 10.5,
                    color: MuMuPalette.inkFaint,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  List<Widget> _credentialFields({bool compact = false}) {
    return [
      Text(
        '邮箱 / 用户名',
        style: muMuText(
          fontSize: 12,
          fontWeight: FontWeight.w700,
          color: MuMuPalette.ink,
        ),
      ),
      SizedBox(height: compact ? 4 : 7),
      TextField(
        controller: _usernameController,
        textInputAction: TextInputAction.next,
        autofillHints: const [AutofillHints.username],
        style: muMuText(fontSize: 14),
        decoration: InputDecoration(
          hintText: '注册时使用的邮箱',
          prefixIcon: const Icon(
            Icons.person_outline_rounded,
            size: 19,
            color: MuMuPalette.inkMuted,
          ),
        ),
        onSubmitted: (_) => _passwordFocus.requestFocus(),
      ),
      SizedBox(height: compact ? 9 : 16),
      Text(
        '密码',
        style: muMuText(
          fontSize: 12,
          fontWeight: FontWeight.w700,
          color: MuMuPalette.ink,
        ),
      ),
      SizedBox(height: compact ? 4 : 7),
      TextField(
        controller: _passwordController,
        focusNode: _passwordFocus,
        obscureText: _obscurePassword,
        textInputAction: TextInputAction.done,
        autofillHints: const [AutofillHints.password],
        style: muMuText(fontSize: 14),
        decoration: InputDecoration(
          hintText: '请输入登录密码',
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
        onChanged: (_) {
          if (_error != null) setState(() => _error = null);
        },
        onSubmitted: (_) => _submitCredentials(),
      ),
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

  Widget _buildMyDevices() {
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
                              '${gFFI.abModel.peersModel.peers.length} 台',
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
            const SizedBox(width: 12),
            Wrap(
              spacing: 8,
              children: [
                _outlineAction(
                  icon: Icons.sync_rounded,
                  label: '刷新在线状态',
                  onTap: () {
                    _refreshOnlineStates();
                    showToast('正在刷新设备在线状态');
                  },
                ),
                _filledAction(
                  icon: Icons.add_rounded,
                  label: '添加设备',
                  onTap: _showAddDeviceDialog,
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 15),
        AnimatedBuilder(
          animation: gFFI.abModel.peersModel,
          builder: (context, _) {
            final peers = List<Peer>.from(gFFI.abModel.peersModel.peers)
              ..sort((a, b) {
                if (a.online != b.online) return a.online ? -1 : 1;
                return a.getId().compareTo(b.getId());
              });
            return LayoutBuilder(
              builder: (context, constraints) {
                final columns = constraints.maxWidth >= 980
                    ? 3
                    : constraints.maxWidth >= 640
                        ? 2
                        : 1;
                return GridView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: peers.length + 1,
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: columns,
                    mainAxisExtent: 176,
                    crossAxisSpacing: 15,
                    mainAxisSpacing: 15,
                  ),
                  itemBuilder: (context, index) {
                    if (index == 0) return _buildLocalDeviceCard();
                    return _buildPeerCard(peers[index - 1]);
                  },
                );
              },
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
        final online = status == 1;
        final connecting = status == 0;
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
                                      : '本机服务未就绪',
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

  Widget _buildPeerCard(Peer peer) {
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
                      subtitle,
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
                  if (action == 'rename') _showRenameDialog(peer);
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
                    '重命名 / 备注',
                  ),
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
                peer.online ? '在线' : '离线',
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

  Future<void> _showAddDeviceDialog() async {
    final idController = TextEditingController();
    final aliasController = TextEditingController();
    final passwordController = TextEditingController();
    final noteController = TextEditingController();
    final result = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        var busy = false;
        String? error;
        return StatefulBuilder(
          builder: (context, setDialogState) {
            Future<void> submit() async {
              if (busy) return;
              final id = idController.text.replaceAll(' ', '').trim();
              if (id.isEmpty) {
                setDialogState(() => error = '请输入设备 ID');
                return;
              }
              if (!RegExp(r'^[A-Za-z0-9_-]{6,16}$').hasMatch(id)) {
                setDialogState(() => error = '请输入 6–16 位设备 ID（字母、数字、下划线或短横线）');
                return;
              }
              setDialogState(() {
                busy = true;
                error = null;
              });
              final err = await gFFI.abModel.addIdToCurrent(
                id,
                aliasController.text.trim(),
                passwordController.text,
                <dynamic>[],
                noteController.text.trim(),
              );
              if (!mounted) return;
              if (err != null) {
                setDialogState(() {
                  busy = false;
                  error = '保存失败：$err';
                });
                return;
              }
              if (dialogContext.mounted) {
                Navigator.of(dialogContext).pop(true);
              }
            }

            return _muMuDialogShell(
              title: '添加设备到地址簿',
              subtitle: '填写对方设备 ID，登录状态下会同步到你的$kMuMuAppDisplayName账号。',
              icon: Icons.add_to_queue_rounded,
              width: 440,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (error != null) ...[
                    _dialogError(error!),
                    const SizedBox(height: 12),
                  ],
                  _dialogFieldLabel('设备 ID *'),
                  TextField(
                    controller: idController,
                    autofocus: true,
                    style: muMuText(fontSize: 14, mono: true),
                    decoration: const InputDecoration(
                      hintText: '例如 123456789',
                    ),
                    onChanged: (_) {
                      if (error != null) setDialogState(() => error = null);
                    },
                  ),
                  const SizedBox(height: 13),
                  _dialogFieldLabel('备注名称'),
                  TextField(
                    controller: aliasController,
                    style: muMuText(fontSize: 14),
                    decoration: const InputDecoration(
                      hintText: '例如 公司电脑（可选）',
                    ),
                  ),
                  const SizedBox(height: 13),
                  _dialogFieldLabel('连接密码'),
                  TextField(
                    controller: passwordController,
                    obscureText: true,
                    style: muMuText(fontSize: 14),
                    decoration: const InputDecoration(
                      hintText: '保存对方固定密码（可选）',
                    ),
                  ),
                  const SizedBox(height: 13),
                  _dialogFieldLabel('备注'),
                  TextField(
                    controller: noteController,
                    style: muMuText(fontSize: 14),
                    decoration: const InputDecoration(
                      hintText: '补充说明（可选）',
                    ),
                  ),
                  const SizedBox(height: 22),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      SizedBox(
                        height: 40,
                        child: OutlinedButton(
                          onPressed: busy
                              ? null
                              : () => Navigator.of(dialogContext).pop(false),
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
                          onPressed: busy ? null : submit,
                          child: Text(
                            busy ? '保存中…' : '保存设备',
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
            );
          },
        );
      },
    );
    if (result == true) {
      showToast('设备已添加到地址簿');
    }
  }

  Future<void> _showRenameDialog(Peer peer) async {
    final aliasController = TextEditingController(text: peer.alias);
    final noteController = TextEditingController(text: peer.note);
    final result = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        var busy = false;
        String? error;
        return StatefulBuilder(
          builder: (context, setDialogState) {
            Future<void> submit() async {
              if (busy) return;
              setDialogState(() {
                busy = true;
                error = null;
              });
              final alias = aliasController.text.trim();
              final note = noteController.text.trim();
              final okAlias = alias == peer.alias
                  ? true
                  : await gFFI.abModel.changeAlias(id: peer.id, alias: alias);
              final okNote = note == peer.note
                  ? true
                  : await gFFI.abModel.changeNote(id: peer.id, note: note);
              if (!mounted) return;
              if (!okAlias || !okNote) {
                setDialogState(() {
                  busy = false;
                  error = '保存失败，请稍后重试';
                });
                return;
              }
              if (dialogContext.mounted) {
                Navigator.of(dialogContext).pop(true);
              }
            }

            return _muMuDialogShell(
              title: '编辑设备信息',
              subtitle: formatID(peer.id),
              icon: Icons.edit_rounded,
              width: 420,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (error != null) ...[
                    _dialogError(error!),
                    const SizedBox(height: 12),
                  ],
                  _dialogFieldLabel('备注名称'),
                  TextField(
                    controller: aliasController,
                    autofocus: true,
                    style: muMuText(fontSize: 14),
                    decoration: const InputDecoration(
                      hintText: '留空则显示主机名',
                    ),
                  ),
                  const SizedBox(height: 13),
                  _dialogFieldLabel('备注'),
                  TextField(
                    controller: noteController,
                    style: muMuText(fontSize: 14),
                    decoration: const InputDecoration(
                      hintText: '补充说明（可选）',
                    ),
                  ),
                  const SizedBox(height: 22),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      SizedBox(
                        height: 40,
                        child: OutlinedButton(
                          onPressed: busy
                              ? null
                              : () => Navigator.of(dialogContext).pop(false),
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
                          onPressed: busy ? null : submit,
                          child: Text(
                            busy ? '保存中…' : '保存修改',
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
            );
          },
        );
      },
    );
    if (result == true) {
      showToast('设备信息已更新');
    }
  }

  Future<void> _confirmDeletePeer(Peer peer) async {
    final name = peer.alias.isNotEmpty
        ? peer.alias
        : peer.hostname.isNotEmpty
            ? peer.hostname
            : formatID(peer.id);
    final confirmed = await _showMuMuConfirmDialog(
      context,
      title: '删除设备',
      message: '确定从地址簿移除“$name”吗？不会卸载对方设备，也不会断开正在进行的远控。',
      confirmLabel: '删除设备',
      destructive: true,
    );
    if (confirmed != true) return;
    final ok = await gFFI.abModel.deletePeers([peer.id]);
    if (mounted) {
      showToast(ok ? '已从地址簿移除' : '删除失败，请稍后重试');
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
  }) {
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.all(24),
      child: Container(
        width: width,
        padding: const EdgeInsets.fromLTRB(24, 22, 24, 22),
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
            const SizedBox(height: 18),
            child,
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
