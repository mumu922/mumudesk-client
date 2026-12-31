import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../../common.dart' show formatDurationToTime;
import 'mumudesk_theme.dart';

const muMuSessionBarIdle = Duration(seconds: 6);
const muMuSessionBarHideDelay = Duration(seconds: 2);
const _muMuHiddenBarWidth = 4.0;

class MuMuRemoteSessionBar extends StatefulWidget {
  const MuMuRemoteSessionBar({
    super.key,
    required this.peerId,
    required this.viewOnly,
    required this.keyboard,
    required this.onDisconnect,
  });

  final String peerId;
  final bool viewOnly;
  final bool? keyboard;
  final VoidCallback onDisconnect;

  @override
  State<MuMuRemoteSessionBar> createState() => _MuMuRemoteSessionBarState();
}

class _MuMuRemoteSessionBarState extends State<MuMuRemoteSessionBar> {
  bool _expanded = false;
  bool _compact = false;
  bool _right = false;
  double? _dragX;
  double _top = 80;
  Timer? _idle;
  Timer? _hide;
  bool _hidden = false;
  bool _pointerInside = false;
  bool _ignoreCompactEnter = false;

  @override
  void initState() {
    super.initState();
    _keepOpen();
  }

  @override
  void dispose() {
    _idle?.cancel();
    _hide?.cancel();
    super.dispose();
  }

  void _scheduleHide() {
    _hide?.cancel();
    if (!_compact) return;
    _hide = Timer(muMuSessionBarHideDelay, () {
      if (!mounted || !_compact) return;
      _ignoreCompactEnter = _pointerInside;
      setState(() => _hidden = true);
    });
  }

  void _keepOpen() {
    _idle?.cancel();
    _idle = Timer(muMuSessionBarIdle, () {
      if (!mounted) return;
      _ignoreCompactEnter = _pointerInside;
      setState(() {
        _expanded = false;
        _compact = true;
      });
      _scheduleHide();
    });
  }

  void _compactNow() {
    _idle?.cancel();
    if (!mounted) return;
    _ignoreCompactEnter = _pointerInside;
    setState(() {
      _expanded = false;
      _compact = true;
      _hidden = false;
    });
    _scheduleHide();
  }

  void _restore() {
    _idle?.cancel();
    _hide?.cancel();
    _ignoreCompactEnter = false;
    if (_compact || _hidden) {
      setState(() {
        _compact = false;
        _hidden = false;
      });
    }
    _keepOpen();
  }

  void _onBarEnter(PointerEnterEvent event) {
    _pointerInside = true;
    if (_ignoreCompactEnter) {
      _ignoreCompactEnter = false;
      return;
    }
    if (_compact) {
      _restore();
    } else {
      _keepOpen();
    }
  }

  void _onBarExit(PointerExitEvent event) {
    _pointerInside = false;
    _ignoreCompactEnter = false;
  }

  String get _access => widget.viewOnly
      ? '仅查看'
      : switch (widget.keyboard) {
          true => '已允许键鼠',
          false => '已禁用键鼠',
          null => '键鼠权限未回报',
        };

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (_, limits) {
        final compactSize =
            math.min(44.0, math.min(limits.maxWidth, limits.maxHeight));
        final width = _hidden
            ? _muMuHiddenBarWidth
            : _compact
                ? compactSize
                : math.min(_expanded ? 294.0 : 208.0, limits.maxWidth);
        final height = _compact
            ? compactSize
            : math.min(_expanded ? 62.0 : 42.0, limits.maxHeight);
        final maxX = limits.maxWidth - width;
        final maxY = limits.maxHeight - height;
        final inset = math.min(10.0, maxX / 2);
        final x = _hidden
            ? (_right ? maxX : 0.0).clamp(0.0, maxX)
            : _compact
                ? (_dragX ?? (_right ? maxX : 0.0)).clamp(0.0, maxX)
                : (_dragX ?? (_right ? maxX - inset : inset)).clamp(0.0, maxX);
        final y = _top.clamp(0.0, maxY);
        void snap() {
          setState(() {
            _right = (_dragX ?? x) > maxX / 2;
            _dragX = null;
          });
          _keepOpen();
        }

        return Stack(children: [
          Positioned(
            left: x,
            top: y,
            width: width,
            height: height,
            child: ExcludeFocus(
                child: MouseRegion(
              onEnter: _onBarEnter,
              onExit: _onBarExit,
              // Keep the expanded bar alive while the pointer is over it.
              // Do not restore on hover while compact. The pointer can still
              // be over the old full-size bar immediately after the user
              // clicks the compact action, which would otherwise undo it.
              onHover: (_) {
                if (!_compact) _keepOpen();
              },
              child: _hidden
                  ? GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: _restore,
                      child: const DecoratedBox(
                        key: ValueKey('mumu-session-bar-hidden-handle'),
                        decoration: BoxDecoration(
                          color: Colors.transparent,
                          borderRadius: BorderRadius.horizontal(
                            left: Radius.circular(6),
                            right: Radius.circular(6),
                          ),
                        ),
                      ),
                    )
                  : MuMuSessionBadge(
                      compact: _compact,
                      controlled: false,
                      details: _expanded ? '${widget.peerId} · $_access' : null,
                      onHover: _compact ? _restore : null,
                      onToggle: () {
                        if (_compact) {
                          _restore();
                        } else {
                          setState(() => _expanded = !_expanded);
                          _keepOpen();
                        }
                      },
                      onCompact: _compactNow,
                      onDisconnect: widget.onDisconnect,
                      onPanStart: (_) => _idle?.cancel(),
                      onPanUpdate: (event) => setState(() {
                        _dragX =
                            ((_dragX ?? x) + event.delta.dx).clamp(0.0, maxX);
                        _top = (_top.clamp(0.0, maxY) + event.delta.dy)
                            .clamp(0.0, maxY);
                      }),
                      onPanEnd: (_) => snap(),
                      onPanCancel: snap,
                    ),
            )),
          )
        ]);
      });
}

class MuMuSessionBadge extends StatefulWidget {
  const MuMuSessionBadge({
    super.key,
    required this.controlled,
    required this.onToggle,
    required this.onDisconnect,
    required this.onPanStart,
    this.compact = false,
    this.hidden = false,
    this.onHover,
    this.onCompact,
    this.onOpenPanel,
    this.details,
    this.clock,
    this.onPanUpdate,
    this.onPanEnd,
    this.onPanCancel,
  });

  final bool controlled;
  final bool compact;
  final bool hidden;
  final String? details;
  final Stopwatch? clock;
  final VoidCallback onToggle;
  final VoidCallback? onHover;
  final VoidCallback? onCompact;
  // Opens the full connection-manager panel from the expanded floating bar.
  final VoidCallback? onOpenPanel;
  final VoidCallback onDisconnect;
  final GestureDragStartCallback onPanStart;
  final GestureDragUpdateCallback? onPanUpdate;
  final GestureDragEndCallback? onPanEnd;
  final GestureDragCancelCallback? onPanCancel;

  @override
  State<MuMuSessionBadge> createState() => _MuMuSessionBadgeState();
}

class _MuMuSessionBadgeState extends State<MuMuSessionBadge> {
  bool _hovered = false;
  bool _ignoreCompactEnter = false;
  bool _pointerInsideCompact = false;
  late final Stopwatch _clock = widget.clock ?? (Stopwatch()..start());
  late final Timer _tick;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _tick.cancel();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant MuMuSessionBadge oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Resizing the connection-manager window replaces the expanded region
    // while the pointer can still be at the old bar position. Flutter reports
    // that replacement as an enter event for the new compact region. Ignore
    // that one synthetic enter so compact mode stays compact until the user
    // actually leaves and re-enters the icon or clicks it.
    if ((!oldWidget.compact && widget.compact) ||
        (!oldWidget.hidden && widget.hidden)) {
      _ignoreCompactEnter = _pointerInsideCompact;
    } else if (!widget.compact) {
      _ignoreCompactEnter = false;
    }
  }

  void _onCompactEnter(PointerEnterEvent event) {
    _pointerInsideCompact = true;
    if (_ignoreCompactEnter) {
      _ignoreCompactEnter = false;
      return;
    }
    widget.onHover?.call();
  }

  void _onCompactExit(PointerExitEvent event) {
    _pointerInsideCompact = false;
    _ignoreCompactEnter = false;
  }

  @override
  Widget build(BuildContext context) {
    if (widget.compact) {
      return Tooltip(
        triggerMode: TooltipTriggerMode.manual,
        message: '恢复连接状态条',
        child: Align(
          alignment: Alignment.centerRight,
          child: SizedBox(
            width: widget.hidden ? _muMuHiddenBarWidth : 44,
            height: 44,
            child: widget.hidden
                ? Align(
                    alignment: Alignment.centerRight,
                    child: SizedBox(
                      width: _muMuHiddenBarWidth,
                      height: 44,
                      child: MouseRegion(
                        onEnter: _onCompactEnter,
                        onExit: _onCompactExit,
                        cursor: SystemMouseCursors.click,
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: widget.onToggle,
                          child: const DecoratedBox(
                            key: ValueKey('mumu-session-bar-hidden-handle'),
                            decoration: BoxDecoration(
                              color: Colors.transparent,
                              borderRadius: BorderRadius.horizontal(
                                left: Radius.circular(6),
                                right: Radius.circular(6),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  )
                : MouseRegion(
                    onEnter: _onCompactEnter,
                    onExit: _onCompactExit,
                    cursor: SystemMouseCursors.click,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: widget.onToggle,
                      onPanStart: widget.onPanStart,
                      onPanUpdate: widget.onPanUpdate,
                      onPanEnd: widget.onPanEnd,
                      onPanCancel: widget.onPanCancel,
                      child: Material(
                        color: MuMuPalette.forest,
                        borderRadius: BorderRadius.circular(22),
                        elevation: 3,
                        child: Stack(
                          children: [
                            const Center(child: MuMuCat(size: 28, paws: true)),
                            Positioned(
                              right: 0,
                              top: 0,
                              child: IconButton(
                                tooltip: '断开连接',
                                constraints: const BoxConstraints.tightFor(
                                    width: 17, height: 17),
                                padding: EdgeInsets.zero,
                                style: IconButton.styleFrom(
                                  tapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                ),
                                onPressed: widget.onDisconnect,
                                icon: const Icon(Icons.link_off_rounded,
                                    color: MuMuPalette.coralSoft, size: 12),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
          ),
        ),
      );
    }
    final expanded = widget.details != null;
    return MouseRegion(
      onEnter: (_) {
        setState(() => _hovered = true);
      },
      onExit: (_) => setState(() => _hovered = false),
      child: AnimatedOpacity(
        duration: const Duration(milliseconds: 180),
        opacity: _hovered || expanded ? 1 : .78,
        child: Material(
          color: MuMuPalette.forest,
          borderRadius: BorderRadius.circular(20),
          elevation: 3,
          child: FittedBox(
              fit: BoxFit.scaleDown,
              child: SizedBox(
                width: expanded ? 286 : 200,
                height: expanded ? 58 : 38,
                child: Row(children: [
                  Expanded(
                      child: MouseRegion(
                          cursor: SystemMouseCursors.move,
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: widget.onToggle,
                            onPanStart: widget.onPanStart,
                            onPanUpdate: widget.onPanUpdate,
                            onPanEnd: widget.onPanEnd,
                            onPanCancel: widget.onPanCancel,
                            child: Row(children: [
                              const SizedBox(width: 7),
                              const MuMuCat(size: 26, paws: true),
                              const SizedBox(width: 6),
                              Expanded(
                                  child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  FittedBox(
                                      fit: BoxFit.scaleDown,
                                      child: Text(
                                          widget.controlled
                                              ? '被控端 · 已连接'
                                              : '控制端 · 已连接',
                                          style: muMuText(
                                              fontSize: 11,
                                              color: Colors.white,
                                              fontWeight: FontWeight.w700,
                                              height: 1.1))),
                                  Text(formatDurationToTime(_clock.elapsed),
                                      maxLines: 1,
                                      style: muMuText(
                                          fontSize: 11,
                                          mono: true,
                                          color: MuMuPalette.mint,
                                          height: 1.1)),
                                  if (expanded)
                                    FittedBox(
                                        fit: BoxFit.scaleDown,
                                        child: Text(widget.details!,
                                            style: muMuText(
                                                fontSize: 11,
                                                color: Colors.white,
                                                height: 1.1))),
                                ],
                              )),
                            ]),
                          ))),
                  IconButton(
                    tooltip: expanded ? '收起连接详情' : '展开连接详情和权限',
                    constraints:
                        const BoxConstraints.tightFor(width: 32, height: 32),
                    padding: EdgeInsets.zero,
                    onPressed: widget.onToggle,
                    icon: Icon(
                        expanded
                            ? Icons.expand_less_rounded
                            : Icons.shield_outlined,
                        color: Colors.white,
                        size: 18),
                  ),
                  if (expanded && widget.onOpenPanel != null)
                    IconButton(
                      tooltip: '打开连接管理面板',
                      constraints:
                          const BoxConstraints.tightFor(width: 32, height: 32),
                      padding: EdgeInsets.zero,
                      onPressed: widget.onOpenPanel,
                      icon: const Icon(Icons.dashboard_customize_outlined,
                          color: Colors.white, size: 18),
                    ),
                  if (widget.onCompact != null)
                    IconButton(
                      tooltip: '缩成小图标',
                      constraints:
                          const BoxConstraints.tightFor(width: 32, height: 32),
                      padding: EdgeInsets.zero,
                      onPressed: widget.onCompact,
                      icon: const Icon(Icons.remove_circle_outline,
                          color: Colors.white, size: 18),
                    ),
                  IconButton(
                    tooltip: '断开连接',
                    constraints:
                        const BoxConstraints.tightFor(width: 32, height: 32),
                    padding: EdgeInsets.zero,
                    onPressed: widget.onDisconnect,
                    icon: const Icon(Icons.link_off_rounded,
                        color: MuMuPalette.coralSoft, size: 19),
                  ),
                  const SizedBox(width: 3),
                ]),
              )),
        ),
      ),
    );
  }
}
