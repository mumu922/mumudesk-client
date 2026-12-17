import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/desktop/pages/remote_page.dart';
import 'package:flutter_hbb/desktop/widgets/tabbar_widget.dart';
import 'package:flutter_hbb/models/model.dart';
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
    _attachments = Timer.periodic(const Duration(seconds: 1), (_) {
      final current = _sessions();
      if (!listEquals(current, sessions)) setState(() => sessions = current);
    });
  }

  @override
  void dispose() {
    _attachments.cancel();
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
                                    filterQuality: FilterQuality.low);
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
                    animation: ffi.qualityMonitorModel,
                    builder: (_, __) {
                      final fps = ffi.qualityMonitorModel.currentDecodedFps;
                      final label = fps == null
                          ? ''
                          : fps == '0'
                              ? '本秒无新帧'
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
                    },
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

Widget muMuDisplayTextures(FFI ffi, Widget Function() waiting) {
  final peer = ffi.ffiModel;
  final rect = peer.rect;
  if (rect == null || rect.isEmpty) return waiting();
  final displays = peer.pi.getCurDisplays();
  final layers = <Widget>[];
  for (final (index, display) in displays.indexed) {
    final current = peer.pi.currentDisplay;
    final id = ffi.textureModel
        .getTextureId(current == kAllDisplayValue ? index : current)
        .value;
    if (id < 0) continue;
    final scale = peer.isPeerLinux && display.scale > 0 ? display.scale : 1.0;
    layers.add(Positioned(
      left: display.x - rect.left,
      top: display.y - rect.top,
      width: display.width / scale,
      height: display.height / scale,
      child: Texture(textureId: id, filterQuality: FilterQuality.low),
    ));
  }
  if (layers.isEmpty) return waiting();
  return FittedBox(
    fit: BoxFit.contain,
    child: SizedBox(
        width: rect.width, height: rect.height, child: Stack(children: layers)),
  );
}
