import 'dart:async';
import 'dart:convert';

import 'package:flutter/gestures.dart' show kPrimaryButton;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart' show showToast;
import 'package:flutter_hbb/desktop/pages/remote_page.dart';
import 'package:flutter_hbb/desktop/widgets/tabbar_widget.dart';
import 'package:flutter_hbb/models/model.dart';
import 'package:flutter_hbb/models/mumudesk_drawing.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:get/get.dart';

import 'mumudesk_screen_wall.dart';
import 'mumudesk_theme.dart';

Future<void> showMuMuWhiteboard(
    BuildContext context, DesktopTabController tabs, FFI ffi) async {
  if (tabs.showingScreenWall || tabs.length == 0) return;
  final page = tabs.state.value.selectedTabInfo.page;
  final frame = ffi.ffiModel.rect;
  if (page is! RemotePage ||
      page.attachedSession != ffi ||
      page.previewBlocked ||
      frame == null ||
      frame.isEmpty ||
      !muMuPreviewComplete(ffi)) {
    showToast('请等待远程桌面画面就绪');
    return;
  }

  // Use the same focus interlock as the wall, including native keyboard,
  // relative mouse, tablet and gamepad input.
  tabs.showingScreenWall = true;
  try {
    page.releaseInputForScreenWall();
    await Navigator.of(context).push<void>(PageRouteBuilder<void>(
      transitionDuration: Duration.zero,
      reverseTransitionDuration: Duration.zero,
      pageBuilder: (_, __, ___) =>
          _Whiteboard(ffi: ffi, page: page, frame: frame),
    ));
  } finally {
    tabs.showingScreenWall = false;
  }
}

class _Whiteboard extends StatefulWidget {
  final FFI ffi;
  final RemotePage page;
  final Rect frame;

  const _Whiteboard(
      {required this.ffi, required this.page, required this.frame});

  @override
  State<_Whiteboard> createState() => _WhiteboardState();
}

class _WhiteboardState extends State<_Whiteboard> {
  late final FFI ffi = widget.ffi;
  FfiModel get peer => ffi.ffiModel;
  late final _drawing = MuMuDrawing(widget.frame);
  int _color = 0;
  int _width = 6;
  bool _sharing = false;
  bool _sending = false;
  String? _pending;
  Timer? _timer;
  Timer? _ackTimer;
  int _revision = 0;
  bool _timedOut = false;

  bool get _receipts =>
      peer.pi.platformAdditions['mumudesk_ink_receipt'] == true;

  String get _shareStatus {
    if (!_receipts) return '正在发送标注 · 当前被控端无法确认绘制';
    if (_revision == 0) return '共享已打开，请在画面上标注';
    if (peer.inkPresented.value == _revision) {
      return _drawing.isEmpty ? '被控端已清除笔迹' : '被控端已绘制当前标注 · 退出白板将清除笔迹';
    }
    return _timedOut ? '未收到绘制回执，请检查被控端桌面或重新共享' : '正在等待被控端绘制标注';
  }

  bool get _ready =>
      peer.pi.isSet.value &&
      muMuPreviewComplete(ffi) &&
      !ffi.closed &&
      widget.page.attachedSession == ffi &&
      !widget.page.previewBlocked &&
      peer.rect == widget.frame;

  bool get _canShare =>
      _ready &&
      peer.keyboard &&
      !peer.viewOnly &&
      peer.pi.platformAdditions['mumudesk_ink'] == true;

  // Bridge calls are asynchronous. Preserve the order of edits, undo and
  // close while retaining only the latest snapshot during a long drag.
  Future<void> _send(String content) async {
    _pending = content;
    if (_sending) return;
    _sending = true;
    try {
      while (_pending != null && !ffi.closed) {
        final value = _pending!;
        _pending = null;
        if (value.isNotEmpty && (!mounted || !_sharing || !_canShare)) continue;
        _ackTimer?.cancel();
        final revision =
            value.isEmpty || !_receipts || (value == '[]' && _revision == 0)
                ? 0
                : DateTime.now().microsecondsSinceEpoch;
        if (revision != 0) {
          setState(() {
            _revision = revision;
            _timedOut = false;
          });
          _ackTimer = Timer(const Duration(seconds: 6), () {
            if (mounted &&
                _sharing &&
                _revision == revision &&
                peer.inkPresented.value != revision) {
              setState(() => _timedOut = true);
            }
          });
        }
        await bind.sessionSendPointer(
          sessionId: ffi.sessionId,
          msg:
              jsonEncode({'k': 'whiteboard', 'v': value, 'revision': revision}),
        );
      }
    } catch (_) {
      _ackTimer?.cancel();
      _pending = null;
      _revision = 0;
      if (mounted) {
        setState(() => _sharing = false);
        showToast('标注发送失败，已停止共享。请确认对端笔迹已清除');
      }
      if (!ffi.closed) {
        try {
          await bind.sessionSendPointer(
            sessionId: ffi.sessionId,
            msg: jsonEncode({'k': 'whiteboard', 'v': '', 'revision': 0}),
          );
        } catch (_) {
          // The peer also releases the layer on session close.
        }
      }
    } finally {
      _sending = false;
    }
  }

  void _flush() {
    _timer?.cancel();
    _timer = null;
    if (_sharing && _canShare) unawaited(_send(_drawing.snapshot()));
  }

  void _stopSharing() {
    _timer?.cancel();
    _ackTimer?.cancel();
    _revision = 0;
    _timer = null;
    if (_sharing) {
      _sharing = false;
      unawaited(_send(''));
    }
  }

  @override
  void dispose() {
    _stopSharing();
    _drawing.dispose();
    super.dispose();
  }

  void _undo() {
    if (_drawing.isEmpty) return;
    _drawing.undo();
    _flush();
  }

  void _clear() {
    _drawing.clear();
    _flush();
  }

  Widget _controls(bool canShare) {
    return Material(
      color: MuMuPalette.forest,
      child: IconTheme(
        data: const IconThemeData(color: Colors.white, size: 21),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Row(children: [
            IconButton(
                tooltip: '退出白板 (Esc)',
                onPressed: () => Navigator.pop(context),
                icon: const Icon(Icons.arrow_back_rounded)),
            Expanded(
                child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(children: [
                for (final (index, color) in MuMuDrawing.colors.indexed)
                  IconButton(
                    tooltip: const ['红色', '黄色', '绿色', '蓝色', '白色'][index],
                    icon: Icon(
                        _color == index
                            ? Icons.check_circle
                            : Icons.circle_outlined,
                        color: color),
                    onPressed: () => setState(() => _color = index),
                  ),
                PopupMenuButton<int>(
                  tooltip: '线宽',
                  initialValue: _width,
                  onSelected: (value) => setState(() => _width = value),
                  itemBuilder: (_) => [
                    for (final width in MuMuDrawing.sizes)
                      PopupMenuItem(value: width, child: Text('$width 像素')),
                  ],
                  icon: const Icon(Icons.line_weight_rounded),
                ),
                IconButton(
                    tooltip: '撤销 (Ctrl+Z)',
                    onPressed: _undo,
                    icon: const Icon(Icons.undo)),
                IconButton(
                    tooltip: '清空标注',
                    onPressed: _clear,
                    icon: const Icon(Icons.delete_outline)),
              ]),
            )),
            if (canShare)
              TextButton.icon(
                style: TextButton.styleFrom(foregroundColor: MuMuPalette.mint),
                icon: Icon(_sharing
                    ? Icons.stop_screen_share_outlined
                    : Icons.screen_share_outlined),
                label: Text(_sharing ? '停止共享标注' : '共享标注'),
                onPressed: () {
                  setState(() {
                    if (_sharing) {
                      _stopSharing();
                    } else if (_canShare) {
                      _sharing = true;
                      _flush();
                    }
                  });
                },
              ),
          ]),
        ),
      ),
    );
  }

  Widget _waiting() => const Center(
      child: Text('等待远程画面', style: TextStyle(color: Colors.white)));

  Widget _frame() {
    final image = ffi.imageModel;
    final texture = image.useTextureRender || peer.pi.forceTextureRender;
    if (!texture && image.image == null) return _waiting();
    return FittedBox(
      fit: BoxFit.contain,
      child: SizedBox(
        width: widget.frame.width,
        height: widget.frame.height,
        child: ClipRect(
            child: Stack(fit: StackFit.expand, children: [
          if (texture)
            muMuDisplayTextures(ffi, _waiting)
          else
            RawImage(
                image: image.image,
                fit: BoxFit.fill,
                filterQuality: FilterQuality.low),
          MouseRegion(
            cursor: SystemMouseCursors.precise,
            child: Listener(
              behavior: HitTestBehavior.opaque,
              onPointerDown: (e) {
                if (!_ready || e.buttons != kPrimaryButton) return;
                if (!_drawing.begin(
                        e.pointer, e.localPosition, _color, _width) &&
                    _drawing.isFull) {
                  showToast('标注已满，请撤销或清空后继续');
                }
              },
              onPointerMove: (e) {
                if (_drawing.move(e.pointer, e.localPosition) && _sharing) {
                  _timer ??= Timer(const Duration(milliseconds: 160), _flush);
                }
              },
              onPointerUp: (e) {
                _drawing.move(e.pointer, e.localPosition);
                if (_drawing.end(e.pointer)) _flush();
              },
              onPointerCancel: (e) {
                if (_drawing.end(e.pointer)) _flush();
              },
              child: CustomPaint(painter: MuMuDrawingPainter(_drawing)),
            ),
          ),
        ])),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            Navigator.pop(context),
        const SingleActivator(LogicalKeyboardKey.keyZ, control: true): _undo,
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          backgroundColor: Colors.black,
          body: AnimatedBuilder(
            animation: Listenable.merge(
                [peer, ffi.imageModel, ffi.qualityMonitorModel]),
            builder: (_, __) => Obx(() {
              final ready = _ready;
              final canShare = _canShare;
              if (!canShare && _sharing) {
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (mounted && _sharing && !_canShare) setState(_stopSharing);
                });
              }
              return Column(children: [
                _controls(canShare),
                Expanded(child: Center(child: ready ? _frame() : _waiting())),
                Container(
                  color: MuMuPalette.forestDeep,
                  width: double.infinity,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  child: Text(
                      !ready
                          ? '画面不可用或显示器已变化，请退出后重新打开白板。'
                          : !canShare
                              ? '仅本机标注 · 共享需要新版 Windows 被控端和控制权限'
                              : _sharing
                                  ? _shareStatus
                                  : '仅本机标注 · 点击共享标注可将当前笔迹发送至被控端',
                      style:
                          const TextStyle(color: Colors.white, fontSize: 12)),
                )
              ]);
            }),
          ),
        ),
      ),
    );
  }
}
