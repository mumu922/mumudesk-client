import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart' hide Dialog;
import 'package:flutter_hbb/common/widgets/dialog.dart' show changeIdDialog;
import 'package:flutter_hbb/common/formatter/id_formatter.dart';
import 'package:flutter_hbb/common/widgets/peer_card.dart';
import 'package:flutter_hbb/desktop/pages/desktop_setting_page.dart';
import 'package:flutter_hbb/models/peer_model.dart';
import 'package:flutter_hbb/models/peer_tab_model.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/models/server_model.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:get/get.dart';

import 'mumudesk_nav.dart';
import 'mumudesk_theme.dart';

class MumuDeskHomePage extends StatefulWidget {
  final RxBool svcStopped;

  const MumuDeskHomePage({
    Key? key,
    required this.svcStopped,
  }) : super(key: key);

  @override
  State<MumuDeskHomePage> createState() => _MumuDeskHomePageState();
}

class _MumuDeskHomePageState extends State<MumuDeskHomePage> {
  final _connectController = TextEditingController();
  final _connectFocusNode = FocusNode();
  Timer? _onlineTimer;
  bool _connectFocused = false;

  @override
  void initState() {
    super.initState();
    _connectFocusNode.addListener(_handleFocusChanged);
    _connectController.addListener(_handleInputChanged);
    gFFI.abModel.peersModel.addListener(_handlePeersChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final lastRemoteId = await bind.mainGetLastRemoteId();
      if (!mounted ||
          _connectController.text.isNotEmpty ||
          lastRemoteId.isEmpty) {
        return;
      }
      _connectController.text = formatID(lastRemoteId);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _refreshOnlineStates());
    _onlineTimer = Timer.periodic(
      const Duration(seconds: 15),
      (_) => _refreshOnlineStates(),
    );
  }

  @override
  void dispose() {
    _onlineTimer?.cancel();
    gFFI.abModel.peersModel.removeListener(_handlePeersChanged);
    _connectController.removeListener(_handleInputChanged);
    _connectFocusNode.removeListener(_handleFocusChanged);
    _connectController.dispose();
    _connectFocusNode.dispose();
    super.dispose();
  }

  void _handleFocusChanged() {
    if (_connectFocused != _connectFocusNode.hasFocus) {
      setState(() => _connectFocused = _connectFocusNode.hasFocus);
    }
  }

  void _handleInputChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  void _handlePeersChanged() {
    if (gFFI.abModel.peersModel.event == UpdateEvent.load) {
      _refreshOnlineStates();
    }
  }

  void _refreshOnlineStates() {
    if (!gFFI.userModel.isLogin) {
      return;
    }
    final ids = <String>[];
    final seen = <String>{};
    for (final peer in gFFI.abModel.peersModel.peers) {
      if (peer.id.isNotEmpty && seen.add(peer.id)) {
        ids.add(peer.id);
      }
    }
    if (ids.isNotEmpty) {
      bind.queryOnlines(ids: ids);
    }
  }

  Future<void> _copyText(String text, String message) async {
    if (text.isEmpty) {
      return;
    }
    await Clipboard.setData(ClipboardData(text: text));
    showToast(message);
  }

  Future<void> _connect({
    bool isFileTransfer = false,
    bool isViewCamera = false,
    bool isTerminal = false,
    bool isTcpTunneling = false,
    bool requestApproval = false,
  }) async {
    final id = _connectController.text.replaceAll(' ', '').trim();
    if (id.isEmpty) {
      _connectFocusNode.requestFocus();
      showToast('请先输入对方的设备 ID');
      return;
    }
    await connect(
      context,
      id,
      isFileTransfer: isFileTransfer,
      isViewCamera: isViewCamera,
      isTerminal: isTerminal,
      isTcpTunneling: isTcpTunneling,
      loginMethod: requestApproval ? 'request-approval' : '',
    );
  }

  Future<void> _startService() async {
    await start_service(true);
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
            Color(0xFFF2EADF),
          ],
        ),
      ),
      child: Stack(
        children: [
          const Positioned.fill(
            child: IgnorePointer(
              child: CustomPaint(painter: _HomeBackdropPainter()),
            ),
          ),
          LayoutBuilder(
            builder: (context, constraints) {
              final horizontal = constraints.maxWidth >= 1220
                  ? 36.0
                  : constraints.maxWidth >= 700
                      ? 24.0
                      : 18.0;
              return SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(
                  horizontal,
                  14,
                  horizontal,
                  16,
                ),
                child: Align(
                  alignment: Alignment.topCenter,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 1160),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _HomeHeader(svcStopped: widget.svcStopped),
                        const SizedBox(height: 12),
                        _HeroSection(
                          svcStopped: widget.svcStopped,
                          connectController: _connectController,
                          connectFocusNode: _connectFocusNode,
                          connectFocused: _connectFocused,
                          onClearInput: () => _connectController.clear(),
                          onConnect: _connect,
                          onCopyId: () => _copyText(
                            gFFI.serverModel.serverId.text,
                            '已复制本机 ID',
                          ),
                          onCopyPassword: () => _copyText(
                            gFFI.serverModel.serverPasswd.text,
                            '已复制密码',
                          ),
                          onRefreshPassword: () =>
                              bind.mainUpdateTemporaryPassword(),
                          onOpenSafetySettings: () =>
                              DesktopSettingPage.switch2page(
                            SettingsTabKey.safety,
                          ),
                          onStartService: _startService,
                        ),
                        const SizedBox(height: 14),
                        _AddressBookSection(
                          onLogin: () async {
                            mumuSection.value = MuMuSection.account;
                            return true;
                          },
                          onManage: _showAddressBookManager,
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  Future<void> _showAddressBookManager() async {
    mumuSection.value = MuMuSection.account;
  }
}

class _HomeHeader extends StatelessWidget {
  final RxBool svcStopped;

  const _HomeHeader({Key? key, required this.svcStopped}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          width: 32,
          height: 32,
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            color: MuMuPalette.amberSoft.withOpacity(0.9),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: MuMuPalette.amber.withOpacity(0.16)),
          ),
          child: SvgPicture.asset('assets/icon.svg'),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '远程控制',
                style: muMuText(
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                  color: MuMuPalette.ink,
                  height: 1.15,
                  letterSpacing: -0.4,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                '输入对方设备 ID 即可连接，或分享本机 ID 让对方控制。',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: muMuText(
                  fontSize: 11,
                  color: MuMuPalette.inkMuted,
                  height: 1.35,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 10),
        _ServiceStatusPill(svcStopped: svcStopped),
      ],
    );
  }
}

class _ServiceStatusPill extends StatelessWidget {
  final RxBool svcStopped;

  const _ServiceStatusPill({Key? key, required this.svcStopped})
      : super(key: key);

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: gFFI.serverModel,
      builder: (context, _) => Obx(() {
        final visual = _serviceVisual(svcStopped.value);
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: MuMuPalette.surface.withOpacity(0.9),
            borderRadius: BorderRadius.circular(99),
            border: Border.all(color: MuMuPalette.border),
            boxShadow: const [
              BoxShadow(
                color: MuMuPalette.shadow,
                blurRadius: 12,
                offset: Offset(0, 4),
              ),
            ],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 7,
                height: 7,
                decoration: BoxDecoration(
                  color: visual.color,
                  shape: BoxShape.circle,
                  boxShadow: [
                    BoxShadow(
                      color: visual.color.withOpacity(0.28),
                      blurRadius: 0,
                      spreadRadius: 2.5,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 7),
              Text(
                visual.label,
                style: muMuText(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: MuMuPalette.ink,
                ),
              ),
            ],
          ),
        );
      }),
    );
  }
}

class _HeroSection extends StatelessWidget {
  final RxBool svcStopped;
  final TextEditingController connectController;
  final FocusNode connectFocusNode;
  final bool connectFocused;
  final VoidCallback onClearInput;
  final Future<void> Function({
    bool isFileTransfer,
    bool isViewCamera,
    bool isTerminal,
    bool isTcpTunneling,
    bool requestApproval,
  }) onConnect;
  final VoidCallback onCopyId;
  final VoidCallback onCopyPassword;
  final VoidCallback onRefreshPassword;
  final VoidCallback onOpenSafetySettings;
  final VoidCallback onStartService;

  const _HeroSection({
    Key? key,
    required this.svcStopped,
    required this.connectController,
    required this.connectFocusNode,
    required this.connectFocused,
    required this.onClearInput,
    required this.onConnect,
    required this.onCopyId,
    required this.onCopyPassword,
    required this.onRefreshPassword,
    required this.onOpenSafetySettings,
    required this.onStartService,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 860;
        final localCard = _LocalDeviceCard(
          svcStopped: svcStopped,
          fillHeight: wide,
          onCopyId: onCopyId,
          onCopyPassword: onCopyPassword,
          onRefreshPassword: onRefreshPassword,
          onOpenSafetySettings: onOpenSafetySettings,
          onStartService: onStartService,
        );
        final connectCard = _ConnectCard(
          controller: connectController,
          focusNode: connectFocusNode,
          focused: connectFocused,
          fillHeight: wide,
          onClearInput: onClearInput,
          onConnect: onConnect,
        );
        if (!wide) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              localCard,
              const SizedBox(height: 10),
              connectCard,
            ],
          );
        }
        return SizedBox(
          height: 214,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(flex: 6, child: localCard),
              const SizedBox(width: 14),
              Expanded(flex: 5, child: connectCard),
            ],
          ),
        );
      },
    );
  }
}

class _LocalDeviceCard extends StatelessWidget {
  final RxBool svcStopped;
  final bool fillHeight;
  final VoidCallback onCopyId;
  final VoidCallback onCopyPassword;
  final VoidCallback onRefreshPassword;
  final VoidCallback onOpenSafetySettings;
  final VoidCallback onStartService;

  const _LocalDeviceCard({
    Key? key,
    required this.svcStopped,
    required this.fillHeight,
    required this.onCopyId,
    required this.onCopyPassword,
    required this.onRefreshPassword,
    required this.onOpenSafetySettings,
    required this.onStartService,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: gFFI.serverModel,
      builder: (context, _) {
        final model = gFFI.serverModel;
        final rawId = model.serverId.text.trim();
        final idText = rawId.isEmpty ? '正在获取…' : rawId;
        final showOneTime = model.approveMode != 'click' &&
            model.verificationMethod != kUsePermanentPassword;
        String passwordLabel = '一次性密码';
        String passwordValue = model.serverPasswd.text.trim();
        if (model.approveMode == 'click') {
          passwordLabel = '连接确认';
          passwordValue = '由你在弹窗中确认';
        } else if (model.verificationMethod == kUsePermanentPassword) {
          passwordLabel = '固定密码';
          passwordValue = '已在安全设置中启用';
        } else if (passwordValue.isEmpty || passwordValue == '-') {
          passwordValue = '等待服务就绪';
        }
        final canCopyPassword = showOneTime && passwordValue != '等待服务就绪';
        final labelStyle = muMuText(
          fontSize: 10.5,
          fontWeight: FontWeight.w600,
          color: MuMuPalette.mint.withOpacity(0.58),
          letterSpacing: 0.6,
        );
        return Container(
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                Color(0xFF1B4B42),
                MuMuPalette.forest,
                MuMuPalette.forestDeep,
              ],
              stops: [0, 0.56, 1],
            ),
            borderRadius: BorderRadius.circular(20),
            boxShadow: const [
              BoxShadow(
                color: Color(0x30132F2A),
                blurRadius: 22,
                offset: Offset(0, 10),
              ),
            ],
          ),
          clipBehavior: Clip.antiAlias,
          child: Stack(
            children: [
              const Positioned(
                right: -34,
                top: -44,
                child: IgnorePointer(
                  child: CustomPaint(
                    size: Size(210, 210),
                    painter: _TreeRingPainter(),
                  ),
                ),
              ),
              Positioned(
                left: -20,
                bottom: -70,
                child: Container(
                  width: 160,
                  height: 160,
                  decoration: BoxDecoration(
                    color: MuMuPalette.amber.withOpacity(0.07),
                    shape: BoxShape.circle,
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 14, 16, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize:
                      fillHeight ? MainAxisSize.max : MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 32,
                          height: 32,
                          padding: const EdgeInsets.all(4),
                          decoration: BoxDecoration(
                            color: Colors.white.withOpacity(0.1),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: Colors.white.withOpacity(0.08),
                            ),
                          ),
                          child: SvgPicture.asset('assets/icon.svg'),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Row(
                            children: [
                              Text(
                                '本机设备',
                                style: muMuText(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                  color: MuMuPalette.mint.withOpacity(0.72),
                                  letterSpacing: 0.4,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Obx(() {
                                final visual = _serviceVisual(svcStopped.value);
                                return Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Container(
                                      width: 6,
                                      height: 6,
                                      decoration: BoxDecoration(
                                        color: visual.color,
                                        shape: BoxShape.circle,
                                      ),
                                    ),
                                    const SizedBox(width: 5),
                                    Text(
                                      visual.cardLabel,
                                      style: muMuText(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w700,
                                        color: Colors.white,
                                      ),
                                    ),
                                    if (visual.color != MuMuPalette.online) ...[
                                      const SizedBox(width: 6),
                                      GestureDetector(
                                        behavior: HitTestBehavior.opaque,
                                        onTap: onStartService,
                                        child: Text(
                                          '启动服务',
                                          style: muMuText(
                                            fontSize: 10.5,
                                            fontWeight: FontWeight.w600,
                                            color: MuMuPalette.mint,
                                            height: 1,
                                          ).copyWith(
                                            decoration:
                                                TextDecoration.underline,
                                            decorationColor: MuMuPalette.mint
                                                .withOpacity(0.65),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ],
                                );
                              }),
                            ],
                          ),
                        ),
                        _GlassTextButton(
                          icon: Icons.edit_outlined,
                          label: '更改 ID',
                          onTap: () => changeIdDialog(),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          flex: 11,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('本机设备 ID', style: labelStyle),
                              const SizedBox(height: 3),
                              Row(
                                children: [
                                  Expanded(
                                    child: FittedBox(
                                      fit: BoxFit.scaleDown,
                                      alignment: Alignment.centerLeft,
                                      child: SelectableText(
                                        idText,
                                        maxLines: 1,
                                        style: muMuText(
                                          fontSize: 30,
                                          fontWeight: FontWeight.w700,
                                          color: Colors.white,
                                          letterSpacing: 1.2,
                                          mono: true,
                                          height: 1.15,
                                        ),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  _GlassTextButton(
                                    icon: Icons.content_copy_rounded,
                                    label: '复制 ID',
                                    emphasized: true,
                                    onTap: onCopyId,
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        Container(
                          width: 1,
                          height: 44,
                          margin: const EdgeInsets.fromLTRB(12, 2, 12, 0),
                          color: Colors.white.withOpacity(0.12),
                        ),
                        Expanded(
                          flex: 8,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(passwordLabel, style: labelStyle),
                              const SizedBox(height: 3),
                              Row(
                                children: [
                                  Flexible(
                                    child: Text(
                                      passwordValue,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: muMuText(
                                        fontSize: passwordValue.length > 10
                                            ? 12.5
                                            : 18,
                                        fontWeight: FontWeight.w700,
                                        color: Colors.white,
                                        mono: passwordValue.length <= 10,
                                        letterSpacing:
                                            passwordValue.length <= 10
                                                ? 0.8
                                                : 0,
                                        height: 1.35,
                                      ),
                                    ),
                                  ),
                                  if (canCopyPassword)
                                    _GlassIconButton(
                                      icon: Icons.content_copy_rounded,
                                      tooltip: '复制密码',
                                      onTap: onCopyPassword,
                                    ),
                                  if (showOneTime)
                                    _GlassIconButton(
                                      icon: Icons.refresh_rounded,
                                      tooltip: '刷新密码',
                                      onTap: onRefreshPassword,
                                    ),
                                  if (!bind.isDisableSettings())
                                    _GlassIconButton(
                                      icon: Icons.tune_rounded,
                                      tooltip: '管理密码',
                                      onTap: onOpenSafetySettings,
                                    ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    if (fillHeight)
                      const Spacer()
                    else
                      const SizedBox(height: 10),
                    Row(
                      children: [
                        Icon(
                          Icons.lock_outline_rounded,
                          size: 12.5,
                          color: MuMuPalette.mint.withOpacity(0.56),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            '只把 ID 和密码分享给你信任的人。',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: muMuText(
                              fontSize: 10.5,
                              color: MuMuPalette.mint.withOpacity(0.6),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _ConnectCard extends StatelessWidget {
  final TextEditingController controller;
  final FocusNode focusNode;
  final bool focused;
  final bool fillHeight;
  final VoidCallback onClearInput;
  final Future<void> Function({
    bool isFileTransfer,
    bool isViewCamera,
    bool isTerminal,
    bool isTcpTunneling,
    bool requestApproval,
  }) onConnect;

  const _ConnectCard({
    Key? key,
    required this.controller,
    required this.focusNode,
    required this.focused,
    required this.fillHeight,
    required this.onClearInput,
    required this.onConnect,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final hasInput = controller.text.replaceAll(' ', '').trim().isNotEmpty;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      decoration: BoxDecoration(
        color: MuMuPalette.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: MuMuPalette.border),
        boxShadow: const [
          BoxShadow(
            color: MuMuPalette.shadow,
            blurRadius: 20,
            offset: Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: MuMuPalette.amberSoft,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(
                  Icons.near_me_rounded,
                  color: MuMuPalette.amber,
                  size: 17,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '连接到另一台设备',
                      style: muMuText(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w800,
                        color: MuMuPalette.ink,
                      ),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      '输入对方的$kMuMuAppDisplayName ID，立即建立安全连接',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: muMuText(
                        fontSize: 11,
                        color: MuMuPalette.inkMuted,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          LayoutBuilder(
            builder: (context, constraints) {
              final input = AnimatedContainer(
                duration: const Duration(milliseconds: 140),
                height: 46,
                decoration: BoxDecoration(
                  color: focused
                      ? const Color(0xFFF4FAF7)
                      : MuMuPalette.surfaceMuted,
                  borderRadius: BorderRadius.circular(13),
                  border: Border.all(
                    color:
                        focused ? MuMuPalette.teal : MuMuPalette.borderStrong,
                    width: focused ? 1.7 : 1.1,
                  ),
                  boxShadow: focused
                      ? [
                          BoxShadow(
                            color: MuMuPalette.teal.withOpacity(0.13),
                            blurRadius: 0,
                            spreadRadius: 4,
                          ),
                        ]
                      : null,
                ),
                child: Row(
                  children: [
                    const SizedBox(width: 13),
                    const Icon(
                      Icons.tag_rounded,
                      size: 18,
                      color: MuMuPalette.teal,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: TextField(
                        controller: controller,
                        focusNode: focusNode,
                        maxLines: 1,
                        cursorColor: MuMuPalette.teal,
                        style: muMuText(
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                          color: MuMuPalette.ink,
                          letterSpacing: 0.6,
                          mono: true,
                        ),
                        decoration: InputDecoration(
                          filled: false,
                          fillColor: Colors.transparent,
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                          isDense: true,
                          contentPadding: EdgeInsets.zero,
                          hintText: '输入对方设备 ID',
                          hintStyle: muMuText(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w500,
                            color: MuMuPalette.inkFaint,
                          ),
                        ),
                        inputFormatters: [IDTextInputFormatter()],
                        onSubmitted: (_) => onConnect(),
                      ),
                    ),
                    if (controller.text.isNotEmpty)
                      Tooltip(
                        message: '清空',
                        child: InkWell(
                          borderRadius: BorderRadius.circular(99),
                          onTap: onClearInput,
                          child: const Padding(
                            padding: EdgeInsets.all(7),
                            child: Icon(
                              Icons.close_rounded,
                              size: 15,
                              color: MuMuPalette.inkFaint,
                            ),
                          ),
                        ),
                      )
                    else
                      const SizedBox(width: 8),
                  ],
                ),
              );
              final button = _ConnectButton(
                enabled: hasInput,
                onTap: () => onConnect(),
              );
              if (constraints.maxWidth >= 350) {
                return Row(
                  children: [
                    Expanded(child: input),
                    const SizedBox(width: 8),
                    SizedBox(width: 92, child: button),
                  ],
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  input,
                  const SizedBox(height: 10),
                  button,
                ],
              );
            },
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Padding(
                padding: const EdgeInsets.only(right: 2),
                child: Text(
                  '快捷连接',
                  style: muMuText(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: MuMuPalette.inkFaint,
                  ),
                ),
              ),
              _QuickActionChip(
                icon: Icons.folder_open_rounded,
                label: '传文件',
                onTap: () => onConnect(isFileTransfer: true),
              ),
              if (!isTerminalMenuHidden())
                _QuickActionChip(
                  icon: Icons.terminal_rounded,
                  label: '终端',
                  onTap: () => onConnect(isTerminal: true),
                ),
              if (!isViewCameraMenuHidden())
                _QuickActionChip(
                  icon: Icons.videocam_outlined,
                  label: '摄像头',
                  onTap: () => onConnect(isViewCamera: true),
                ),
              _MoreConnectMenu(onConnect: onConnect),
            ],
          ),
          if (fillHeight) ...[
            const Spacer(),
            Row(
              children: [
                const Icon(
                  Icons.info_outline_rounded,
                  size: 14,
                  color: MuMuPalette.inkFaint,
                ),
                const SizedBox(width: 7),
                Expanded(
                  child: Text(
                    '请确认对方设备在线，并允许本次远程控制。',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: muMuText(
                      fontSize: 11.5,
                      color: MuMuPalette.inkMuted,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _ConnectButton extends StatefulWidget {
  final bool enabled;
  final VoidCallback onTap;

  const _ConnectButton({
    Key? key,
    required this.enabled,
    required this.onTap,
  }) : super(key: key);

  @override
  State<_ConnectButton> createState() => _ConnectButtonState();
}

class _ConnectButtonState extends State<_ConnectButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor:
          widget.enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.enabled ? widget.onTap : null,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          height: 46,
          decoration: BoxDecoration(
            color: !widget.enabled
                ? MuMuPalette.creamDeep
                : (_hovered ? MuMuPalette.tealDark : MuMuPalette.teal),
            borderRadius: BorderRadius.circular(13),
            boxShadow: widget.enabled
                ? [
                    BoxShadow(
                      color:
                          MuMuPalette.teal.withOpacity(_hovered ? 0.32 : 0.2),
                      blurRadius: 16,
                      offset: const Offset(0, 8),
                    ),
                  ]
                : null,
          ),
          alignment: Alignment.center,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                '连接',
                style: muMuText(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: widget.enabled ? Colors.white : MuMuPalette.inkFaint,
                ),
              ),
              const SizedBox(width: 3),
              Icon(
                Icons.arrow_forward_rounded,
                size: 15,
                color: widget.enabled ? Colors.white : MuMuPalette.inkFaint,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _QuickActionChip extends StatefulWidget {
  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final bool showArrow;

  const _QuickActionChip({
    Key? key,
    required this.icon,
    required this.label,
    this.onTap,
    this.showArrow = false,
  }) : super(key: key);

  @override
  State<_QuickActionChip> createState() => _QuickActionChipState();
}

class _QuickActionChipState extends State<_QuickActionChip> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final child = MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
        decoration: BoxDecoration(
          color: _hovered ? MuMuPalette.amberSoft : MuMuPalette.surfaceMuted,
          borderRadius: BorderRadius.circular(9),
          border: Border.all(
            color: _hovered
                ? MuMuPalette.amber.withOpacity(0.45)
                : MuMuPalette.border,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              widget.icon,
              size: 13,
              color: _hovered ? MuMuPalette.amber : MuMuPalette.inkMuted,
            ),
            const SizedBox(width: 4),
            Text(
              widget.label,
              style: muMuText(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: MuMuPalette.ink,
              ),
            ),
            if (widget.showArrow) ...[
              const SizedBox(width: 2),
              const Icon(
                Icons.expand_more_rounded,
                size: 14,
                color: MuMuPalette.inkMuted,
              ),
            ],
          ],
        ),
      ),
    );
    if (widget.onTap == null) {
      return child;
    }
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onTap,
      child: child,
    );
  }
}

class _MoreConnectMenu extends StatelessWidget {
  final Future<void> Function({
    bool isFileTransfer,
    bool isViewCamera,
    bool isTerminal,
    bool isTcpTunneling,
    bool requestApproval,
  }) onConnect;

  const _MoreConnectMenu({Key? key, required this.onConnect}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<String>(
      tooltip: '更多连接方式',
      color: MuMuPalette.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 10,
      offset: const Offset(0, 36),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: MuMuPalette.border),
      ),
      padding: EdgeInsets.zero,
      onSelected: (value) {
        switch (value) {
          case 'request':
            onConnect(requestApproval: true);
            break;
          case 'tcp':
            onConnect(isTcpTunneling: true);
            break;
          case 'camera':
            onConnect(isViewCamera: true);
            break;
          case 'terminal':
            onConnect(isTerminal: true);
            break;
        }
      },
      itemBuilder: (context) {
        return [
          _menuItem('request', Icons.handshake_outlined, '请求对方确认后连接'),
          if (!isTerminalMenuHidden())
            _menuItem('terminal', Icons.terminal_rounded, '打开终端'),
          if (!isViewCameraMenuHidden())
            _menuItem('camera', Icons.videocam_outlined, '查看摄像头'),
          if (isDesktop && !isTcpTunnelingMenuHidden())
            _menuItem('tcp', Icons.lan_outlined, 'TCP 隧道'),
        ];
      },
      child: const _QuickActionChip(
        icon: Icons.more_horiz_rounded,
        label: '更多',
        showArrow: true,
      ),
    );
  }

  PopupMenuItem<String> _menuItem(
    String value,
    IconData icon,
    String label,
  ) {
    return PopupMenuItem<String>(
      value: value,
      height: 40,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Row(
        children: [
          Icon(icon, size: 17, color: MuMuPalette.teal),
          const SizedBox(width: 9),
          Text(
            label,
            style: muMuText(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: MuMuPalette.ink,
            ),
          ),
        ],
      ),
    );
  }
}

class _AddressBookSection extends StatelessWidget {
  final Future<bool?> Function() onLogin;
  final VoidCallback onManage;

  const _AddressBookSection({
    Key? key,
    required this.onLogin,
    required this.onManage,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Obx(() {
          final isLogin = gFFI.userModel.isLogin;
          return LayoutBuilder(
            builder: (context, constraints) {
              final action = isLogin
                  ? _SmallOutlineButton(
                      icon: Icons.tune_rounded,
                      label: '管理设备',
                      onTap: onManage,
                    )
                  : Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: MuMuPalette.creamDeep.withOpacity(0.75),
                        borderRadius: BorderRadius.circular(99),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.cloud_done_outlined,
                            size: 12,
                            color: MuMuPalette.inkMuted,
                          ),
                          const SizedBox(width: 5),
                          Text(
                            '登录后同步',
                            style: muMuText(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w600,
                              color: MuMuPalette.inkMuted,
                            ),
                          ),
                        ],
                      ),
                    );
              return Row(
                children: [
                  Text(
                    '设备地址簿',
                    style: muMuText(
                      fontSize: 16.5,
                      fontWeight: FontWeight.w800,
                      color: MuMuPalette.ink,
                      letterSpacing: -0.2,
                    ),
                  ),
                  if (isLogin) ...[
                    const SizedBox(width: 8),
                    AnimatedBuilder(
                      animation: gFFI.abModel.peersModel,
                      builder: (context, _) {
                        return Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: MuMuPalette.creamDeep,
                            borderRadius: BorderRadius.circular(99),
                          ),
                          child: Text(
                            '${gFFI.abModel.peersModel.peers.length} 台',
                            style: muMuText(
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              color: MuMuPalette.inkMuted,
                            ),
                          ),
                        );
                      },
                    ),
                  ],
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      '在线状态一眼可见，点击即可连接。',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: muMuText(
                        fontSize: 11,
                        color: MuMuPalette.inkMuted,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  action,
                ],
              );
            },
          );
        }),
        const SizedBox(height: 10),
        Obx(() {
          if (!gFFI.userModel.isLogin) {
            return _GuestAddressBook(onLogin: onLogin);
          }
          return AnimatedBuilder(
            animation: gFFI.abModel.peersModel,
            builder: (context, _) {
              final peers = List<Peer>.from(gFFI.abModel.peersModel.peers)
                ..sort((a, b) {
                  if (a.online != b.online) {
                    return a.online ? -1 : 1;
                  }
                  return a.getId().compareTo(b.getId());
                });
              if (peers.isEmpty) {
                return Obx(() {
                  final loading = gFFI.abModel.currentAbLoading.value &&
                      gFFI.abModel.currentAbEmpty;
                  if (loading) {
                    return const _LoadingAddressBook();
                  }
                  return _EmptyAddressBook(onManage: onManage);
                });
              }
              return LayoutBuilder(
                builder: (context, constraints) {
                  final columns = constraints.maxWidth >= 930
                      ? 3
                      : constraints.maxWidth >= 600
                          ? 2
                          : 1;
                  final maxCount = columns * 2;
                  final visiblePeers =
                      peers.take(maxCount).toList(growable: false);
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      GridView.builder(
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        itemCount: visiblePeers.length,
                        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: columns,
                          mainAxisExtent: 132,
                          crossAxisSpacing: 15,
                          mainAxisSpacing: 15,
                        ),
                        itemBuilder: (context, index) {
                          return _AddressPeerCard(peer: visiblePeers[index]);
                        },
                      ),
                      if (peers.length > visiblePeers.length) ...[
                        const SizedBox(height: 14),
                        Align(
                          alignment: Alignment.center,
                          child: _SmallOutlineButton(
                            icon: Icons.grid_view_rounded,
                            label: '查看全部 ${peers.length} 台设备',
                            onTap: onManage,
                          ),
                        ),
                      ],
                    ],
                  );
                },
              );
            },
          );
        }),
      ],
    );
  }
}

class _GuestAddressBook extends StatelessWidget {
  final Future<bool?> Function() onLogin;

  const _GuestAddressBook({Key? key, required this.onLogin}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 650;
        if (compact) {
          return Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
            decoration: BoxDecoration(
              color: MuMuPalette.surface.withOpacity(0.94),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: MuMuPalette.border),
              boxShadow: const [
                BoxShadow(
                  color: MuMuPalette.shadow,
                  blurRadius: 16,
                  offset: Offset(0, 6),
                ),
              ],
            ),
            child: Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: MuMuPalette.amberSoft,
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: const Icon(
                    Icons.devices_rounded,
                    color: MuMuPalette.amber,
                    size: 19,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '登录后同步你的设备地址簿',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: muMuText(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                          color: MuMuPalette.ink,
                        ),
                      ),
                      const SizedBox(height: 1),
                      Text(
                        '常用设备以卡片展示，在线状态与快速连接一目了然。',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: muMuText(
                          fontSize: 11,
                          color: MuMuPalette.inkMuted,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                _MuMuActionButton(
                  icon: Icons.person_rounded,
                  label: '登录账号',
                  onTap: () => onLogin(),
                ),
              ],
            ),
          );
        }
        final illustration = const SizedBox(
          width: 292,
          height: 154,
          child: _AddressBookPreview(),
        );
        final copy = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '登录后同步你的设备地址簿',
              style: muMuText(
                fontSize: 18,
                fontWeight: FontWeight.w800,
                color: MuMuPalette.ink,
              ),
            ),
            const SizedBox(height: 7),
            Text(
              '常用设备会显示为卡片，在线状态和快速连接入口一目了然。',
              style: muMuText(
                fontSize: 12.5,
                color: MuMuPalette.inkMuted,
                height: 1.65,
              ),
            ),
            const SizedBox(height: 15),
            _MuMuActionButton(
              icon: Icons.person_rounded,
              label: '登录账号',
              onTap: () => onLogin(),
            ),
          ],
        );
        return Container(
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            color: MuMuPalette.surface.withOpacity(0.94),
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: MuMuPalette.border),
            boxShadow: const [
              BoxShadow(
                color: MuMuPalette.shadow,
                blurRadius: 24,
                offset: Offset(0, 10),
              ),
            ],
          ),
          child: Row(
            children: [
              illustration,
              const SizedBox(width: 28),
              Expanded(child: copy),
            ],
          ),
        );
      },
    );
  }
}

class _EmptyAddressBook extends StatelessWidget {
  final VoidCallback onManage;

  const _EmptyAddressBook({Key? key, required this.onManage}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: MuMuPalette.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: MuMuPalette.border),
      ),
      child: Row(
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: MuMuPalette.amberSoft,
              borderRadius: BorderRadius.circular(17),
            ),
            child: const Icon(
              Icons.devices_rounded,
              color: MuMuPalette.amber,
              size: 25,
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '地址簿里还没有设备',
                  style: muMuText(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '连接过的设备会自动同步，也可以手动添加和管理。',
                  style: muMuText(
                    fontSize: 12,
                    color: MuMuPalette.inkMuted,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          _SmallOutlineButton(
            icon: Icons.add_rounded,
            label: '管理地址簿',
            onTap: onManage,
          ),
        ],
      ),
    );
  }
}

class _LoadingAddressBook extends StatelessWidget {
  const _LoadingAddressBook({Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 112,
      decoration: BoxDecoration(
        color: MuMuPalette.surface,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: MuMuPalette.border),
      ),
      alignment: Alignment.center,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: MuMuPalette.teal,
            ),
          ),
          const SizedBox(width: 12),
          Text(
            '正在同步设备地址簿…',
            style: muMuText(
              fontSize: 12.5,
              color: MuMuPalette.inkMuted,
            ),
          ),
        ],
      ),
    );
  }
}

class _AddressBookPreview extends StatelessWidget {
  const _AddressBookPreview({Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned(
          left: 6,
          top: 24,
          child: Transform.rotate(
            angle: -0.075,
            child: const _PreviewDeviceCard(
              icon: Icons.laptop_windows_rounded,
              tint: Color(0xFFE9F3EF),
              online: false,
            ),
          ),
        ),
        Positioned(
          right: 4,
          top: 4,
          child: Transform.rotate(
            angle: 0.065,
            child: const _PreviewDeviceCard(
              icon: Icons.desktop_windows_rounded,
              tint: MuMuPalette.amberSoft,
              online: true,
            ),
          ),
        ),
        Positioned(
          left: 0,
          right: 0,
          top: 42,
          child: Center(
            child: Container(
              width: 46,
              height: 46,
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                color: MuMuPalette.surface,
                borderRadius: BorderRadius.circular(15),
                border: Border.all(color: MuMuPalette.border),
                boxShadow: const [
                  BoxShadow(
                    color: MuMuPalette.shadow,
                    blurRadius: 16,
                    offset: Offset(0, 7),
                  ),
                ],
              ),
              child: SvgPicture.asset('assets/icon.svg'),
            ),
          ),
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: Center(
            child: Text(
              '地址簿卡片预览',
              style: muMuText(
                fontSize: 10.5,
                fontWeight: FontWeight.w600,
                color: MuMuPalette.inkFaint,
                letterSpacing: 0.3,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _PreviewDeviceCard extends StatelessWidget {
  final IconData icon;
  final Color tint;
  final bool online;

  const _PreviewDeviceCard({
    Key? key,
    required this.icon,
    required this.tint,
    required this.online,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 154,
      height: 92,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: MuMuPalette.surface,
        borderRadius: BorderRadius.circular(17),
        border: Border.all(color: MuMuPalette.border),
        boxShadow: const [
          BoxShadow(
            color: MuMuPalette.shadow,
            blurRadius: 18,
            offset: Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  color: tint,
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Icon(icon, color: MuMuPalette.forestSoft, size: 17),
              ),
              const Spacer(),
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: online ? MuMuPalette.online : MuMuPalette.offline,
                  shape: BoxShape.circle,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Container(
            width: 78,
            height: 7,
            decoration: BoxDecoration(
              color: const Color(0xFFD8D1C4),
              borderRadius: BorderRadius.circular(99),
            ),
          ),
          const SizedBox(height: 6),
          Container(
            width: 104,
            height: 5,
            decoration: BoxDecoration(
              color: const Color(0xFFE9E2D7),
              borderRadius: BorderRadius.circular(99),
            ),
          ),
        ],
      ),
    );
  }
}

class _AddressPeerCard extends StatefulWidget {
  final Peer peer;

  const _AddressPeerCard({Key? key, required this.peer}) : super(key: key);

  @override
  State<_AddressPeerCard> createState() => _AddressPeerCardState();
}

class _AddressPeerCardState extends State<_AddressPeerCard> {
  bool _hovered = false;

  void _connect() {
    connectInPeerTab(context, widget.peer, PeerTabIndex.ab);
  }

  @override
  Widget build(BuildContext context) {
    final peer = widget.peer;
    final name = peer.alias.isNotEmpty
        ? peer.alias
        : peer.hostname.isNotEmpty
            ? peer.hostname
            : peer.username.isNotEmpty
                ? peer.username
                : '未命名设备';
    final statusColor = peer.online ? MuMuPalette.online : MuMuPalette.offline;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onDoubleTap: _connect,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: const EdgeInsets.fromLTRB(16, 15, 16, 13),
          decoration: BoxDecoration(
            color: MuMuPalette.surface,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: _hovered
                  ? MuMuPalette.teal.withOpacity(0.62)
                  : MuMuPalette.border,
              width: _hovered ? 1.4 : 1,
            ),
            boxShadow: [
              BoxShadow(
                color: _hovered
                    ? const Color(0x2624352F)
                    : const Color(0x141F322C),
                blurRadius: _hovered ? 22 : 14,
                offset: Offset(0, _hovered ? 10 : 6),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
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
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: MuMuPalette.ink,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          formatID(peer.id),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: muMuText(
                            fontSize: 11.5,
                            color: MuMuPalette.inkMuted,
                            letterSpacing: 0.3,
                            mono: true,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const Spacer(),
              Container(
                height: 1,
                color: MuMuPalette.border.withOpacity(0.72),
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
                  const Spacer(),
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: _connect,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 3),
                      child: Row(
                        children: [
                          Text(
                            '连接',
                            style: muMuText(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: MuMuPalette.teal,
                            ),
                          ),
                          const SizedBox(width: 2),
                          const Icon(
                            Icons.arrow_forward_rounded,
                            size: 14,
                            color: MuMuPalette.teal,
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _GlassTextButton extends StatefulWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool emphasized;

  const _GlassTextButton({
    Key? key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.emphasized = false,
  }) : super(key: key);

  @override
  State<_GlassTextButton> createState() => _GlassTextButtonState();
}

class _GlassTextButtonState extends State<_GlassTextButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          height: 30,
          padding: const EdgeInsets.symmetric(horizontal: 9),
          decoration: BoxDecoration(
            color: Colors.white.withOpacity(
              _hovered ? 0.2 : (widget.emphasized ? 0.13 : 0.08),
            ),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: Colors.white.withOpacity(_hovered ? 0.24 : 0.11),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                widget.icon,
                size: 13,
                color: Colors.white.withOpacity(0.88),
              ),
              const SizedBox(width: 5),
              Text(
                widget.label,
                style: muMuText(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: Colors.white.withOpacity(0.92),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _GlassIconButton extends StatefulWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  const _GlassIconButton({
    Key? key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
  }) : super(key: key);

  @override
  State<_GlassIconButton> createState() => _GlassIconButtonState();
}

class _GlassIconButtonState extends State<_GlassIconButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: widget.tooltip,
      waitDuration: const Duration(milliseconds: 450),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            width: 26,
            height: 26,
            margin: const EdgeInsets.only(left: 2),
            decoration: BoxDecoration(
              color: Colors.white.withOpacity(_hovered ? 0.18 : 0.06),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(
              widget.icon,
              size: 14,
              color: Colors.white.withOpacity(_hovered ? 0.95 : 0.72),
            ),
          ),
        ),
      ),
    );
  }
}

class _MuMuActionButton extends StatefulWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  const _MuMuActionButton({
    Key? key,
    required this.icon,
    required this.label,
    required this.onTap,
  }) : super(key: key);

  @override
  State<_MuMuActionButton> createState() => _MuMuActionButtonState();
}

class _MuMuActionButtonState extends State<_MuMuActionButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          height: 34,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: _hovered ? MuMuPalette.tealDark : MuMuPalette.teal,
            borderRadius: BorderRadius.circular(11),
            boxShadow: [
              BoxShadow(
                color: MuMuPalette.teal.withOpacity(_hovered ? 0.28 : 0.16),
                blurRadius: 14,
                offset: const Offset(0, 7),
              ),
            ],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(widget.icon, size: 14, color: Colors.white),
              const SizedBox(width: 5),
              Text(
                widget.label,
                style: muMuText(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: Colors.white,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SmallOutlineButton extends StatefulWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  const _SmallOutlineButton({
    Key? key,
    required this.icon,
    required this.label,
    required this.onTap,
  }) : super(key: key);

  @override
  State<_SmallOutlineButton> createState() => _SmallOutlineButtonState();
}

class _SmallOutlineButtonState extends State<_SmallOutlineButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 130),
          height: 30,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: _hovered ? MuMuPalette.amberSoft : MuMuPalette.surface,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: _hovered
                  ? MuMuPalette.amber.withOpacity(0.5)
                  : MuMuPalette.borderStrong,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                widget.icon,
                size: 14,
                color: _hovered ? MuMuPalette.amber : MuMuPalette.inkMuted,
              ),
              const SizedBox(width: 5),
              Text(
                widget.label,
                style: muMuText(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: MuMuPalette.ink,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ServiceVisual {
  final String label;
  final String cardLabel;
  final Color color;

  const _ServiceVisual(this.label, this.cardLabel, this.color);
}

_ServiceVisual _serviceVisual(bool stopped) {
  if (stopped) {
    return const _ServiceVisual(
      '本机服务未运行',
      '服务未运行',
      MuMuPalette.amber,
    );
  }
  final status = gFFI.serverModel.connectStatus;
  if (status == 1) {
    return const _ServiceVisual(
      '本机在线，可接受远控',
      '本机在线',
      MuMuPalette.online,
    );
  }
  if (status == 0) {
    return const _ServiceVisual(
      '正在连接安全服务',
      '正在连接服务',
      MuMuPalette.amber,
    );
  }
  return const _ServiceVisual(
    '服务暂不可用',
    '服务暂不可用',
    MuMuPalette.coral,
  );
}

class _TreeRingPainter extends CustomPainter {
  const _TreeRingPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width * 0.56, size.height * 0.48);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.1
      ..color = MuMuPalette.mint.withOpacity(0.095);
    for (var i = 0; i < 7; i++) {
      final radius = 24.0 + i * 19.0;
      Path path = Path();
      for (var j = 0; j <= 56; j++) {
        final angle = (j / 56) * math.pi * 2;
        final wobble = math.sin(angle * 3 + i * 0.65) * (2.6 + i * 0.35);
        final r = radius + wobble;
        final point = Offset(
          center.dx + math.cos(angle) * r,
          center.dy + math.sin(angle) * r * 0.92,
        );
        if (j == 0) {
          path.moveTo(point.dx, point.dy);
        } else {
          path.lineTo(point.dx, point.dy);
        }
      }
      path.close();
      canvas.drawPath(path, paint);
    }
    final dotPaint = Paint()..color = MuMuPalette.amber.withOpacity(0.16);
    for (var i = 0; i < 4; i++) {
      canvas.drawCircle(
        Offset(
          center.dx + 74 + i * 20,
          center.dy - 64 + (i.isEven ? 0 : 13),
        ),
        2.2 - i * 0.25,
        dotPaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _HomeBackdropPainter extends CustomPainter {
  const _HomeBackdropPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final mintWash = Paint()..color = MuMuPalette.mint.withOpacity(0.1);
    canvas.drawCircle(
      Offset(size.width * 0.88, 36),
      math.min(size.width * 0.28, 260),
      mintWash,
    );
    final amberWash = Paint()..color = MuMuPalette.amber.withOpacity(0.055);
    canvas.drawCircle(
      Offset(-24, size.height * 0.64),
      math.min(size.width * 0.26, 230),
      amberWash,
    );
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = MuMuPalette.forestSoft.withOpacity(0.035);
    final center = Offset(size.width * 0.93, size.height * 0.82);
    for (var i = 0; i < 5; i++) {
      canvas.drawCircle(center, 34.0 + i * 28.0, line);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
