import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart' show appName, isWindows;
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/desktop/pages/remote_page.dart';
import 'package:flutter_hbb/desktop/widgets/tabbar_widget.dart';
import 'package:flutter_hbb/models/model.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:get/get.dart';

import 'mumudesk_theme.dart';

/// The tab pages own their sessions and textures. This route only paints the
/// existing frames. It never opens a session or sends pointer/keyboard events.
Future<void> showMuMuScreenWall(
    BuildContext context, DesktopTabController controller) async {
  if (controller.showingScreenWall || controller.length == 0) return;
  controller.showingScreenWall = true;
  try {
    final current = controller.state.value.selectedTabInfo.page;
    if (current is RemotePage) current.releaseInputForScreenWall();
    final selected = await Navigator.of(context).push<TabInfo>(
      PageRouteBuilder<TabInfo>(
        transitionDuration: Duration.zero,
        reverseTransitionDuration: Duration.zero,
        pageBuilder: (_, __, ___) => MuMuScreenWall(controller: controller),
      ),
    );
    if (context.mounted && selected != null) {
      final index = controller.state.value.tabs.indexOf(selected);
      if (index >= 0) controller.jumpTo(index);
    }
  } finally {
    controller.showingScreenWall = false;
  }
}

class MuMuScreenWall extends StatefulWidget {
  final DesktopTabController controller;
  const MuMuScreenWall({super.key, required this.controller});

  @override
  State<MuMuScreenWall> createState() => _MuMuScreenWallState();
}

class _MuMuScreenWallState extends State<MuMuScreenWall> {
  int _columns = 0;
  late final Timer _attachments;
  final _refreshClock = Stopwatch();
  final _refreshing = <(FFI, int)>{};

  List<FFI?> _sessions() => widget.controller.state.value.tabs
      .map((tab) => tab.page)
      .whereType<RemotePage>()
      .map((page) => page.attachedSession)
      .toList();

  @override
  void initState() {
    super.initState();
    // A tab can outlive its page's session or mount after the wall opens.
    var sessions = _sessions();
    _refreshClock.start();
    _attachments = Timer.periodic(const Duration(seconds: 1), (_) {
      final current = _sessions();
      if (!listEquals(current, sessions)) setState(() => sessions = current);
      if (_refreshClock.elapsed >= const Duration(seconds: 5)) {
        _refreshClock.reset();
        _refreshMissingDisplays();
      }
    });
  }

  void _refreshMissingDisplays() {
    if (!isWindows ||
        appName != 'MuMuDesk' ||
        !mounted ||
        !widget.controller.showingScreenWall ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    for (final tab in widget.controller.state.value.tabs) {
      final page = tab.page;
      if (page is! RemotePage || page.previewBlocked) continue;
      final ffi = page.attachedSession;
      if (ffi == null || ffi.closed || ffi.ffiModel.direct == null) continue;
      final pi = ffi.ffiModel.pi;
      if (!pi.isSet.value) continue;
      for (final display in _visibleDisplays(pi)) {
        if (!_displayAvailable(ffi, display)) {
          unawaited(_requestFrame(ffi, display));
        }
      }
    }
  }

  Future<void> _requestFrame(FFI ffi, int display) async {
    final key = (ffi, display);
    if (!_refreshing.add(key)) return;
    try {
      await bind.sessionRefresh(sessionId: ffi.sessionId, display: display);
    } catch (_) {
      // A tab may have closed. Only a delivered frame can clear the placeholder.
    } finally {
      _refreshing.remove(key);
    }
  }

  @override
  void dispose() {
    _attachments.cancel();
    _refreshClock.stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): () =>
              Navigator.pop(context),
        },
        child: Focus(
          autofocus: true,
          child: Scaffold(
            backgroundColor: MuMuPalette.forestDeep,
            body: SafeArea(
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
                    child: Row(children: [
                      const Icon(Icons.grid_view_rounded,
                          color: MuMuPalette.mint, size: 20),
                      const SizedBox(width: 9),
                      Expanded(
                          child: Text('屏幕墙 · 只读',
                              overflow: TextOverflow.ellipsis,
                              style: muMuText(
                                  fontSize: 17,
                                  color: Colors.white,
                                  fontWeight: FontWeight.w700))),
                      PopupMenuButton<int>(
                        tooltip: '每行画面数',
                        initialValue: _columns,
                        onSelected: (value) => setState(() => _columns = value),
                        itemBuilder: (_) => [
                          for (final columns in [0, 1, 2, 3, 4])
                            PopupMenuItem(
                                value: columns,
                                child:
                                    Text(columns == 0 ? '自动排列' : '$columns 列')),
                        ],
                        child: Padding(
                          padding: const EdgeInsets.all(8),
                          child: Text(
                              _columns == 0 ? '自动排列 ▾' : '$_columns 列 ▾',
                              style: muMuText(color: MuMuPalette.mint)),
                        ),
                      ),
                      IconButton(
                        tooltip: '返回远控 (Esc)',
                        onPressed: () => Navigator.pop(context),
                        icon: const Icon(Icons.close_rounded,
                            color: Colors.white),
                      ),
                    ]),
                  ),
                  Expanded(
                    child: Obx(() {
                      final state = widget.controller.state.value;
                      final tabs = state.tabs
                          .where((e) => e.page is RemotePage)
                          .toList();
                      if (tabs.isEmpty) {
                        return const Center(
                            child: Text('当前窗口没有远控会话',
                                style: TextStyle(color: Colors.white)));
                      }
                      return LayoutBuilder(builder: (context, size) {
                        final aspect =
                            size.maxWidth / math.max(1, size.maxHeight);
                        final auto =
                            math.sqrt(tabs.length * aspect * 9 / 16).ceil();
                        final capacity = math.max(1, size.maxWidth ~/ 210);
                        final columns = (_columns == 0 ? auto : _columns)
                            .clamp(1, math.min(tabs.length, capacity))
                            .toInt();
                        final width =
                            (size.maxWidth - 24 - 12 * (columns - 1)) / columns;
                        final rows = (tabs.length / columns).ceil();
                        final height = math.min(
                            width * 9 / 16 + 40,
                            math.max(
                                150.0, (size.maxHeight - 12 * rows) / rows));
                        return GridView.builder(
                          padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                          itemCount: tabs.length,
                          gridDelegate:
                              SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: columns,
                            mainAxisExtent: height,
                            mainAxisSpacing: 12,
                            crossAxisSpacing: 12,
                          ),
                          itemBuilder: (_, index) {
                            final tab = tabs[index];
                            return _WallTile(
                              key: ObjectKey(tab.page),
                              tab: tab,
                              selected:
                                  state.tabs.indexOf(tab) == state.selected,
                              onTap: () => Navigator.pop(context, tab),
                            );
                          },
                        );
                      });
                    }),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
                    child: Text('点选画面返回该会话。在同一窗口添加的远控标签会自动加入屏幕墙。',
                        style: muMuText(fontSize: 12, color: MuMuPalette.mint)),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
}

class _WallTile extends StatelessWidget {
  final TabInfo tab;
  final bool selected;
  final VoidCallback onTap;
  const _WallTile(
      {super.key,
      required this.tab,
      required this.selected,
      required this.onTap});

  @override
  Widget build(BuildContext context) {
    final page = tab.page as RemotePage;
    final ffi = page.attachedSession;
    final label = DesktopTab.tablabelGetter(tab.key).value;
    return Material(
      color: MuMuPalette.forest,
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Column(children: [
            Expanded(
              child: ColoredBox(
                color: Colors.black,
                child: Center(
                  child: ffi == null
                      ? _waiting()
                      : AnimatedBuilder(
                          animation: Listenable.merge([
                            ffi.ffiModel,
                            ffi.imageModel,
                            ffi.qualityMonitorModel
                          ]),
                          builder: (_, __) => Obx(() {
                            final peer = ffi.ffiModel;
                            if (!peer.pi.isSet.value ||
                                (isWindows && peer.direct == null) ||
                                page.attachedSession != ffi ||
                                peer.waitForFirstImage.value ||
                                page.previewBlocked ||
                                ffi.closed) {
                              return _waiting();
                            }
                            if (ffi.qualityMonitorModel.currentDecodedFps ==
                                null) {
                              return const Text('等待画面状态更新',
                                  style: TextStyle(
                                      fontSize: 12, color: Colors.white70));
                            }
                            final image = ffi.imageModel;
                            if (image.useTextureRender ||
                                peer.pi.forceTextureRender) {
                              return muMuDisplayTextures(ffi, _waiting);
                            }
                            return image.image == null
                                ? _waiting()
                                : RawImage(
                                    image: image.image,
                                    fit: BoxFit.contain,
                                    filterQuality: FilterQuality.medium);
                          }),
                        ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
              child: Row(children: [
                Icon(
                    selected
                        ? Icons.check_circle_rounded
                        : Icons.desktop_windows_rounded,
                    size: 16,
                    color: selected ? MuMuPalette.mint : Colors.white70),
                const SizedBox(width: 7),
                Expanded(
                    child: Text(label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: muMuText(fontSize: 13, color: Colors.white))),
                if (ffi != null)
                  AnimatedBuilder(
                    animation: Listenable.merge(
                        [ffi.ffiModel, ffi.qualityMonitorModel]),
                    builder: (_, __) => Obx(() {
                      if (!ffi.ffiModel.pi.isSet.value ||
                          page.attachedSession != ffi ||
                          page.previewBlocked ||
                          (isWindows && ffi.ffiModel.direct == null)) {
                        return const SizedBox.shrink();
                      }
                      final fps = ffi.qualityMonitorModel.currentDecodedFps;
                      final label = fps == null
                          ? ''
                          : fps == '0'
                              ? '采样 0 FPS'
                              : '$fps FPS';
                      return ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 86),
                        child: Tooltip(
                          message: label,
                          child: Text('$label  ',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  fontSize: 11, color: Colors.white70)),
                        ),
                      );
                    }),
                  ),
                const Icon(Icons.open_in_full_rounded,
                    size: 14, color: Colors.white70),
              ]),
            ),
          ]),
          Material(color: Colors.transparent, child: InkWell(onTap: onTap)),
        ],
      ),
    );
  }

  Widget _waiting() => Center(
        child: Text('点选查看连接状态',
            style: muMuText(fontSize: 12, color: Colors.white70)),
      );
}

Iterable<int> _visibleDisplays(PeerInfo pi) sync* {
  for (var index = 0; index < pi.displays.length; index++) {
    if (pi.currentDisplay == kAllDisplayValue || pi.currentDisplay == index) {
      yield index;
    }
  }
}

bool _displayAvailable(FFI ffi, int display) {
  if (ffi.closed || ffi.ffiModel.waitForFirstImage.value) return false;
  if (isWindows && appName == 'MuMuDesk' &&
      ffi.qualityMonitorModel.decodedFpsFor(display) == null) {
    return false;
  }
  return ffi.imageModel.useTextureRender || ffi.ffiModel.pi.forceTextureRender
      ? ffi.textureModel.getTextureId(display).value >= 0
      : ffi.imageModel.image != null;
}

bool muMuPreviewComplete(FFI ffi) {
  if (!isWindows || appName != 'MuMuDesk') {
    return !ffi.closed && !ffi.ffiModel.waitForFirstImage.value;
  }
  if (ffi.ffiModel.direct == null) return false;
  final displays = _visibleDisplays(ffi.ffiModel.pi);
  return displays.isNotEmpty && displays.every((i) => _displayAvailable(ffi, i));
}

Widget muMuDisplayTextures(FFI ffi, Widget Function() waiting) {
  final peer = ffi.ffiModel;
  final rect = peer.rect;
  if (rect == null || rect.isEmpty) return waiting();
  final layers = <Widget>[];
  for (final index in _visibleDisplays(peer.pi)) {
    final display = peer.pi.displays[index];
    if (display.width <= 0 || display.height <= 0) return waiting();
    final ready = _displayAvailable(ffi, index);
    if (!ready && !isWindows) continue;
    final scale = peer.isPeerLinux && display.scale > 0 ? display.scale : 1.0;
    layers.add(Positioned(
      left: display.x - rect.left,
      top: display.y - rect.top,
      width: display.width / scale,
      height: display.height / scale,
      child: ready
          ? Texture(
              textureId: ffi.textureModel.getTextureId(index).value,
              filterQuality: FilterQuality.medium)
          : ColoredBox(
              color: MuMuPalette.forestDeep,
              child: FractionallySizedBox(
                widthFactor: .65,
                heightFactor: .3,
                child: FittedBox(
                  child: Text('屏幕 ${index + 1} · 等待画面',
                      style: const TextStyle(color: Colors.white70)),
                ),
              ),
            ),
    ));
  }
  if (layers.isEmpty) return waiting();
  return FittedBox(
    fit: BoxFit.contain,
    child: SizedBox(
        width: rect.width, height: rect.height, child: Stack(children: layers)),
  );
}
