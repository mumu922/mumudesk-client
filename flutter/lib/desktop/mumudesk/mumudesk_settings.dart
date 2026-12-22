import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart' hide Dialog;
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/common/widgets/dialog.dart'
    show changeIdDialog, checkUnlockPinDialog;
import 'package:flutter_hbb/common/widgets/setting_widgets.dart'
    show
        customImageQualitySetting,
        getOtherDefaultSettingOption,
        isOtherDefaultSettingReadOnly,
        setOtherDefaultSettingOption;
import 'package:flutter_hbb/desktop/pages/desktop_home_page.dart'
    show setPasswordDialog;
import 'package:flutter_hbb/desktop/pages/desktop_keyboard_shortcuts_page.dart';
import 'package:flutter_hbb/desktop/pages/desktop_setting_page.dart'
    show
        DesktopSettingPage,
        DesktopPrinterSettings,
        SettingsTabKey,
        changeSocks5Proxy;
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/models/server_model.dart'
    show kUseTemporaryPassword, kUsePermanentPassword, kUseBothPasswords;
import 'package:flutter_hbb/models/shortcut_model.dart';
import 'package:flutter_hbb/models/state_model.dart';
import 'package:get/get.dart';
import 'package:url_launcher/url_launcher_string.dart';

import '../../common/widgets/vigem_installer_stub.dart'
    if (dart.library.io) '../../common/widgets/vigem_installer_io.dart';
import 'mumudesk_theme.dart';
import 'mumudesk_directory_card.dart';
import 'mumudesk_contributor.dart';
import 'mumudesk_service.dart';
import 'mumudesk_update.dart';
import 'mumudesk_usb_host.dart';
import 'mumudesk_feedback.dart';

enum MuMuSettingsTab { general, safety, network, display, printer, about }

bool _available(MuMuSettingsTab tab) =>
    DesktopSettingPage.tabKeys.contains(_keyFromTab(tab));

const String _kSourceUrl = 'https://github.com/mumu922/mumudesk-client';
const String _kUpstreamUrl = 'https://github.com/rustdesk/rustdesk';
const String _kPrivacyUrl =
    'https://github.com/mumu922/mumudesk-client#%E9%9A%90%E7%A7%81%E8%AF%B4%E6%98%8E';

MuMuSettingsTab _tabFromKey(SettingsTabKey key) {
  switch (key) {
    case SettingsTabKey.safety:
      return MuMuSettingsTab.safety;
    case SettingsTabKey.network:
      return MuMuSettingsTab.network;
    case SettingsTabKey.display:
      return MuMuSettingsTab.display;
    case SettingsTabKey.printer:
      return MuMuSettingsTab.printer;
    case SettingsTabKey.about:
      return MuMuSettingsTab.about;
    default:
      return MuMuSettingsTab.general;
  }
}

SettingsTabKey _keyFromTab(MuMuSettingsTab tab) {
  switch (tab) {
    case MuMuSettingsTab.safety:
      return SettingsTabKey.safety;
    case MuMuSettingsTab.network:
      return SettingsTabKey.network;
    case MuMuSettingsTab.display:
      return SettingsTabKey.display;
    case MuMuSettingsTab.printer:
      return SettingsTabKey.printer;
    case MuMuSettingsTab.about:
      return SettingsTabKey.about;
    case MuMuSettingsTab.general:
      return SettingsTabKey.general;
  }
}

String _tabLabel(MuMuSettingsTab tab) {
  switch (tab) {
    case MuMuSettingsTab.general:
      return '通用';
    case MuMuSettingsTab.safety:
      return '安全';
    case MuMuSettingsTab.network:
      return '网络';
    case MuMuSettingsTab.display:
      return '显示';
    case MuMuSettingsTab.printer:
      return '打印';
    case MuMuSettingsTab.about:
      return '关于';
  }
}

IconData _tabIcon(MuMuSettingsTab tab) {
  switch (tab) {
    case MuMuSettingsTab.general:
      return Icons.tune_rounded;
    case MuMuSettingsTab.safety:
      return Icons.shield_outlined;
    case MuMuSettingsTab.network:
      return Icons.hub_outlined;
    case MuMuSettingsTab.display:
      return Icons.desktop_windows_outlined;
    case MuMuSettingsTab.printer:
      return Icons.print_outlined;
    case MuMuSettingsTab.about:
      return Icons.info_outline_rounded;
  }
}

class MuMuDeskSettingsPage extends StatelessWidget {
  final Rx<SettingsTabKey> selectedTab;

  const MuMuDeskSettingsPage({
    Key? key,
    required this.selectedTab,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color(0xFFFAF8FF),
            MuMuPalette.cream,
            Color(0xFFF2F0FD),
          ],
        ),
      ),
      child: Obx(() {
        final requested = _tabFromKey(selectedTab.value);
        final current = _available(requested)
            ? requested
            : MuMuSettingsTab.values.firstWhere(_available);
        final pages = IndexedStack(
          index: current.index,
          sizing: StackFit.expand,
          children: [
            if (_available(MuMuSettingsTab.general))
              const _GeneralTab()
            else
              const SizedBox.shrink(),
            if (current == MuMuSettingsTab.safety)
              const _SafetyTab()
            else
              const SizedBox.shrink(),
            if (current == MuMuSettingsTab.network)
              const _NetworkTab()
            else
              const SizedBox.shrink(),
            const _DisplayTab(),
            if (current == MuMuSettingsTab.printer)
              const DesktopPrinterSettings()
            else
              const SizedBox.shrink(),
            const _AboutTab(),
          ],
        );
        return LayoutBuilder(builder: (context, bounds) {
          final compact = bounds.maxWidth < 870;
          final nav = _SettingsHeader(
            current: current,
            compact: compact,
            onSelect: (tab) => selectedTab.value = _keyFromTab(tab),
          );
          return Flex(
            direction: compact ? Axis.vertical : Axis.horizontal,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [nav, Expanded(child: pages)],
          );
        });
      }),
    );
  }
}

class _SettingsHeader extends StatelessWidget {
  final MuMuSettingsTab current;
  final ValueChanged<MuMuSettingsTab> onSelect;

  final bool compact;

  const _SettingsHeader({
    required this.current,
    required this.onSelect,
    required this.compact,
  });

  @override
  Widget build(BuildContext context) {
    final items = [
      for (final tab in MuMuSettingsTab.values.where(_available))
        _SettingsTabButton(
          tab: tab,
          selected: tab == current,
          onTap: () => onSelect(tab),
        ),
    ];
    return Container(
      width: compact ? null : 160,
      margin: compact
          ? const EdgeInsets.fromLTRB(20, 12, 20, 0)
          : const EdgeInsets.fromLTRB(22, 16, 0, 24),
      padding: EdgeInsets.all(compact ? 5 : 12),
      decoration: BoxDecoration(
        color: MuMuPalette.surface,
        borderRadius: BorderRadius.circular(compact ? 17 : 23),
        border: Border.all(color: MuMuPalette.border),
      ),
      child: compact
          ? Row(children: [for (final button in items) Expanded(child: button)])
          : ListView(
              children: [
                const SizedBox(height: 6),
                const Center(child: MuMuCat(size: 64, paws: true)),
                Text('设置中心',
                    textAlign: TextAlign.center,
                    style: muMuText(fontWeight: FontWeight.w800, fontSize: 17)),
                const SizedBox(height: 18),
                for (final button in items)
                  Padding(
                      padding: const EdgeInsets.only(bottom: 6), child: button),
                const Divider(height: 30, color: MuMuPalette.border),
                Text('v$kMuMuAppVersion',
                    textAlign: TextAlign.center,
                    style: muMuText(
                        fontSize: 12, mono: true, color: MuMuPalette.inkMuted)),
              ],
            ),
    );
  }
}

class _SettingsTabButton extends StatefulWidget {
  final MuMuSettingsTab tab;
  final bool selected;
  final VoidCallback onTap;

  const _SettingsTabButton({
    Key? key,
    required this.tab,
    required this.selected,
    required this.onTap,
  }) : super(key: key);

  @override
  State<_SettingsTabButton> createState() => _SettingsTabButtonState();
}

class _SettingsTabButtonState extends State<_SettingsTabButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final selected = widget.selected;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          height: 40,
          decoration: BoxDecoration(
            color: selected
                ? MuMuPalette.forest
                : (_hovered ? MuMuPalette.cream : Colors.transparent),
            borderRadius: BorderRadius.circular(11),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                _tabIcon(widget.tab),
                size: 15,
                color: selected
                    ? MuMuPalette.mint
                    : (_hovered ? MuMuPalette.ink : MuMuPalette.inkMuted),
              ),
              const SizedBox(width: 6),
              Text(
                _tabLabel(widget.tab),
                style: muMuText(
                  fontSize: 12.5,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                  color: selected ? Colors.white : MuMuPalette.inkMuted,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Widget _tabBody(BuildContext context, List<Widget> children) {
  return SingleChildScrollView(
    padding: const EdgeInsets.fromLTRB(20, 16, 22, 24),
    child: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 860),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        ),
      ),
    ),
  );
}

class _MuMuSwitchRow extends StatelessWidget {
  final String title;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool>? onChanged;

  const _MuMuSwitchRow({
    Key? key,
    required this.title,
    this.subtitle,
    required this.value,
    this.onChanged,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final enabled = onChanged != null;
    return InkWell(
      onTap: enabled ? () => onChanged!(!value) : null,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: EdgeInsets.symmetric(
            horizontal: 4, vertical: subtitle == null ? 4 : 10),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: muMuText(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: enabled ? MuMuPalette.ink : MuMuPalette.inkFaint,
                    ),
                  ),
                  if (subtitle != null && subtitle!.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      subtitle!,
                      style: muMuText(
                        fontSize: 11.5,
                        color: MuMuPalette.inkMuted,
                        height: 1.45,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 12),
            MuMuSettingSwitch(
              value: value,
              onChanged: onChanged,
            ),
          ],
        ),
      ),
    );
  }
}

class _ChoiceTile<T> extends StatelessWidget {
  final T value;
  final T? groupValue;
  final String title;
  final String? subtitle;
  final ValueChanged<T>? onChanged;

  const _ChoiceTile({
    Key? key,
    required this.value,
    required this.groupValue,
    required this.title,
    this.subtitle,
    this.onChanged,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final selected = value == groupValue;
    final enabled = onChanged != null;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: selected ? const Color(0xFFEAF4F0) : MuMuPalette.surfaceMuted,
        borderRadius: BorderRadius.circular(13),
        child: InkWell(
          onTap: enabled ? () => onChanged!(value) : null,
          borderRadius: BorderRadius.circular(13),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(13),
              border: Border.all(
                color: selected
                    ? MuMuPalette.teal.withOpacity(0.55)
                    : MuMuPalette.border,
                width: selected ? 1.4 : 1,
              ),
            ),
            child: Row(
              children: [
                Container(
                  width: 18,
                  height: 18,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: selected ? MuMuPalette.teal : Colors.transparent,
                    border: Border.all(
                      color: selected
                          ? MuMuPalette.teal
                          : MuMuPalette.borderStrong,
                      width: 1.8,
                    ),
                  ),
                  child: selected
                      ? const Icon(
                          Icons.check_rounded,
                          size: 13,
                          color: Colors.white,
                        )
                      : null,
                ),
                const SizedBox(width: 11),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: muMuText(
                          fontSize: 13.5,
                          fontWeight:
                              selected ? FontWeight.w700 : FontWeight.w600,
                          color:
                              enabled ? MuMuPalette.ink : MuMuPalette.inkFaint,
                        ),
                      ),
                      if (subtitle != null && subtitle!.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          subtitle!,
                          style: muMuText(
                            fontSize: 11.5,
                            color: MuMuPalette.inkMuted,
                            height: 1.45,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PermDef {
  final String key;
  final String label;

  const _PermDef(this.key, this.label);
}

class _SafetyTab extends StatefulWidget {
  const _SafetyTab({Key? key}) : super(key: key);

  @override
  State<_SafetyTab> createState() => _SafetyTabState();
}

class _SafetyTabState extends State<_SafetyTab> {
  bool _locked = bind.mainIsInstalled();
  bool _writing = false;
  String? _notice;

  Future<void> _unlock() async {
    void unlocked() {
      if (mounted) setState(() => _locked = false);
    }

    final pin = bind.mainGetUnlockPin();
    if (pin.isNotEmpty && !isUnlockPinDisabled()) {
      checkUnlockPinDialog(pin, unlocked);
    } else if (await callMainCheckSuperUserPermission()) {
      unlocked();
    } else if (mounted) {
      setState(() => _notice = '安全设置仍已锁定，请在本机确认管理员授权。');
    }
  }

  bool _privacySupported = false;

  @override
  void initState() {
    super.initState();
    try {
      _privacySupported = bind.mainSupportedPrivacyModeImpls() != '[]';
    } catch (_) {
      _privacySupported = false;
    }
    if (isWindows) gFFI.serverModel.readHostStatus();
  }

  List<_PermDef> get _permissionDefs => [
        const _PermDef(kOptionEnableKeyboard, '键盘与鼠标控制'),
        const _PermDef(kOptionEnableClipboard, '剪贴板同步'),
        const _PermDef(kOptionEnableFileTransfer, '文件传输'),
        const _PermDef(kOptionEnableAudio, '声音传输'),
        const _PermDef(kOptionEnableCamera, '摄像头访问'),
        const _PermDef(kOptionEnableTerminal, '终端'),
        const _PermDef(kOptionEnableTunnel, 'TCP 隧道'),
        const _PermDef(kOptionEnableRemoteRestart, '远程重启'),
        const _PermDef(kOptionEnableRecordSession, '会话录制'),
        if (isWindows) const _PermDef(kOptionEnableBlockInput, '阻止本机键鼠输入'),
        if (_privacySupported) const _PermDef(kOptionEnablePrivacyMode, '隐私模式'),
        const _PermDef(kOptionAllowRemoteConfigModification, '允许远程修改配置'),
        if (isWindows) const _PermDef(kOptionEnableRemotePrinter, '远程打印'),
      ];

  Future<void> _write(String key, String value) async {
    if (_locked || _writing || isOptionFixed(key) || bind.isDisableSettings())
      return;
    final model = gFFI.serverModel;
    setState(() {
      _writing = true;
      _notice = null;
    });
    try {
      if (stateGlobal.videoConnCount > 0 && await canBeBlocked()) {
        _notice = '本次远程连接不允许修改安全设置。';
        return;
      }
      if (isWindows) {
        final before = await model.readHostStatus();
        if (!mounted || !before.options.containsKey(key)) {
          _notice = '本机服务未返回设置，未执行修改。';
          return;
        }
        if (key == kOptionVerificationMethod &&
            value == kUsePermanentPassword &&
            before.password != 'local' &&
            before.password != 'preset') {
          if (isChangePermanentPasswordDisabled()) {
            _notice = '固定密码尚未就绪，当前策略不允许设置。';
            return;
          }
          setPasswordDialog(notEmptyCallback: () {
            if (mounted) _write(key, value);
          });
          return;
        }
      }
      if (!mounted || _locked || isOptionFixed(key)) return;
      await bind.mainSetOption(key: key, value: value);
      final actual = isWindows
          ? (await model.readHostStatus()).options[key]
          : await bind.mainGetOption(key: key);
      await model.updatePasswordModel();
      if (actual == null) {
        _notice = '设置已提交，未收到本机服务回读，请刷新后核对。';
      } else if (actual != value) {
        _notice = '本机服务未采用该设置，已显示回读值。请检查权限或管理策略。';
      }
    } catch (_) {
      _notice = '未能确认修改，请检查本机服务后刷新。';
      if (isWindows) await model.readHostStatus();
    } finally {
      if (mounted) setState(() => _writing = false);
    }
  }

  Widget _selectRow(String label, Widget select, {String? hint}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  label,
                  style: muMuText(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: MuMuPalette.ink,
                  ),
                ),
                if (hint != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    hint,
                    style: muMuText(
                      fontSize: 11.5,
                      color: MuMuPalette.inkMuted,
                      height: 1.4,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 12),
          SizedBox(width: 204, child: select),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: gFFI.serverModel,
      builder: (context, _) {
        final model = gFFI.serverModel;
        final host = model.host;
        if (_locked || (isWindows && !host.responding)) {
          return _tabBody(context, [
            MuMuSettingsCard(
              title: _locked ? '安全设置已锁定' : '无法读取安全设置',
              subtitle: _locked
                  ? '请使用解锁 PIN 或在本机确认管理员授权。'
                  : '被控进程尚未响应，请核对本机服务和客户端版本。',
              icon: Icons.lock_outline_rounded,
              children: [
                if (_notice != null) Text(_notice!),
                OutlinedButton.icon(
                  onPressed: _locked ? _unlock : () => model.readHostStatus(),
                  icon: Icon(_locked ? Icons.lock_open : Icons.refresh),
                  label: Text(_locked ? '解锁安全设置' : '重新读取'),
                ),
              ],
            ),
          ]);
        }
        String option(String key) => isWindows
            ? host.options[key] ?? ''
            : bind.mainGetOptionSync(key: key);
        bool fixed(String key) =>
            _writing ||
            isOptionFixed(key) ||
            (isWindows && !host.options.containsKey(key));
        final rawMode = option(kOptionAccessMode);
        final mode =
            rawMode == 'full' || rawMode == 'view' ? rawMode : 'custom';
        final rawMethod = option(kOptionVerificationMethod);
        final method =
            [kUsePermanentPassword, kUseTemporaryPassword].contains(rawMethod)
                ? rawMethod
                : kUseBothPasswords;
        const lengthKey = 'temporary-password-length';
        final length = option(lengthKey);
        final methodFixed = fixed(kOptionVerificationMethod);
        final approveFixed = fixed(kOptionApproveMode);
        final approveKeys = <String>[
          'password',
          'click',
          defaultOptionApproveMode,
        ];
        var currentApprove = option(kOptionApproveMode);
        if (!approveKeys.contains(currentApprove)) {
          currentApprove = defaultOptionApproveMode;
        }
        final usePassword = currentApprove != 'click';
        final showOneTime = usePassword && method != kUsePermanentPassword;
        final showPermanent = usePassword && method != kUseTemporaryPassword;
        final otpNumericFixed = fixed(kOptionAllowNumericOneTimePassword);
        final permanentFixed = _writing || isChangePermanentPasswordDisabled();
        final accessFixed = fixed(kOptionAccessMode);
        final perms = _permissionDefs;
        return _tabBody(context, [
          if (_writing) const LinearProgressIndicator(),
          if (_notice != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(_notice!,
                  style: const TextStyle(color: MuMuPalette.coral)),
            ),
          if (!isChangeIdDisabled())
            MuMuSettingsCard(
              title: '设备 ID',
              subtitle: '本机的唯一标识，对方连接时需要输入此 ID。',
              icon: Icons.fingerprint_rounded,
              children: [
                AnimatedBuilder(
                  animation: gFFI.serverModel,
                  builder: (context, _) {
                    final rawId = gFFI.serverModel.deviceId;
                    final online = gFFI.serverModel.connectStatus == 1;
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  rawId.isEmpty ? '正在获取…' : rawId,
                                  style: muMuText(
                                    fontSize: 20,
                                    fontWeight: FontWeight.w700,
                                    color: MuMuPalette.ink,
                                    letterSpacing: 1.0,
                                    mono: true,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  online ? '服务在线，可以更改 ID' : '服务未就绪时无法更改 ID',
                                  style: muMuText(
                                    fontSize: 11.5,
                                    color: online
                                        ? MuMuPalette.inkMuted
                                        : MuMuPalette.coral,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 12),
                          OutlinedButton.icon(
                            onPressed: online ? () => changeIdDialog() : null,
                            icon: const Icon(Icons.edit_outlined, size: 15),
                            label: Text(
                              '更改 ID',
                              style: muMuText(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                                color: MuMuPalette.forest,
                              ),
                            ),
                            style: OutlinedButton.styleFrom(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 12, vertical: 6),
                              minimumSize: const Size(0, 34),
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ],
            ),
          MuMuSettingsCard(
            title: '连接验证与密码',
            subtitle: '设置对方连接本机时的确认方式、一次性密码和固定密码。',
            icon: Icons.lock_outline_rounded,
            children: [
              _selectRow(
                '连接确认方式',
                MuMuSelect<String>(
                  value: currentApprove,
                  options: const [
                    MuMuSelectOption(value: 'password', label: '使用密码验证'),
                    MuMuSelectOption(value: 'click', label: '本机点击确认'),
                    MuMuSelectOption(value: 'password-click', label: '密码或点击均可'),
                  ],
                  onChanged: approveFixed
                      ? null
                      : (value) => _write(kOptionApproveMode, value),
                ),
                hint: '决定对方发起连接时需要密码验证还是由你在本机确认。',
              ),
              if (usePassword) ...[
                _selectRow(
                  '验证密码方式',
                  MuMuSelect<String>(
                    value: method,
                    options: const [
                      MuMuSelectOption(
                          value: kUseTemporaryPassword, label: '使用一次性密码'),
                      MuMuSelectOption(
                          value: kUsePermanentPassword, label: '使用固定密码'),
                      MuMuSelectOption(
                          value: kUseBothPasswords, label: '一次性或固定密码'),
                    ],
                    onChanged: methodFixed
                        ? null
                        : (value) => _write(kOptionVerificationMethod, value),
                  ),
                  hint: '选择允许对方使用哪类密码登录本机。',
                ),
                if (showOneTime) ...[
                  _selectRow(
                    '一次性密码长度',
                    MuMuSelect<String>(
                      value: ['8', '10'].contains(length) ? length : '6',
                      options: const [
                        MuMuSelectOption(value: '6', label: '6 位'),
                        MuMuSelectOption(value: '8', label: '8 位'),
                        MuMuSelectOption(value: '10', label: '10 位'),
                      ],
                      onChanged: fixed(lengthKey)
                          ? null
                          : (value) => _write(lengthKey, value),
                    ),
                    hint: '修改长度后会自动刷新当前的一次性密码。',
                  ),
                  _MuMuSwitchRow(
                    title: '允许纯数字一次性密码',
                    subtitle: '开启后一次性密码可以只包含数字，方便手机输入。',
                    value: option(kOptionAllowNumericOneTimePassword) == 'Y',
                    onChanged: otpNumericFixed
                        ? null
                        : (value) => _write(
                            kOptionAllowNumericOneTimePassword,
                            bool2option(
                                kOptionAllowNumericOneTimePassword, value)),
                  ),
                ],
                if (showPermanent)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                '固定密码',
                                style: muMuText(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w600,
                                  color: MuMuPalette.ink,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                isWindows
                                    ? host.passwordLabel
                                    : '保存在本机的长期登录密码。',
                                style: muMuText(
                                  fontSize: 11.5,
                                  color: MuMuPalette.inkMuted,
                                  height: 1.4,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 12),
                        OutlinedButton(
                          style: OutlinedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 12, vertical: 6),
                            minimumSize: const Size(0, 34),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          onPressed:
                              permanentFixed ? null : () => setPasswordDialog(),
                          child: Text(
                            '设置 / 修改',
                            style: muMuText(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: MuMuPalette.forest,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ],
          ),
          MuMuSettingsCard(
            title: '访问权限',
            subtitle: '本机默认权限。完全访问和仅查看会覆盖下方开关，已建立的会话请在连接管理中核对。',
            icon: Icons.shield_outlined,
            children: [
              _selectRow(
                '访问模式',
                MuMuSelect<String>(
                  value: mode,
                  options: const [
                    MuMuSelectOption(value: 'custom', label: '自定义权限'),
                    MuMuSelectOption(value: 'full', label: '完全访问'),
                    MuMuSelectOption(value: 'view', label: '仅查看屏幕'),
                  ],
                  onChanged:
                      accessFixed ? null : (v) => _write(kOptionAccessMode, v),
                ),
                hint: '自定义模式按下方开关逐项允许，实际连接还受服务端策略约束。',
              ),
              const SizedBox(height: 4),
              LayoutBuilder(
                builder: (context, constraints) {
                  final labelWidth =
                      MediaQuery.textScalerOf(context).scale(14) * 10;
                  final twoColumns =
                      constraints.maxWidth >= 2 * (110 + labelWidth);
                  final forced =
                      mode == 'full' ? true : (mode == 'view' ? false : null);
                  final tiles = perms.map((def) {
                    final value =
                        forced ?? option2bool(def.key, option(def.key));
                    final enabled = forced == null && !fixed(def.key);
                    return SizedBox(
                      width: twoColumns
                          ? (constraints.maxWidth - 14) / 2
                          : constraints.maxWidth,
                      child: _MuMuSwitchRow(
                        title: def.label,
                        value: value,
                        onChanged: enabled
                            ? (next) =>
                                _write(def.key, bool2option(def.key, next))
                            : null,
                      ),
                    );
                  }).toList();
                  return Wrap(
                    spacing: 14,
                    runSpacing: 0,
                    children: tiles,
                  );
                },
              ),
            ],
          ),
          if (isWindows &&
              !isTcpTunnelingMenuHidden() &&
              !bind.isDisableSettings())
            MuMuUsbHost(
                canShare: !_writing &&
                    (mode == 'full' ||
                        (mode == 'custom' &&
                            host.options.containsKey(kOptionEnableTunnel) &&
                            option2bool(kOptionEnableTunnel,
                                option(kOptionEnableTunnel))))),
        ]);
      },
    );
  }
}

class _GeneralTab extends StatefulWidget {
  const _GeneralTab({Key? key}) : super(key: key);

  @override
  State<_GeneralTab> createState() => _GeneralTabState();
}

class _GeneralTabState extends State<_GeneralTab> {
  bool _serviceBusy = false;
  bool _hwcodec = mainGetBoolOptionSync(kOptionEnableHwcodec);
  bool _abr = mainGetBoolOptionSync(kOptionEnableAbr);
  bool _directx = mainGetBoolOptionSync(kOptionDirectxCapture);
  bool _openNewTab = mainGetLocalBoolOptionSync(kOptionOpenNewConnInTabs);
  bool _confirmClose =
      mainGetLocalBoolOptionSync(kOptionEnableConfirmClosingTabs);
  bool _keepAwake =
      mainGetLocalBoolOptionSync(kOptionKeepAwakeDuringOutgoingSessions);
  bool _shortcutsEnabled = ShortcutModel.isEnabled();

  Future<void> _toggleService(bool start) async {
    if (_serviceBusy) return;
    setState(() => _serviceBusy = true);
    try {
      await changeHostService(context, start);
    } finally {
      if (mounted) setState(() => _serviceBusy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return _tabBody(context, [
      if (!bind.isOutgoingOnly()) _buildServiceCard(),
      const _LanguageCard(),
      _buildFeedbackCard(),
      _buildPerformanceCard(),
      _buildSessionCard(),
      _buildShortcutsCard(),
    ]);
  }

  Widget _buildServiceCard() {
    return AnimatedBuilder(
      animation: gFFI.serverModel,
      builder: (context, _) {
        final host = gFFI.serverModel.host;
        final installed = isWindows && bind.mainIsInstalled();
        final stopped = isWindows
            ? installed
                ? host.needsStart
                : host.stopped
            : mainGetBoolOptionSync(kOptionStopService);
        final status = gFFI.serverModel.connectStatus;
        final issue = gFFI.serverModel.localServiceIssue;
        String label;
        String description;
        Color color;
        if (issue != null) {
          label = issue.label;
          description = issue.hint;
          color = MuMuPalette.amber;
        } else if (stopped) {
          label = '已停用远程连接';
          description = '本机已停止接受远程连接请求。';
          color = MuMuPalette.amber;
        } else if (status == 1) {
          label = '本机在线';
          description = '连接仍需满足验证方式与访问权限。';
          color = MuMuPalette.online;
        } else if (status == 0) {
          label = '正在连接…';
          description = '尚未确认在线，请稍候。';
          color = MuMuPalette.amber;
        } else {
          label = '本机未确认在线';
          description = '请检查网络连接和服务状态。';
          color = MuMuPalette.coral;
        }
        final rawId = gFFI.serverModel.deviceId;
        return MuMuSettingsCard(
          title: '本机服务',
          subtitle: '$kMuMuAppDisplayName服务负责接受其他设备的远程控制。',
          icon: Icons.dns_outlined,
          trailing: !serviceActionAllowed(host, stopped)
              ? null
              : SizedBox(
                  height: 36,
                  child: stopped
                      ? ElevatedButton.icon(
                          onPressed:
                              _serviceBusy ? null : () => _toggleService(true),
                          icon: const Icon(Icons.play_arrow_rounded, size: 17),
                          label: Text(
                            _serviceBusy ? '处理中…' : '启动服务',
                            style: muMuText(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
                            ),
                          ),
                        )
                      : OutlinedButton.icon(
                          onPressed:
                              _serviceBusy ? null : () => _toggleService(false),
                          icon: const Icon(Icons.stop_rounded, size: 17),
                          label: Text(
                            _serviceBusy ? '处理中…' : '停止服务',
                            style: muMuText(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: MuMuPalette.ink,
                            ),
                          ),
                        ),
                ),
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
              decoration: BoxDecoration(
                color: MuMuPalette.surfaceMuted,
                borderRadius: BorderRadius.circular(13),
                border: Border.all(color: MuMuPalette.border),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 9,
                    height: 9,
                    margin: const EdgeInsets.only(top: 4),
                    decoration: BoxDecoration(
                      color: color,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          label,
                          style: muMuText(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                            color: MuMuPalette.ink,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          description,
                          style: muMuText(
                            fontSize: 11.5,
                            color: MuMuPalette.inkMuted,
                            height: 1.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            if (isWindows) ...[
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                      child: Text(installed
                          ? 'Windows 服务 · ${host.serviceLabel}\n开机自启 · ${host.startupLabel}'
                          : '便携运行 · Windows 服务 ${host.serviceLabel}\n开机自启 · ${host.startupLabel}')),
                  IconButton(
                    tooltip: '重新读取本机服务',
                    icon: const Icon(Icons.refresh_rounded, size: 18),
                    onPressed: _serviceBusy
                        ? null
                        : () => gFFI.serverModel.readHostStatus(),
                  ),
                ],
              ),
              Text(
                  '无人值守 · ${host.unattended(installed: installed, online: status == 1)}',
                  style: muMuText(fontSize: 12, color: MuMuPalette.inkMuted)),
            ],
            const SizedBox(height: 10),
            Row(
              children: [
                Text(
                  '本机 ID',
                  style: muMuText(
                    fontSize: 12,
                    color: MuMuPalette.inkMuted,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: SelectableText(
                    rawId.isEmpty ? '正在获取…' : rawId,
                    style: muMuText(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: MuMuPalette.forest,
                      mono: true,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                SizedBox(
                  height: 32,
                  child: OutlinedButton.icon(
                    onPressed: rawId.isEmpty
                        ? null
                        : () {
                            Clipboard.setData(ClipboardData(text: rawId));
                            showToast('已复制本机 ID');
                          },
                    icon: const Icon(Icons.copy_rounded, size: 14),
                    label: Text(
                      '复制',
                      style: muMuText(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: MuMuPalette.forest,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        );
      },
    );
  }

  Widget _buildFeedbackCard() {
    return MuMuSettingsCard(
      title: '问题反馈',
      subtitle: '收集最近 7 天的脱敏日志和连接分段数据，发送前可预览。',
      icon: Icons.feedback_outlined,
      trailing: OutlinedButton.icon(
        onPressed: () => showMuMuFeedbackDialog(context),
        icon: const Icon(Icons.bug_report_outlined, size: 16),
        label: const Text('一键反馈'),
      ),
      children: const [
        Text('反馈包会包含采集、编码、传输、解码阶段的 FPS/码率、连接方式、延迟、版本通道和错误堆栈。密码、令牌和本地路径会脱敏。'),
      ],
    );
  }

  Widget _buildPerformanceCard() {
    final hasHw = bind.mainHasHwcodec() || bind.mainHasVram();
    final showAbr = !bind.isOutgoingOnly();
    final showDirectx = isWindows && !bind.isOutgoingOnly();
    if (!hasHw && !showAbr && !showDirectx) {
      return const SizedBox.shrink();
    }
    return MuMuSettingsCard(
      title: '画面与性能',
      subtitle: '调整远程画面传输与解码方式，这些选项对本机及远程会话生效。',
      icon: Icons.memory_rounded,
      children: [
        if (hasHw)
          _MuMuSwitchRow(
            title: '启用硬件编解码',
            subtitle: '使用显卡加速编解码，降低 CPU 占用（需要重启服务或会话后完全生效）。',
            value: _hwcodec,
            onChanged: (v) async {
              setState(() => _hwcodec = v);
              await mainSetBoolOption(kOptionEnableHwcodec, v);
              if (v) {
                bind.mainCheckHwcodec();
              }
            },
          ),
        if (showAbr)
          _MuMuSwitchRow(
            title: '自适应码率',
            subtitle: '根据网络状况自动调整画质，网络较差时优先保持流畅。',
            value: _abr,
            onChanged: (v) async {
              setState(() => _abr = v);
              await mainSetBoolOption(kOptionEnableAbr, v);
            },
          ),
        if (showDirectx)
          _MuMuSwitchRow(
            title: '使用 DirectX 采集屏幕',
            subtitle: '在兼容的显卡驱动下可提升屏幕采集效率。',
            value: _directx,
            onChanged: (v) async {
              setState(() => _directx = v);
              await mainSetBoolOption(kOptionDirectxCapture, v);
            },
          ),
      ],
    );
  }

  Widget _buildSessionCard() {
    return MuMuSettingsCard(
      title: '远程会话',
      subtitle: '控制连接打开方式与会话期间的电源行为。',
      icon: Icons.desktop_access_disabled_rounded,
      children: [
        _MuMuSwitchRow(
          title: '在新标签页中打开连接',
          subtitle: isWindows
              ? '开启后，可以在同一远控窗口的屏幕墙查看多个会话。关闭后，新连接在独立窗口中打开。'
              : '关闭后，新连接在独立窗口中打开。',
          value: _openNewTab,
          onChanged: (v) async {
            setState(() => _openNewTab = v);
            await mainSetLocalBoolOption(kOptionOpenNewConnInTabs, v);
          },
        ),
        _MuMuSwitchRow(
          title: '关闭多个标签页前确认',
          subtitle: '避免误关闭正在进行的远程会话。',
          value: _confirmClose,
          onChanged: (v) async {
            setState(() => _confirmClose = v);
            await mainSetLocalBoolOption(kOptionEnableConfirmClosingTabs, v);
          },
        ),
        _MuMuSwitchRow(
          title: '远程控制时保持本机唤醒',
          subtitle: '发起远程连接期间阻止电脑自动休眠。',
          value: _keepAwake,
          onChanged: (v) async {
            setState(() => _keepAwake = v);
            await mainSetLocalBoolOption(
                kOptionKeepAwakeDuringOutgoingSessions, v);
          },
        ),
      ],
    );
  }

  Widget _buildShortcutsCard() {
    return MuMuSettingsCard(
      title: '键盘快捷键',
      subtitle: '在远程会话中使用快捷键快速执行常用操作。',
      icon: Icons.keyboard_alt_outlined,
      trailing: SizedBox(
        height: 34,
        child: OutlinedButton.icon(
          onPressed: () {
            Navigator.of(context).push(MaterialPageRoute(
              builder: (_) => const DesktopKeyboardShortcutsPage(),
            ));
          },
          icon: const Icon(Icons.edit_outlined, size: 15),
          label: Text(
            '配置快捷键',
            style: muMuText(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: MuMuPalette.forest,
            ),
          ),
        ),
      ),
      children: [
        _MuMuSwitchRow(
          title: '启用远程会话键盘快捷键',
          subtitle: '关闭后不会拦截本机快捷键，也不会向远程端发送快捷操作。',
          value: _shortcutsEnabled,
          onChanged: (v) async {
            await ShortcutModel.setEnabled(v);
            if (mounted) {
              setState(() => _shortcutsEnabled = v);
            }
          },
        ),
      ],
    );
  }
}

class _LanguageCard extends StatefulWidget {
  const _LanguageCard({Key? key}) : super(key: key);

  @override
  State<_LanguageCard> createState() => _LanguageCardState();
}

class _LanguageCardState extends State<_LanguageCard> {
  late Future<String> _langsFuture;
  late String _current;

  @override
  void initState() {
    super.initState();
    _langsFuture = bind.mainGetLangs();
    _current = bind.mainGetLocalOption(key: kCommConfKeyLang);
    if (_current.isEmpty) {
      _current = defaultOptionLang;
    }
  }

  @override
  Widget build(BuildContext context) {
    final fixed = isOptionFixed(kCommConfKeyLang);
    return FutureBuilder<String>(
      future: _langsFuture,
      builder: (context, snapshot) {
        final options = <MuMuSelectOption<String>>[
          MuMuSelectOption(
            value: defaultOptionLang,
            label: '默认（简体中文）',
          ),
        ];
        if (snapshot.hasData) {
          try {
            final decoded = jsonDecode(snapshot.data!);
            if (decoded is List) {
              for (final item in decoded) {
                if (item is List && item.length >= 2) {
                  final code = item[0].toString();
                  final name = item[1].toString();
                  if (code == defaultOptionLang) continue;
                  options.add(MuMuSelectOption(value: code, label: name));
                }
              }
            }
          } catch (_) {
            // Keep the default option when the language list is malformed.
          }
        }
        if (!options.any((o) => o.value == _current)) {
          _current = defaultOptionLang;
        }
        return MuMuSettingsCard(
          title: '界面语言',
          subtitle: '切换后所有窗口会重新加载以应用新语言。',
          icon: Icons.translate_rounded,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    '显示语言',
                    style: muMuText(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                MuMuSelect<String>(
                  width: 230,
                  value: _current,
                  options: options,
                  onChanged: fixed
                      ? null
                      : (key) async {
                          setState(() => _current = key);
                          await bind.mainSetLocalOption(
                              key: kCommConfKeyLang, value: key);
                          await bind.mainChangeLanguage(lang: key);
                          await reloadAllWindows();
                        },
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              '默认语言为简体中文。',
              style: muMuText(
                fontSize: 11.5,
                color: MuMuPalette.inkMuted,
              ),
            ),
          ],
        );
      },
    );
  }
}

class _NetworkTab extends StatefulWidget {
  const _NetworkTab();

  @override
  State<_NetworkTab> createState() => _NetworkTabState();
}

class _NetworkTabState extends State<_NetworkTab> {
  final _usingPublicServer = bind.mainIsUsingPublicServer();
  bool _locked = bind.mainIsInstalled();

  Future<int?> _readContributorActiveCount(String nodeId) async {
    if (nodeId.isEmpty) return null;
    try {
      // Desktop video sessions are not contributor relay usage. Only a
      // managed hbbr worker may provide this count through the dedicated
      // status channel. Until that worker is running, do not send a made-up
      // heartbeat count to production.
      final raw =
          await bind.mainGetCommon(key: 'mumudesk-contributor-active-count');
      final value = jsonDecode(raw);
      if (value is! Map ||
          value['source'] != 'hbbr' ||
          value['node_id']?.toString() != nodeId ||
          value['active_count'] is! num) return null;
      final count = (value['active_count'] as num).toInt();
      return count >= 0 ? count : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> _unlock() async {
    void unlocked() {
      if (mounted) setState(() => _locked = false);
    }

    final pin = bind.mainGetUnlockPin();
    if (pin.isNotEmpty && !isUnlockPinDisabled()) {
      checkUnlockPinDialog(pin, unlocked);
    } else if (await callMainCheckSuperUserPermission()) {
      unlocked();
    }
  }

  Widget _option(String key, String label, String detail,
      {bool local = false}) {
    // disable-udp is an opt-in flag. Unlike enable-* an empty value means off.
    final value = local
        ? mainGetLocalBoolOptionSync(key)
        : key == kOptionDisableUdp
            ? bind.mainGetOptionSync(key: key) == 'Y'
            : mainGetBoolOptionSync(key);
    final fixed = isOptionFixed(key);
    return _MuMuSwitchRow(
      title: label,
      subtitle: fixed ? '此选项已由管理员锁定。' : detail,
      value: value,
      onChanged: fixed || (!local && _locked)
          ? null
          : (next) async {
              if (local) {
                await mainSetLocalBoolOption(key, next);
              } else if (key == kOptionDisableUdp) {
                await bind.mainSetOption(key: key, value: next ? 'Y' : 'N');
              } else {
                await mainSetBoolOption(key, next);
                if (key == 'allow-mumudesk-shared-relay') {
                  gFFI.serverModel.relayDirectory.refresh(manual: true);
                }
              }
              if (mounted) setState(() {});
            },
    );
  }

  @override
  Widget build(BuildContext context) {
    final webRtc = mainGetLocalBoolOptionSync(kOptionEnableWebrtc);
    final noDirect = !webRtc &&
        !mainGetLocalBoolOptionSync(kOptionEnableTcpPunch) &&
        !mainGetLocalBoolOptionSync(kOptionEnableUdpPunch) &&
        !mainGetLocalBoolOptionSync(kOptionEnableIpv6Punch);
    final proxy =
        bind.mainGetBuildinOption(key: kOptionHideProxySetting) != 'Y';
    final webSocket =
        bind.mainGetBuildinOption(key: kOptionHideWebSocketSetting) != 'Y';
    return SwitchTheme(
      data: SwitchTheme.of(context).copyWith(
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      child: _tabBody(context, [
        if (isWindows && appName == 'MuMuDesk') ...[
          MuMuDirectoryCard(gFFI.serverModel.relayDirectory),
          MuMuContributorCard(readActiveCount: _readContributorActiveCount),
        ],
        if (!bind.isIncomingOnly())
          MuMuSettingsCard(
            icon: Icons.route_outlined,
            title: '直连方式',
            subtitle: noDirect
                ? '全部关闭时仍会尝试 TCP，直连失败后自动使用中转。'
                : '直连失败时自动使用中转。设备的强制中转设置优先。',
            children: [
              _option(kOptionEnableTcpPunch, 'TCP 打洞', '在 UDP 受限的网络中也能尝试直连。',
                  local: true),
              _option(kOptionEnableUdpPunch, 'UDP 打洞', '尝试在两台设备之间建立 UDP 通道。',
                  local: true),
              _option(kOptionEnableIpv6Punch, 'IPv6 P2P', '双方网络均支持 IPv6 时尝试直连。',
                  local: true),
              _option(kOptionEnableWebrtc, 'WebRTC P2P', '开启后可调整等待直连的时间。',
                  local: true),
              if (isWindows && appName == 'MuMuDesk')
                _option('allow-mumudesk-shared-relay', '允许使用朋友共享的中转',
                    '双方开启后，可选用管理员已核准的共享节点。节点能看到网络地址和流量，画面与输入保持端到端加密。'),
              if (webRtc) const _RelayDelay(),
            ],
          ),
        if (proxy || webSocket)
          MuMuSettingsCard(
            icon: Icons.settings_ethernet_rounded,
            title: '代理与传输',
            subtitle: _locked ? '解锁后可修改本机的网络设置。' : null,
            trailing: _locked
                ? OutlinedButton.icon(
                    onPressed: _unlock,
                    icon: const Icon(Icons.lock_outline_rounded, size: 15),
                    label: const Text('解锁'),
                  )
                : null,
            children: [
              if (proxy)
                MuMuProxyRow(onTap: _locked ? null : changeSocks5Proxy),
              if (webSocket)
                _option(kOptionAllowWebSocket, '使用 WebSocket',
                    '网络受限时使用，需服务器支持。常规连接将使用中转。'),
              FutureBuilder<bool>(
                future: _usingPublicServer,
                builder: (context, snapshot) {
                  if (snapshot.data != false) return const SizedBox.shrink();
                  return Column(children: [
                    if (webSocket) const Divider(height: 1),
                    if (!bind.isOutgoingOnly()) ...[
                      _option(kOptionDisableUdp, '仅用 TCP 连接 ID 服务器',
                          '仅停用与 ID 服务器的 UDP 通信，保留设备的 UDP 打洞偏好。'),
                      const Divider(height: 1),
                    ],
                    _option(kOptionAllowInsecureTLSFallback, '允许不安全的 TLS 回退',
                        '证书验证失败时仍继续连接，存在安全风险。建议保持关闭。'),
                  ]);
                },
              ),
            ],
          ),
      ]),
    );
  }
}

class MuMuProxyRow extends StatelessWidget {
  final VoidCallback? onTap;
  const MuMuProxyRow({super.key, this.onTap});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: MuMuPalette.surfaceMuted,
      shape: RoundedRectangleBorder(
        side: const BorderSide(color: MuMuPalette.border),
        borderRadius: BorderRadius.circular(14),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('SOCKS5 / HTTP(S) 代理',
                      style: muMuText(fontWeight: FontWeight.w600)),
                  const SizedBox(height: 4),
                  Text('使用代理时，远程连接将通过中转。',
                      style: muMuText(
                          fontSize: 12,
                          color: MuMuPalette.inkMuted,
                          height: 1.45)),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Text(onTap == null ? '已锁定' : '配置',
                style: muMuText(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: onTap == null
                        ? MuMuPalette.inkMuted
                        : MuMuPalette.tealDark)),
            const SizedBox(width: 4),
            Icon(
                onTap == null
                    ? Icons.lock_outline_rounded
                    : Icons.chevron_right_rounded,
                color:
                    onTap == null ? MuMuPalette.inkMuted : MuMuPalette.tealDark,
                size: 18),
          ]),
        ),
      ),
    );
  }
}

class _RelayDelay extends StatefulWidget {
  const _RelayDelay();

  @override
  State<_RelayDelay> createState() => _RelayDelayState();
}

class _RelayDelayState extends State<_RelayDelay> {
  String _saved = bind.mainGetLocalOption(key: kOptionRelayFallbackDelay);
  late String _value = _saved;

  @override
  Widget build(BuildContext context) {
    final enabled = !isOptionFixed(kOptionRelayFallbackDelay);
    final valid = _value.isEmpty ||
        (!_value.endsWith('.') && (double.tryParse(_value) ?? 0) > 0);
    return Row(children: [
      Expanded(
        child: Text('中转等待时间（秒）', style: muMuText(fontSize: 13)),
      ),
      SizedBox(
        width: 84,
        child: TextFormField(
          initialValue: _saved,
          enabled: enabled,
          inputFormatters: [
            FilteringTextInputFormatter.allow(
                RegExp(r'^([0-9]|[1-9][0-9])(\.[0-9]?)?$')),
          ],
          decoration: const InputDecoration(hintText: '2.5'),
          onChanged: (value) => setState(() => _value = value),
        ),
      ),
      if (enabled && _value != _saved) ...[
        const SizedBox(width: 8),
        ElevatedButton(
          onPressed: !valid
              ? null
              : () async {
                  await bind.mainSetLocalOption(
                      key: kOptionRelayFallbackDelay, value: _value);
                  if (mounted) {
                    setState(() => _saved = bind.mainGetLocalOption(
                        key: kOptionRelayFallbackDelay));
                  }
                },
          child: const Text('应用'),
        ),
      ],
    ]);
  }
}

class _DisplayTab extends StatefulWidget {
  const _DisplayTab({Key? key}) : super(key: key);

  @override
  State<_DisplayTab> createState() => _DisplayTabState();
}

class _DisplayTabState extends State<_DisplayTab> {
  late String _imageQuality;
  late String _viewStyle;
  late String _codec;
  late final Widget _qualityControls = customImageQualitySetting();

  @override
  void initState() {
    super.initState();
    _imageQuality =
        bind.mainGetUserDefaultOption(key: kOptionImageQuality).trim();
    if (_imageQuality.isEmpty) _imageQuality = kRemoteImageQualityBalanced;
    _viewStyle = bind.mainGetUserDefaultOption(key: kOptionViewStyle).trim();
    if (_viewStyle.isEmpty) _viewStyle = kRemoteViewStyleAdaptive;
    _codec = bind.mainGetUserDefaultOption(key: kOptionCodecPreference).trim();
    if (_codec.isEmpty) _codec = 'auto';
  }

  Future<void> _setOption(String key, String value) async {
    await bind.mainSetUserDefaultOption(key: key, value: value);
  }

  Widget _displayDefault(String key, String title, String subtitle) {
    final locked = isOtherDefaultSettingReadOnly(key);
    return _MuMuSwitchRow(
      title: title,
      subtitle: locked ? '管理员已锁定' : subtitle,
      value: getOtherDefaultSettingOption(key) == 'Y',
      onChanged: locked
          ? null
          : (v) async {
              await setOtherDefaultSettingOption(
                  key, v ? 'Y' : defaultOptionNo);
              if (mounted) setState(() {});
            },
    );
  }

  List<MuMuSelectOption<String>> _codecOptions() {
    final options = <MuMuSelectOption<String>>[
      const MuMuSelectOption(value: 'auto', label: '自动'),
      const MuMuSelectOption(value: 'vp8', label: 'VP8'),
      const MuMuSelectOption(value: 'vp9', label: 'VP9'),
      const MuMuSelectOption(value: 'av1', label: 'AV1'),
    ];
    try {
      final decoded = jsonDecode(bind.mainSupportedHwdecodings());
      if (decoded is Map) {
        if (decoded['h264'] == true) {
          options.add(
            const MuMuSelectOption(value: 'h264', label: 'H.264（硬件解码）'),
          );
        }
        if (decoded['h265'] == true) {
          options.add(
            const MuMuSelectOption(value: 'h265', label: 'H.265（硬件解码）'),
          );
        }
      }
    } catch (_) {
      // Ignore unsupported hardware codec probes.
    }
    if (!options.any((o) => o.value == _codec)) {
      options.add(MuMuSelectOption(value: _codec, label: '$_codec（当前）'));
    }
    return options;
  }

  @override
  Widget build(BuildContext context) {
    final qualityLocked = isOptionFixed(kOptionImageQuality);
    final viewLocked = isOptionFixed(kOptionViewStyle);
    void changeQuality(String v) {
      setState(() => _imageQuality = v);
      _setOption(kOptionImageQuality, v);
    }

    return _tabBody(context, [
      const _TextScaleCard(),
      if (isMuMuDeskWindows)
        MuMuSettingsCard(
          title: '手柄透传',
          icon: Icons.sports_esports_rounded,
          subtitle: '在玩游戏的这台被控电脑上安装。主控电脑只需连接手柄，在远程工具栏选择「手柄」。',
          children: [
            AnimatedBuilder(
              animation: gFFI.serverModel,
              builder: (_, __) {
                final status = switch (gFFI.serverModel.host.gamepadDriver) {
                  'running' => '本机驱动已运行，手柄是否接入请看会话回执。',
                  'stopped' => '本机已安装驱动但未运行，请按安装提示重启或修复驱动。',
                  'missing' => '本机未安装 ViGEmBus。',
                  'pending' => '驱动状态正在变化，请稍后刷新。',
                  _ => '未能读取本机驱动状态。',
                };
                return Text(status, style: muMuText(fontSize: 13));
              },
            ),
            const SizedBox(height: 12),
            Wrap(spacing: 10, runSpacing: 6, children: [
              TextButton.icon(
                onPressed: () => gFFI.serverModel.readHostStatus(),
                icon: const Icon(Icons.refresh_rounded, size: 17),
                label: const Text('刷新驱动状态'),
              ),
              OutlinedButton.icon(
                icon: Icon(Icons.extension_outlined, size: 17),
                onPressed: installBundledViGEmBus,
                label: Text('安装或维护 ViGEmBus 1.22.0'),
              ),
            ]),
          ],
        ),
      MuMuSettingsCard(
        title: '远程画面',
        subtitle: '新设备连接时使用这些默认值。已有设备可以在会话工具栏单独调整。',
        icon: Icons.hd_outlined,
        children: [
          Text(
            '默认画质',
            style: muMuText(fontSize: 13, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          _ChoiceTile<String>(
            value: kRemoteImageQualityBest,
            groupValue: _imageQuality,
            title: '最佳画质',
            subtitle: '画面最清晰，占用带宽较高，适合高速网络。',
            onChanged: qualityLocked ? null : changeQuality,
          ),
          _ChoiceTile<String>(
            value: kRemoteImageQualityBalanced,
            groupValue: _imageQuality,
            title: '均衡',
            subtitle: '在清晰度与流畅度之间自动平衡，推荐日常使用。',
            onChanged: qualityLocked ? null : changeQuality,
          ),
          _ChoiceTile<String>(
            value: kRemoteImageQualityLow,
            groupValue: _imageQuality,
            title: '低延迟',
            subtitle: '优先保证操作响应速度，适合弱网环境。',
            onChanged: qualityLocked ? null : changeQuality,
          ),
          _ChoiceTile<String>(
            value: kRemoteImageQualityCustom,
            groupValue: _imageQuality,
            title: '自定义',
            subtitle: '调节码率和帧率上限。实际帧率取决于网络和两端设备能力。',
            onChanged: qualityLocked ? null : changeQuality,
          ),
          Offstage(
              offstage: _imageQuality != kRemoteImageQualityCustom,
              child: _qualityControls),
          _displayDefault(kOptionI444, '真彩色（4:4:4）', '减少小字和彩色边缘失真，需要兼容的编码器。'),
          _displayDefault(
              kOptionShowQualityMonitor, '显示画质信息', '在远控窗口查看码率、帧率、延迟和编码。'),
          const SizedBox(height: 8),
          Text(
            '画面缩放',
            style: muMuText(fontSize: 13, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          _ChoiceTile<String>(
            value: kRemoteViewStyleAdaptive,
            groupValue: _viewStyle,
            title: '自适应窗口',
            subtitle: '按窗口大小等比例缩放远程画面，推荐。',
            onChanged: viewLocked
                ? null
                : (v) {
                    setState(() => _viewStyle = v);
                    _setOption(kOptionViewStyle, v);
                  },
          ),
          _ChoiceTile<String>(
            value: kRemoteViewStyleOriginal,
            groupValue: _viewStyle,
            title: '原始比例',
            subtitle: '保持远程桌面原始分辨率显示，超出部分可滚动查看。',
            onChanged: viewLocked
                ? null
                : (v) {
                    setState(() => _viewStyle = v);
                    _setOption(kOptionViewStyle, v);
                  },
          ),
        ],
      ),
      MuMuSettingsCard(
        title: '多屏与鼠标',
        subtitle: '连接多屏设备后，可以在工具栏选择单屏、全部屏幕或分窗口查看。',
        icon: Icons.monitor_outlined,
        children: [
          _displayDefault(kKeyShowMonitorsToolbar, '工具栏显示屏幕编号', '快速切换被控端的显示器。'),
          _displayDefault(kKeyShowDisplaysAsIndividualWindows, '每个屏幕在独立窗口中打开',
              '在多个窗口中分别查看被控端的屏幕。'),
          _displayDefault(kKeyUseAllMyDisplaysForTheRemoteSession, '使用本机所有显示器',
              '两端都有多个屏幕时，按屏幕顺序分配远程画面。'),
          _displayDefault(
              kOptionShowRemoteCursor, '显示被控端鼠标', '默认隐藏。连接后也可在工具栏随时切换。'),
          _displayDefault(
              kOptionFollowRemoteCursor, '跟随被控端鼠标', '多屏会话自动切屏，保持上方的鼠标显示设置。'),
          _displayDefault(
              kOptionFollowRemoteWindow, '跟随被控端窗口焦点', '自动切换至当前活动窗口所在的屏幕。'),
        ],
      ),
      MuMuSettingsCard(
        title: '视频编码',
        subtitle: '选择远程画面使用的编码格式，自动模式会按设备和网络情况选择。',
        icon: Icons.video_settings_outlined,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '编码偏好',
                  style: muMuText(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              MuMuSelect<String>(
                width: 230,
                value: _codec,
                options: _codecOptions(),
                onChanged: isOptionFixed(kOptionCodecPreference)
                    ? null
                    : (v) {
                        setState(() => _codec = v);
                        _setOption(kOptionCodecPreference, v);
                      },
              ),
            ],
          ),
        ],
      ),
    ]);
  }
}

class _TextScaleCard extends StatelessWidget {
  const _TextScaleCard({Key? key}) : super(key: key);

  void _setScale(double value, {bool persist = true}) {
    final next = clampMuMuTextScale((value * 20).round() / 20);
    if (mumuTextScale.value != next) {
      mumuTextScale.value = next;
    }
    if (persist) {
      bind.mainSetLocalOption(
        key: kMuMuTextScaleKey,
        value: next.toStringAsFixed(2),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final scale = mumuTextScale.value;
      final percent = (scale * 100).round();
      final preset = <String, double>{
        '小': 0.90,
        '标准': 1.00,
        '大': 1.15,
        '特大': 1.30,
      };
      return MuMuSettingsCard(
        title: '界面文字大小',
        subtitle: '调整$kMuMuAppDisplayName界面的文字显示比例，立即生效并自动保存。',
        icon: Icons.format_size_rounded,
        trailing: TextButton(
          onPressed: scale == 1.0 ? null : () => _setScale(1.0),
          child: Text(
            '恢复默认',
            style: muMuText(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: scale == 1.0 ? MuMuPalette.inkFaint : MuMuPalette.teal,
            ),
          ),
        ),
        children: [
          Row(
            children: [
              _ScaleStepButton(
                icon: Icons.remove_rounded,
                tooltip: '减小文字',
                onTap: scale > kMuMuMinTextScale
                    ? () => _setScale(scale - 0.05)
                    : null,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    trackHeight: 5,
                    thumbShape: const RoundSliderThumbShape(
                      enabledThumbRadius: 9,
                    ),
                    overlayShape: const RoundSliderOverlayShape(
                      overlayRadius: 17,
                    ),
                  ),
                  child: Slider(
                    value: scale,
                    min: kMuMuMinTextScale,
                    max: kMuMuMaxTextScale,
                    divisions: 9,
                    label: '$percent%',
                    onChanged: (v) => _setScale(v, persist: false),
                    onChangeEnd: (v) => _setScale(v),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              _ScaleStepButton(
                icon: Icons.add_rounded,
                tooltip: '增大文字',
                onTap: scale < kMuMuMaxTextScale
                    ? () => _setScale(scale + 0.05)
                    : null,
              ),
              const SizedBox(width: 12),
              Container(
                width: 66,
                height: 38,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: MuMuPalette.forest,
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Text(
                  '$percent%',
                  style: muMuText(
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                    color: Colors.white,
                    mono: true,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: preset.entries.map((entry) {
              final selected = (entry.value * 100).round() == percent;
              return _PresetChip(
                label: '${entry.key} ${(entry.value * 100).round()}%',
                selected: selected,
                onTap: () => _setScale(entry.value),
              );
            }).toList(),
          ),
          const SizedBox(height: 14),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
            decoration: BoxDecoration(
              color: MuMuPalette.surfaceMuted,
              borderRadius: BorderRadius.circular(13),
              border: Border.all(color: MuMuPalette.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '实时预览',
                  style: muMuText(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: MuMuPalette.inkMuted,
                  ),
                ),
                const SizedBox(height: 5),
                Text(
                  '输入设备 ID，安全远程控制另一台电脑。$kMuMuAppDisplayName',
                  style: muMuText(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: MuMuPalette.ink,
                    height: 1.45,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Text(
            '范围 85% – 130%，远程会话窗口会在下次打开时应用新的文字大小。',
            style: muMuText(
              fontSize: 11.5,
              color: MuMuPalette.inkMuted,
              height: 1.5,
            ),
          ),
        ],
      );
    });
  }
}

class _ScaleStepButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;

  const _ScaleStepButton({
    Key? key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    return Tooltip(
      message: tooltip,
      child: Material(
        color: MuMuPalette.surfaceMuted,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(11),
          side: const BorderSide(color: MuMuPalette.border),
        ),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(11),
          child: SizedBox(
            width: 38,
            height: 38,
            child: Icon(
              icon,
              size: 19,
              color: enabled ? MuMuPalette.ink : MuMuPalette.inkFaint,
            ),
          ),
        ),
      ),
    );
  }
}

class _PresetChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _PresetChip({
    Key? key,
    required this.label,
    required this.selected,
    required this.onTap,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected ? MuMuPalette.teal : MuMuPalette.surfaceMuted,
      borderRadius: BorderRadius.circular(99),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(99),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(99),
            border: Border.all(
              color: selected ? MuMuPalette.teal : MuMuPalette.border,
            ),
          ),
          child: Text(
            label,
            style: muMuText(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: selected ? Colors.white : MuMuPalette.inkMuted,
            ),
          ),
        ),
      ),
    );
  }
}

class _AboutTab extends StatefulWidget {
  const _AboutTab({Key? key}) : super(key: key);

  @override
  State<_AboutTab> createState() => _AboutTabState();
}

class _AboutTabState extends State<_AboutTab> {
  late final Future<Map<String, String>> _infoFuture;

  @override
  void initState() {
    super.initState();
    _infoFuture = _loadInfo();
  }

  Future<Map<String, String>> _loadInfo() async {
    String buildDate = '';
    String buildCommit = '';
    String fingerprint = '';
    String myId = '';
    try {
      buildDate = await bind.mainGetBuildDate();
      try {
        final metadata = jsonDecode(
            await bind.mainGetCommon(key: 'mumudesk-build-metadata'));
        if (metadata is Map) {
          buildDate = metadata['build_date']?.toString() ?? buildDate;
          buildCommit = metadata['commit']?.toString() ?? '';
        }
      } catch (_) {}
      fingerprint = await bind.mainGetFingerprint();
      myId = await bind.mainGetMyId();
    } catch (_) {
      // Display whatever fields could be read.
    }
    return {
      'version': kMuMuAppVersion,
      'buildDate': buildDate,
      'buildCommit': buildCommit,
      'fingerprint': fingerprint,
      'myId': myId,
    };
  }

  Future<void> _openUrl(String url) async {
    try {
      await launchUrlString(url, mode: LaunchMode.externalApplication);
    } catch (_) {
      showToast('无法打开浏览器，请手动访问 $url');
    }
  }

  Widget _aboutPill(String text, {bool mono = false}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: Colors.white.withOpacity(0.1),
        borderRadius: BorderRadius.circular(99),
        border: Border.all(color: Colors.white.withOpacity(0.1)),
      ),
      child: Text(
        text,
        style: muMuText(
          fontSize: 10.5,
          fontWeight: FontWeight.w700,
          color: MuMuPalette.mint,
          mono: mono,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Map<String, String>>(
      future: _infoFuture,
      builder: (context, snapshot) {
        final data = snapshot.data ?? const <String, String>{};
        final versionLabel = 'v$kMuMuAppVersion';
        final buildDate = (data['buildDate'] ?? '').trim();
        final buildCommit = (data['buildCommit'] ?? '').trim();
        final fingerprint = (data['fingerprint'] ?? '').trim();
        final myId = (data['myId'] ?? '').trim();
        return _tabBody(context, [
          Container(
            padding: const EdgeInsets.fromLTRB(18, 14, 18, 14),
            margin: const EdgeInsets.only(bottom: 14),
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  Color(0xFF8272DA),
                  MuMuPalette.forest,
                  MuMuPalette.forestDeep,
                ],
              ),
              borderRadius: BorderRadius.circular(24),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x2155468C),
                  blurRadius: 26,
                  offset: Offset(0, 12),
                ),
              ],
            ),
            child: Row(
              children: [
                const MuMuBrandMark(size: 50, padding: 5, radius: 15),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        kMuMuAppDisplayName,
                        style: muMuText(
                          fontSize: 22,
                          fontWeight: FontWeight.w800,
                          color: Colors.white,
                          letterSpacing: -0.4,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '简洁、安全、可靠的远程桌面客户端',
                        style: muMuText(
                          fontSize: 12,
                          color: MuMuPalette.mint.withOpacity(0.85),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          _aboutPill('版本 $versionLabel', mono: true),
                          _aboutPill('基于 RustDesk · AGPL-3.0'),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          MuMuSettingsCard(
            title: '开源与许可',
            icon: Icons.balance_rounded,
            children: [
              Container(
                padding: const EdgeInsets.fromLTRB(11, 10, 11, 10),
                decoration: BoxDecoration(
                  color: MuMuPalette.amberSoft.withOpacity(0.55),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: MuMuPalette.amber.withOpacity(0.25),
                  ),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(
                      Icons.verified_outlined,
                      size: 17,
                      color: MuMuPalette.amber,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '$kMuMuAppDisplayName基于 RustDesk 1.5.5 修改，遵循 GNU Affero General Public License v3.0（AGPL-3.0）开源许可。修改后的源码同样以 AGPL-3.0 发布。',
                        style: muMuText(
                          fontSize: 12,
                          color: MuMuPalette.ink,
                          height: 1.5,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              _AboutLink(
                icon: Icons.code_rounded,
                title: '$kMuMuAppDisplayName源码仓库',
                subtitle: 'github.com/mumu922/mumudesk-client',
                onTap: () => _openUrl(_kSourceUrl),
              ),
              _AboutLink(
                icon: Icons.source_outlined,
                title: 'RustDesk 上游项目',
                subtitle: 'github.com/rustdesk/rustdesk',
                onTap: () => _openUrl(_kUpstreamUrl),
              ),
              _AboutLink(
                icon: Icons.privacy_tip_outlined,
                title: '隐私说明',
                subtitle: '了解$kMuMuAppDisplayName如何处理账号与设备信息',
                onTap: () => _openUrl(_kPrivacyUrl),
              ),
            ],
          ),
          if (isWindows && appName == 'MuMuDesk') const MuMuUpdateCard(),
          if (isWindows && appName == 'MuMuDesk')
            MuMuSettingsCard(
              title: '问题反馈',
              subtitle: '预览并发送脱敏日志，帮助定位真机连接问题。',
              icon: Icons.feedback_outlined,
              trailing: OutlinedButton.icon(
                onPressed: () => showMuMuFeedbackDialog(context),
                icon: const Icon(Icons.bug_report_outlined, size: 16),
                label: const Text('一键反馈'),
              ),
              children: const [
                Text('收集最近 7 天日志和连接阶段数据，不会发送密码或访问令牌。'),
              ],
            ),
          MuMuSettingsCard(
            title: '版本信息',
            icon: Icons.fingerprint_rounded,
            children: [
              _AboutInfoRow(label: '版本', value: versionLabel, mono: true),
              if (buildDate.isNotEmpty)
                _AboutInfoRow(label: '构建日期', value: buildDate, mono: true),
              if (buildCommit.isNotEmpty)
                _AboutInfoRow(label: '构建提交', value: buildCommit, mono: true),
              if (myId.isNotEmpty)
                _AboutInfoRow(label: '本机 ID', value: myId, mono: true),
              if (fingerprint.isNotEmpty)
                _AboutInfoRow(
                  label: '设备指纹',
                  value: fingerprint,
                  mono: true,
                ),
              const _AboutInfoRow(label: '账号与服务中心', value: 'desk.521015.xyz'),
              if (snapshot.connectionState != ConnectionState.done)
                const Padding(
                  padding: EdgeInsets.only(top: 4),
                  child: LinearProgressIndicator(minHeight: 2),
                ),
            ],
          ),
          Center(
            child: Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                '$kMuMuAppDisplayName $versionLabel · 基于 RustDesk · AGPL-3.0',
                style: muMuText(
                  fontSize: 11,
                  color: MuMuPalette.inkFaint,
                ),
              ),
            ),
          ),
        ]);
      },
    );
  }
}

class _AboutInfoRow extends StatelessWidget {
  final String label;
  final String value;
  final bool mono;

  const _AboutInfoRow({
    Key? key,
    required this.label,
    required this.value,
    this.mono = false,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 112,
            child: Text(
              label,
              style: muMuText(
                fontSize: 12.5,
                color: MuMuPalette.inkMuted,
              ),
            ),
          ),
          Expanded(
            child: SelectableText(
              value,
              style: muMuText(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: MuMuPalette.ink,
                mono: mono,
              ).copyWith(
                fontFeatures:
                    mono ? const [FontFeature.tabularFigures()] : null,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _AboutLink extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  const _AboutLink({
    Key? key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Material(
        color: MuMuPalette.surfaceMuted,
        borderRadius: BorderRadius.circular(13),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(13),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(13),
              border: Border.all(color: MuMuPalette.border),
            ),
            child: Row(
              children: [
                Icon(icon, size: 18, color: MuMuPalette.teal),
                const SizedBox(width: 11),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: muMuText(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: MuMuPalette.ink,
                        ),
                      ),
                      const SizedBox(height: 1),
                      Text(
                        subtitle,
                        style: muMuText(
                          fontSize: 11.5,
                          color: MuMuPalette.inkMuted,
                        ),
                      ),
                    ],
                  ),
                ),
                const Icon(
                  Icons.open_in_new_rounded,
                  size: 16,
                  color: MuMuPalette.inkFaint,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
