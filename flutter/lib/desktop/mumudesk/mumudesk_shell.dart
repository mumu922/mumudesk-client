import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart' hide Dialog;
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/desktop/pages/desktop_tab_page.dart';
import 'package:flutter_hbb/desktop/widgets/tabbar_widget.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/models/state_model.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:get/get.dart';
import 'package:window_manager/window_manager.dart';

import 'mumudesk_account.dart';
import 'mumudesk_history.dart';
import 'mumudesk_nav.dart';
import 'mumudesk_theme.dart';

class MuMuDeskShell extends StatelessWidget {
  final DesktopTabController controller;
  final Widget pageView;
  final bool showMinimize;
  final bool showMaximize;
  final bool showClose;
  final Future<bool> Function()? onCloseButton;

  const MuMuDeskShell({
    Key? key,
    required this.controller,
    required this.pageView,
    this.showMinimize = true,
    this.showMaximize = true,
    this.showClose = true,
    this.onCloseButton,
  }) : super(key: key);

  Future<void> _closeWindow() async {
    final canClose = await onCloseButton?.call() ?? true;
    if (canClose) {
      await windowManager.close();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      color: MuMuPalette.cream,
      child: Row(
        children: [
          if (!isMuMuDeskWindows) SizedBox(
            width: 200,
            child: _MuMuSidebar(controller: controller),
          ),
          Expanded(
            child: Column(
              children: [
                _MuMuWindowBar(
                  controller: controller,
                  showMinimize: showMinimize,
                  showMaximize: showMaximize,
                  showClose: showClose,
                  onClose: _closeWindow,
                ),
                Expanded(
                  child: Obx(
                    () => IndexedStack(
                      index: mumuSection.value == MuMuSection.account ? 1 : 0,
                      sizing: StackFit.expand,
                      children: [
                        pageView,
                        const MuMuDeskAccountPage(),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _MuMuSidebar extends StatelessWidget {
  final DesktopTabController controller;

  const _MuMuSidebar({Key? key, required this.controller}) : super(key: key);

  void _showHome() {
    mumuSection.value = MuMuSection.tabs;
    final index = controller.state.value.tabs
        .indexWhere((tab) => tab.key == kTabLabelHomePage);
    if (index >= 0) {
      controller.jumpTo(index);
    }
  }

  void _showSettings() {
    mumuSection.value = MuMuSection.tabs;
    final index = controller.state.value.tabs
        .indexWhere((tab) => tab.key == kTabLabelSettingPage);
    if (index >= 0) {
      controller.jumpTo(index);
    } else {
      DesktopTabPage.onAddSetting();
    }
  }

  void _showAccount() {
    mumuSection.value = MuMuSection.account;
  }

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [MuMuPalette.forest, MuMuPalette.forestDeep],
        ),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          const IgnorePointer(
            child: CustomPaint(painter: _SidebarWoodPainter()),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _BrandHeader(onToggleMaximize: _toggleMaximize),
                const SizedBox(height: 24),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Text(
                    '工作区',
                    style: muMuText(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: MuMuPalette.mint.withOpacity(0.58),
                      letterSpacing: 1.6,
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Obx(() {
                  final state = controller.state.value;
                  final onAccount = mumuSection.value == MuMuSection.account;
                  final selectedKey =
                      state.selected >= 0 && state.selected < state.tabs.length
                          ? state.tabs[state.selected].key
                          : '';
                  return Column(
                    children: [
                      _SidebarNavButton(
                        icon: Icons.home_rounded,
                        label: '首页',
                        selected:
                            !onAccount && selectedKey == kTabLabelHomePage,
                        onTap: _showHome,
                      ),
                      const SizedBox(height: 6),
                      _SidebarNavButton(
                        icon: Icons.person_rounded,
                        label: '账号',
                        selected: onAccount,
                        onTap: _showAccount,
                      ),
                      if (isWindows && appName == 'MuMuDesk') ...[
                        const SizedBox(height: 6),
                        _SidebarNavButton(
                          icon: Icons.history_rounded,
                          label: '连接记录',
                          selected: false,
                          onTap: () => showMuMuHistory(context),
                        ),
                      ],
                      const SizedBox(height: 6),
                      _SidebarNavButton(
                        icon: Icons.tune_rounded,
                        label: '设置',
                        selected:
                            !onAccount && selectedKey == kTabLabelSettingPage,
                        onTap: _showSettings,
                      ),
                    ],
                  );
                }),
                const Spacer(),
                const _SidebarAccountCard(),
                const SizedBox(height: 12),
                Center(
                  child: Text(
                    'v$kMuMuAppVersion · 基于 RustDesk',
                    style: muMuText(
                      fontSize: 10.5,
                      color: MuMuPalette.mint.withOpacity(0.62),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  void _toggleMaximize() {
    toggleMaximize(true)
        .then((maximized) => stateGlobal.setMaximized(maximized));
  }
}

class _BrandHeader extends StatelessWidget {
  final VoidCallback onToggleMaximize;

  const _BrandHeader({Key? key, required this.onToggleMaximize})
      : super(key: key);

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onPanStart: (_) => startDragging(true),
      onDoubleTap: onToggleMaximize,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
        child: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(
                color: MuMuPalette.surface,
                borderRadius: BorderRadius.circular(12),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x33000000),
                    blurRadius: 16,
                    offset: Offset(0, 6),
                  ),
                ],
              ),
              child: SvgPicture.asset('assets/icon.svg'),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    kMuMuAppDisplayName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: muMuText(
                      fontSize: 17,
                      fontWeight: FontWeight.w800,
                      color: Colors.white,
                      letterSpacing: -0.3,
                    ),
                  ),
                  const SizedBox(height: 1),
                  Text(
                    '安全远程桌面',
                    style: muMuText(
                      fontSize: 10.5,
                      color: MuMuPalette.mint.withOpacity(0.72),
                      letterSpacing: 0.5,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SidebarNavButton extends StatefulWidget {
  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _SidebarNavButton({
    Key? key,
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  }) : super(key: key);

  @override
  State<_SidebarNavButton> createState() => _SidebarNavButtonState();
}

class _SidebarNavButtonState extends State<_SidebarNavButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final foreground = widget.selected
        ? Colors.white
        : (_hovered
            ? Colors.white.withOpacity(0.92)
            : MuMuPalette.mint.withOpacity(0.7));
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          height: 40,
          padding: const EdgeInsets.symmetric(horizontal: 11),
          decoration: BoxDecoration(
            color: widget.selected
                ? Colors.white.withOpacity(0.13)
                : (_hovered
                    ? Colors.white.withOpacity(0.07)
                    : Colors.transparent),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: widget.selected
                  ? Colors.white.withOpacity(0.08)
                  : Colors.transparent,
            ),
          ),
          child: Row(
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 150),
                width: 3,
                height: widget.selected ? 16 : 0,
                decoration: BoxDecoration(
                  color: MuMuPalette.amber,
                  borderRadius: BorderRadius.circular(99),
                ),
              ),
              SizedBox(width: widget.selected ? 8 : 11),
              Icon(
                widget.icon,
                size: 18,
                color: widget.selected
                    ? MuMuPalette.mint
                    : foreground.withOpacity(0.82),
              ),
              const SizedBox(width: 9),
              Text(
                widget.label,
                style: muMuText(
                  fontSize: 13.5,
                  fontWeight:
                      widget.selected ? FontWeight.w700 : FontWeight.w500,
                  color: foreground,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SidebarAccountCard extends StatelessWidget {
  const _SidebarAccountCard({Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final isLogin = gFFI.userModel.isLogin;
      return MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => mumuSection.value = MuMuSection.account,
          child: Container(
            padding: const EdgeInsets.all(9),
            decoration: BoxDecoration(
              color: Colors.white.withOpacity(0.075),
              borderRadius: BorderRadius.circular(15),
              border: Border.all(color: Colors.white.withOpacity(0.08)),
            ),
            child: Row(
              children: [
                if (isLogin)
                  const _UserAvatar(size: 34)
                else
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: MuMuPalette.mint.withOpacity(0.14),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      Icons.person_outline_rounded,
                      color: MuMuPalette.mint,
                      size: 21,
                    ),
                  ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        isLogin ? gFFI.userModel.displayNameOrUserName : '登录账号',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: muMuText(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        isLogin ? '账号与设备' : '同步地址簿',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: muMuText(
                          fontSize: 10.5,
                          color: MuMuPalette.mint.withOpacity(0.6),
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(
                  isLogin
                      ? Icons.more_horiz_rounded
                      : Icons.arrow_forward_rounded,
                  color: MuMuPalette.mint.withOpacity(0.55),
                  size: 17,
                ),
              ],
            ),
          ),
        ),
      );
    });
  }
}

class _UserAvatar extends StatelessWidget {
  final double size;

  const _UserAvatar({Key? key, required this.size}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final avatar = bind.mainResolveAvatarUrl(
      avatar: gFFI.userModel.avatar.value,
    );
    final fallback = Container(
      width: size,
      height: size,
      decoration: const BoxDecoration(
        color: MuMuPalette.mint,
        shape: BoxShape.circle,
      ),
      alignment: Alignment.center,
      child: Text(
        gFFI.userModel.displayNameOrUserName.isEmpty
            ? 'M'
            : gFFI.userModel.displayNameOrUserName.characters.first
                .toUpperCase(),
        style: muMuText(
          fontSize: size * 0.38,
          fontWeight: FontWeight.w800,
          color: MuMuPalette.forest,
        ),
      ),
    );
    final widget = avatar.isEmpty
        ? fallback
        : ClipOval(
            child: Image.network(
              avatar,
              width: size,
              height: size,
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => fallback,
            ),
          );
    return widget;
  }
}

class _MuMuWindowBar extends StatelessWidget {
  final DesktopTabController controller;
  final bool showMinimize;
  final bool showMaximize;
  final bool showClose;
  final Future<void> Function() onClose;

  const _MuMuWindowBar({
    Key? key,
    required this.controller,
    required this.showMinimize,
    required this.showMaximize,
    required this.showClose,
    required this.onClose,
  }) : super(key: key);

  Widget _brandNavigation(BuildContext context) {
    final nav = _MuMuSidebar(controller: controller);
    return Material(color: MuMuPalette.surface, child: Container(
      height: 66,
      padding: const EdgeInsets.only(left: 22, right: 8),
      decoration: const BoxDecoration(
          border: Border(bottom: BorderSide(color: MuMuPalette.border))),
      child: Row(children: [
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onPanStart: (_) => startDragging(true),
          onDoubleTap: nav._toggleMaximize,
          child: Row(children: [
            const MuMuCat(size: 46, paws: true),
            const SizedBox(width: 8),
            Text(kMuMuAppDisplayName, style: muMuText(fontWeight: FontWeight.w800,fontSize: 18)),
          ]),
        ),
        const SizedBox(width: 22),
        Obx(() {
          final value = controller.state.value;
          final key = value.selected >= 0 && value.selected < value.tabs.length
              ? value.tabs[value.selected].key : '';
          final account = mumuSection.value == MuMuSection.account;
          final compact = MediaQuery.sizeOf(context).width < 815 ||
              MediaQuery.textScalerOf(context).scale(1) > 1.15;
          Widget item(String title, IconData icon, bool active, VoidCallback go) {
            final ink = active ? MuMuPalette.tealDark : MuMuPalette.inkMuted;
            return Padding(padding: const EdgeInsets.symmetric(horizontal: 2),
              child: Tooltip(message: title, child: Material(
                borderRadius: BorderRadius.circular(14),
                color: active ? MuMuPalette.creamDeep : Colors.transparent,
                child: InkWell(borderRadius: BorderRadius.circular(14), onTap: go,
                  child: Padding(padding: const EdgeInsets.symmetric(horizontal: 13,vertical: 10),
                    child: Row(children: [
                      Icon(icon, size: 19, color: ink),
                      if (!compact || active) ...[
                        const SizedBox(width: 7),
                        Text(title,style: muMuText(color: ink, fontSize: 13,
                          fontWeight: active ? FontWeight.w700 : FontWeight.w500)),
                      ],
                    ])),
                ))));
          }
          return Row(mainAxisSize: MainAxisSize.min, children: [
            item('首页', Icons.cottage_rounded, !account && key == kTabLabelHomePage, nav._showHome),
            item('连接记录', Icons.history_rounded, false, () => showMuMuHistory(context)),
            item('账号', Icons.face_rounded, account, nav._showAccount),
            item('设置', Icons.tune_rounded, !account && key == kTabLabelSettingPage, nav._showSettings),
          ]);
        }),
        Expanded(child: GestureDetector(behavior: HitTestBehavior.opaque,
          onPanStart: (_) => startDragging(true), onDoubleTap: nav._toggleMaximize,
          child: const SizedBox.expand())),
        if (showMinimize) _WindowActionButton(icon: Icons.remove_rounded,
            tooltip: '最小化', onTap: windowManager.minimize),
        if (showMaximize) Obx(() => _WindowActionButton(
            icon: stateGlobal.isMaximized.isTrue ? Icons.filter_none_rounded : Icons.crop_square_rounded,
            tooltip: stateGlobal.isMaximized.isTrue ? '还原' : '最大化',
            onTap: nav._toggleMaximize)),
        if (showClose) _WindowActionButton(icon: Icons.close_rounded,
            tooltip: '关闭', isClose: true, onTap: onClose),
      ]),
    ));
  }

  @override
  Widget build(BuildContext context) {
    if (isMuMuDeskWindows) return _brandNavigation(context);
    return Container(
      height: 42,
      decoration: const BoxDecoration(
        color: Color(0xFFF8F3EA),
        border: Border(
          bottom: BorderSide(color: Color(0xFFE8DECE)),
        ),
      ),
      child: Row(
        children: [
          const SizedBox(width: 20),
          Icon(
            Icons.shield_outlined,
            size: 14,
            color: MuMuPalette.inkMuted.withOpacity(0.72),
          ),
          const SizedBox(width: 7),
          Obx(() {
            final state = controller.state.value;
            String title = '首页';
            if (mumuSection.value == MuMuSection.account) {
              title = '账号';
            } else if (state.selected >= 0 &&
                state.selected < state.tabs.length) {
              final tab = state.tabs[state.selected];
              if (tab.key == kTabLabelSettingPage) {
                title = '设置';
              } else if (tab.key != kTabLabelHomePage) {
                title = tab.label;
              }
            }
            return Text(
              '$kMuMuAppDisplayName  /  $title',
              style: muMuText(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: MuMuPalette.inkMuted,
              ),
            );
          }),
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onPanStart: (_) => startDragging(true),
              onDoubleTap: () {
                toggleMaximize(true).then(
                  (maximized) => stateGlobal.setMaximized(maximized),
                );
              },
              child: const SizedBox.expand(),
            ),
          ),
          if (!kUseCompatibleUiMode) ...[
            if (isWindows && appName == 'MuMuDesk')
              _WindowActionButton(
                icon: Icons.dashboard_customize_outlined,
                tooltip: '切换到原生界面，查看完整功能和设置',
                onTap: () {
                  mumuSection.value = MuMuSection.tabs;
                  mumuNativeLayout.value = true;
                },
              ),
            if (showMinimize)
              _WindowActionButton(
                icon: Icons.remove_rounded,
                tooltip: '最小化',
                onTap: windowManager.minimize,
              ),
            if (showMaximize)
              Obx(
                () => _WindowActionButton(
                  icon: stateGlobal.isMaximized.isTrue
                      ? Icons.filter_none_rounded
                      : Icons.crop_square_rounded,
                  tooltip: stateGlobal.isMaximized.isTrue ? '还原' : '最大化',
                  iconSize: stateGlobal.isMaximized.isTrue ? 13 : 14,
                  onTap: () {
                    toggleMaximize(true).then(
                      (maximized) => stateGlobal.setMaximized(maximized),
                    );
                  },
                ),
              ),
            if (showClose)
              _WindowActionButton(
                icon: Icons.close_rounded,
                tooltip: '关闭',
                isClose: true,
                onTap: onClose,
              ),
          ],
        ],
      ),
    );
  }
}

class _WindowActionButton extends StatefulWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final bool isClose;
  final double iconSize;

  const _WindowActionButton({
    Key? key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.isClose = false,
    this.iconSize = 16,
  }) : super(key: key);

  @override
  State<_WindowActionButton> createState() => _WindowActionButtonState();
}

class _WindowActionButtonState extends State<_WindowActionButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: widget.tooltip,
      waitDuration: const Duration(milliseconds: 500),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: Container(
            width: 46,
            height: 42,
            color: _hovered
                ? (widget.isClose
                    ? const Color(0xFFD95A50)
                    : const Color(0xFFEAE2D5))
                : Colors.transparent,
            alignment: Alignment.center,
            child: Icon(
              widget.icon,
              size: widget.iconSize,
              color: _hovered && widget.isClose
                  ? Colors.white
                  : MuMuPalette.inkMuted,
            ),
          ),
        ),
      ),
    );
  }
}

class _SidebarWoodPainter extends CustomPainter {
  const _SidebarWoodPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2
      ..color = MuMuPalette.mint.withOpacity(0.055);
    final center = Offset(-18, size.height * 0.72);
    for (var i = 0; i < 7; i++) {
      canvas.drawCircle(center, 58.0 + i * 34.0, paint);
    }
    final glow = Paint()
      ..shader = const RadialGradient(
        colors: [Color(0x352D8A78), Color(0x002D8A78)],
      ).createShader(
        Rect.fromCircle(
          center: Offset(size.width * 0.72, 126),
          radius: 150,
        ),
      );
    canvas.drawCircle(
      Offset(size.width * 0.72, 126),
      150,
      glow,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
