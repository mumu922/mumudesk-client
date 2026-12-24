import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../common.dart' show formatDurationToTime;
import 'mumudesk_theme.dart';

const muMuSessionBarIdle = Duration(seconds: 6);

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
  bool _right = false;
  double? _dragX;
  double _top = 80;
  Timer? _idle;

  @override
  void dispose() {
    _idle?.cancel();
    super.dispose();
  }

  void _keepOpen() {
    _idle?.cancel();
    if (_expanded) {
      _idle =
          Timer(muMuSessionBarIdle, () => setState(() => _expanded = false));
    }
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
        final width = math.min(_expanded ? 294.0 : 208.0, limits.maxWidth);
        final height = math.min(_expanded ? 62.0 : 42.0, limits.maxHeight);
        final maxX = limits.maxWidth - width;
        final maxY = limits.maxHeight - height;
        final inset = math.min(10.0, maxX / 2);
        final x = (_dragX ?? (_right ? maxX - inset : inset)).clamp(0.0, maxX);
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
                child: Listener(
              onPointerHover: (_) => _keepOpen(),
              child: MuMuSessionBadge(
                controlled: false,
                details: _expanded ? '${widget.peerId} · $_access' : null,
                onToggle: () {
                  setState(() => _expanded = !_expanded);
                  _keepOpen();
                },
                onDisconnect: widget.onDisconnect,
                onPanStart: (_) => _idle?.cancel(),
                onPanUpdate: (event) => setState(() {
                  _dragX = ((_dragX ?? x) + event.delta.dx).clamp(0.0, maxX);
                  _top =
                      (_top.clamp(0.0, maxY) + event.delta.dy).clamp(0.0, maxY);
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
    this.details,
    this.clock,
    this.onPanUpdate,
    this.onPanEnd,
    this.onPanCancel,
  });

  final bool controlled;
  final String? details;
  final Stopwatch? clock;
  final VoidCallback onToggle;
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
  Widget build(BuildContext context) {
    final expanded = widget.details != null;
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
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
