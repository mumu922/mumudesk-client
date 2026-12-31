// original cm window in Sciter version.

import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/common/widgets/audio_input.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/desktop/widgets/tabbar_widget.dart';
import 'package:flutter_hbb/models/chat_model.dart';
import 'package:flutter_hbb/models/cm_file_model.dart';
import 'package:flutter_hbb/utils/platform_channel.dart';
import 'package:get/get.dart';
import 'package:percent_indicator/linear_percent_indicator.dart';
import 'package:provider/provider.dart';
import 'package:window_manager/window_manager.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:window_size/window_size.dart' as window_size;

import '../../common.dart';
import '../../common/widgets/chat_page.dart';
import '../../models/file_model.dart';
import '../../models/platform_model.dart';
import '../../models/server_model.dart';
import '../mumudesk/mumudesk_cursor.dart';
import '../mumudesk/mumudesk_session_bar.dart';
import '../mumudesk/mumudesk_theme.dart';

/// Set only by this window's own close control, and only once the user has confirmed. Any other
/// way the window can go - a session logout closing every window, the window manager, a native
/// title-bar button this app does not draw - leaves it false, which is the honest answer:
/// nothing in that close says who asked for it. It lives at file scope because the control that
/// sets it (`ConnectionManagerState`) and the handler that reads it (`_DesktopServerPageState`)
/// are different widgets.
bool _cmClosedByOperator = false;

class DesktopServerPage extends StatefulWidget {
  const DesktopServerPage({Key? key}) : super(key: key);

  @override
  State<DesktopServerPage> createState() => _DesktopServerPageState();
}

class _DesktopServerPageState extends State<DesktopServerPage>
    with WindowListener, AutomaticKeepAliveClientMixin {
  final tabController = gFFI.serverModel.tabController;

  _DesktopServerPageState() {
    gFFI.ffiModel.updateEventListener(gFFI.sessionId, "");
    Get.put<DesktopTabController>(tabController);
    tabController.onRemoved = (_, id) {
      onRemoveId(id);
    };
  }

  @override
  void initState() {
    windowManager.addListener(this);
    super.initState();
  }

  @override
  void dispose() {
    windowManager.removeListener(this);
    super.dispose();
  }

  @override
  void onWindowClose() {
    // Other platforms keep the old behaviour exactly: the ambiguity this guards against is a
    // Linux session logout, which closes every window in the session.
    final byOperator = _cmClosedByOperator || !isLinux;
    Future.wait(
            [gFFI.serverModel.closeAll(byOperator: byOperator), gFFI.close()])
        .then((_) {
      if (isMacOS) {
        RdPlatformChannel.instance.terminate();
      } else {
        windowManager.setPreventClose(false);
        windowManager.close();
      }
    });
    super.onWindowClose();
  }

  void onRemoveId(String id) {
    if (tabController.state.value.tabs.isEmpty) {
      windowManager.close();
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: gFFI.serverModel),
        ChangeNotifierProvider.value(value: gFFI.chatModel),
      ],
      child: Consumer<ServerModel>(
        builder: (context, serverModel, child) {
          final compactWindow = isMuMuDeskWindows && serverModel.cmCompact;
          final body = Scaffold(
            backgroundColor: compactWindow
                ? Colors.transparent
                : Theme.of(context).colorScheme.background,
            body: ConnectionManager(),
          );
          if (compactWindow) return body;
          return isLinux
              ? buildVirtualWindowFrame(context, body)
              : workaroundWindowBorder(
                  context,
                  Container(
                    decoration: BoxDecoration(
                        border:
                            Border.all(color: MyTheme.color(context).border!)),
                    child: body,
                  ));
        },
      ),
    );
  }

  @override
  bool get wantKeepAlive => true;
}

class ConnectionManager extends StatefulWidget {
  @override
  State<StatefulWidget> createState() => ConnectionManagerState();
}

class ConnectionManagerState extends State<ConnectionManager>
    with WidgetsBindingObserver {
  final RxBool _controlPageBlock = false.obs;
  final RxBool _sidePageBlock = false.obs;
  Timer? _compactTimer;
  Timer? _iconTimer;
  Timer? _iconHideTimer;
  Timer? _hiddenHoverTimer;
  Rect? _hiddenHotZone;
  bool _hiddenHoverArmed = false;
  bool _cmIconHidden = false;
  int _iconHiddenRequest = 0;
  Future<void> _iconOperation = Future<void>.value();
  bool _hiddenRestoreQueued = false;
  bool _wasCompactable = false;
  int? _compactClientId;
  bool _readyResetQueued = false;

  ConnectionManagerState() {
    gFFI.serverModel.tabController.onSelected = (client_id_str) {
      final client_id = int.tryParse(client_id_str);
      if (client_id != null) {
        final client =
            gFFI.serverModel.clients.firstWhereOrNull((e) => e.id == client_id);
        if (client != null) {
          gFFI.chatModel.changeCurrentKey(MessageKey(client.peerId, client.id));
          if (client.unreadChatMessageCount.value > 0) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              client.unreadChatMessageCount.value = 0;
              gFFI.chatModel.showChatPage(MessageKey(client.peerId, client.id));
            });
          }
          windowManager.setTitle(getWindowNameWithId(client.peerId));
          gFFI.cmFileModel.updateCurrentClientId(client.id);
        }
      }
    };
    gFFI.chatModel.isConnManager = true;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    if (state == AppLifecycleState.resumed) {
      if (!allowRemoteCMModification()) {
        shouldBeBlocked(_controlPageBlock, null);
        shouldBeBlocked(_sidePageBlock, null);
      }
    }
  }

  @override
  void initState() {
    gFFI.serverModel.updateClientState();
    WidgetsBinding.instance.addObserver(this);
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !isMuMuDeskWindows) return;
      final model = gFFI.serverModel;
      if (model.cmCompact) {
        _scheduleIcon();
      } else {
        _scheduleCompact();
      }
    });
  }

  @override
  void dispose() {
    _compactTimer?.cancel();
    _iconTimer?.cancel();
    _iconHideTimer?.cancel();
    _hiddenHoverTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void _scheduleCompact() {
    _compactTimer?.cancel();
    _iconTimer?.cancel();
    _iconHideTimer?.cancel();
    if (_cmIconHidden && mounted) {
      // Restore the native window first. Returning here prevents this pointer
      // event from starting a second, concurrent icon resize.
      unawaited(_restoreControlledBar(expand: false));
      return;
    }
    final model = gFFI.serverModel;
    if (!model.canCompactCm || model.showElevation) return;
    if (model.cmIconCompact) {
      unawaited(_restoreControlledBar(expand: false));
      return;
    }
    if (model.cmCompact) {
      _scheduleIcon();
      return;
    }
    _compactTimer = Timer(muMuSessionBarIdle, () {
      if (model.canCompactCm && !gFFI.chatModel.isShowCMSidePage) {
        model.setCmCompact(true).then((_) => _scheduleIcon());
      }
    });
  }

  void _scheduleIcon() {
    _iconTimer?.cancel();
    final model = gFFI.serverModel;
    if (!model.canCompactCm ||
        model.showElevation ||
        !model.cmCompact ||
        model.cmIconCompact) return;
    _iconTimer = Timer(muMuSessionBarIdle, () {
      if (model.canCompactCm &&
          !model.showElevation &&
          model.cmCompact &&
          !gFFI.chatModel.isShowCMSidePage) {
        model.setCmIconCompact(true);
        _scheduleIconHide();
      }
    });
  }

  void _scheduleIconHide() {
    _iconHideTimer?.cancel();
    final model = gFFI.serverModel;
    if (!model.canCompactCm || model.showElevation || !model.cmIconCompact) {
      return;
    }
    _iconHideTimer = Timer(muMuSessionBarHideDelay, () {
      if (!mounted || !model.canCompactCm || !model.cmIconCompact) return;
      _setIconHidden(true);
    });
  }

  Future<void> _queueIconOperation(Future<void> Function() action) {
    final operation = _iconOperation.then((_) => action());
    _iconOperation = operation.then<void>((_) {}, onError: (error, stack) {
      debugPrint('Connection manager window operation failed: $error');
    });
    return operation;
  }

  Future<void> _setIconHidden(bool hidden) {
    final request = ++_iconHiddenRequest;
    return _queueIconOperation(() async {
      if (!mounted ||
          !hidden ||
          request != _iconHiddenRequest ||
          _cmIconHidden ||
          !isMuMuDeskWindows ||
          !gFFI.serverModel.cmIconCompact) {
        return;
      }
      try {
        final info = await window_size.getWindowInfo();
        final screen = info.screen;
        if (screen == null || request != _iconHiddenRequest) return;
        final position =
            await windowManager.getPosition(ignoreDevicePixelRatio: true);
        final currentSize =
            await windowManager.getSize(ignoreDevicePixelRatio: true);
        final frame = screen.visibleFrame;
        const logicalSize = Size(4, 44);
        final size = logicalSize * info.scaleFactor;
        final onRight =
            position.dx + currentSize.width / 2 >= frame.left + frame.width / 2;
        final x = onRight ? frame.right - size.width : frame.left;
        final y = position.dy.clamp(frame.top, frame.bottom - size.height);
        await windowManager.setBounds(
          Rect.fromLTWH(x, y, size.width, size.height),
          ignoreDevicePixelRatio: true,
        );
        if (mounted &&
            request == _iconHiddenRequest &&
            gFFI.serverModel.cmIconCompact) {
          setState(() => _cmIconHidden = true);
          _hiddenHotZone = Rect.fromLTWH(x, y, size.width, size.height);
          _startHiddenHoverWatch();
        }
      } catch (e) {
        debugPrint('Failed to hide connection manager edge: $e');
      }
    });
  }

  void _startHiddenHoverWatch() {
    _hiddenHoverTimer?.cancel();
    final zone = _hiddenHotZone;
    if (zone == null || !isMuMuDeskWindows) return;
    final cursor = muMuGlobalCursor();
    _hiddenHoverArmed = cursor == null || !zone.contains(cursor);
    _hiddenHoverTimer = Timer.periodic(const Duration(milliseconds: 50), (_) {
      if (!mounted || !_cmIconHidden) {
        _stopHiddenHoverWatch();
        return;
      }
      final cursor = muMuGlobalCursor();
      if (cursor == null) return;
      if (!zone.contains(cursor)) {
        _hiddenHoverArmed = true;
        return;
      }
      if (!_hiddenHoverArmed) return;
      _stopHiddenHoverWatch();
      unawaited(_restoreControlledBar(expand: false));
    });
  }

  void _stopHiddenHoverWatch() {
    _hiddenHoverTimer?.cancel();
    _hiddenHoverTimer = null;
  }

  Future<void> _restoreControlledBar({required bool expand}) {
    _iconHiddenRequest++;
    _stopHiddenHoverWatch();
    return _queueIconOperation(() async {
      _iconHideTimer?.cancel();
      final model = gFFI.serverModel;
      final hidden = _cmIconHidden;
      if (!mounted) return;
      if (model.cmIconCompact) {
        await model.setCmIconCompact(false);
      }
      if (expand && model.cmCompact) {
        await model.setCmCompact(false);
      }
      if (hidden) {
        if (mounted) setState(() => _cmIconHidden = false);
      }
      if (mounted) _scheduleCompact();
    });
  }

  /// Starts a freshly authorized controlled session from a clean bar state:
  /// no leftover hidden handle / icon / expanded flag from the previous peer.
  Future<void> _resetControlledBarForSession() {
    _iconHiddenRequest++;
    _iconHideTimer?.cancel();
    _stopHiddenHoverWatch();
    return _queueIconOperation(() async {
      final model = gFFI.serverModel;
      if (!mounted) return;
      if (_cmIconHidden) {
        setState(() => _cmIconHidden = false);
      }
      if (model.cmIconCompact) {
        await model.setCmIconCompact(false);
      }
      if (model.cmExpanded) {
        await model.setCmExpanded(false);
      }
      if (!mounted) return;
      if (model.cmCompact) {
        _scheduleIcon();
      } else {
        _scheduleCompact();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final serverModel = Provider.of<ServerModel>(context);
    if (isMuMuDeskWindows) {
      // Detect a newly authorized controlled session (new client id, or the
      // first compactable state after a disconnect) so stale hidden/icon
      // state and timers from the previous peer cannot leak into it.
      final single =
          serverModel.clients.length == 1 ? serverModel.clients.single : null;
      final compactable = single != null && serverModel.canCompactCm;
      if (compactable &&
          (!_wasCompactable || _compactClientId != single.id) &&
          !_readyResetQueued) {
        _readyResetQueued = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _readyResetQueued = false;
          if (!mounted) return;
          unawaited(_resetControlledBarForSession());
        });
      }
      _wasCompactable = compactable;
      _compactClientId = compactable ? single.id : null;
    }
    if (_cmIconHidden &&
        (!serverModel.cmCompact ||
            !serverModel.cmIconCompact ||
            !serverModel.canCompactCm) &&
        !_hiddenRestoreQueued) {
      _hiddenRestoreQueued = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        unawaited(_restoreControlledBar(expand: false).whenComplete(() {
          _hiddenRestoreQueued = false;
        }));
      });
    }
    pointerHandler(PointerEvent e) {
      if (isMuMuDeskWindows) _scheduleCompact();
      if (serverModel.cmHiddenTimer != null) {
        serverModel.cmHiddenTimer!.cancel();
        serverModel.cmHiddenTimer = null;
        debugPrint("CM hidden timer has been canceled");
      }
    }

    if (isMuMuDeskWindows && serverModel.clients.isNotEmpty) {
      if (serverModel.cmCompact && serverModel.canCompactCm) {
        if (serverModel.showElevation && serverModel.cmIconCompact) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) serverModel.setCmIconCompact(false);
          });
        }
        if (!serverModel.cmIconCompact &&
            (_iconTimer == null || !_iconTimer!.isActive)) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _scheduleIcon();
          });
        }
        final card = _CompactConnectionCard(
          key: ValueKey(serverModel.clients.single.id),
          client: serverModel.clients.single,
          compact: serverModel.cmIconCompact,
          expanded: serverModel.cmExpanded,
          onActivity: () {
            unawaited(_restoreControlledBar(expand: false));
          },
          onToggle: () {
            if (serverModel.cmIconCompact) {
              unawaited(_restoreControlledBar(expand: false));
            } else {
              unawaited(serverModel.setCmExpanded(!serverModel.cmExpanded));
              _scheduleIcon();
            }
          },
          onOpenPanel: () {
            unawaited(_restoreControlledBar(expand: true));
          },
          onCompact: () async {
            if (!serverModel.canCompactCm || serverModel.showElevation) return;
            await serverModel.setCmCompact(true);
            await serverModel.setCmIconCompact(true);
            _scheduleIconHide();
          },
          hidden: _cmIconHidden,
        );
        // The controlled-session bar must remain interactive during an active
        // remote session. Remote input blocking applies to the session canvas,
        // not to this local window control.
        return card;
      }
      if (serverModel.cmCompact) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && !serverModel.canCompactCm) {
            serverModel.setCmCompact(false);
          }
        });
      }
      // Native resize arrives after the model change. The full controls
      // cannot be laid out in the 44 px compact window during that frame.
      if (MediaQuery.sizeOf(context).height <=
          kConnectionManagerWindowSizeCompact.height) {
        return const SizedBox.shrink();
      }
    }

    if (isMuMuDeskWindows && serverModel.clients.isEmpty) {
      // The session ended while the window still had a compact size. Do not
      // paint the full "Waiting" layout into that tiny layered window (it
      // showed up as a white dialog next to the icon); restore the full size
      // first and stay transparent until the resize arrives.
      if (serverModel.cmCompact) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) serverModel.setCmCompact(false);
        });
      }
      if (MediaQuery.sizeOf(context).height <
          kConnectionManagerWindowSizeClosedChat.height) {
        return const SizedBox.shrink();
      }
    }

    return serverModel.clients.isEmpty
        ? Column(
            children: [
              buildTitleBar(),
              Expanded(
                child: Center(
                  child: Text(translate("Waiting")),
                ),
              ),
            ],
          )
        : Listener(
            onPointerDown: pointerHandler,
            onPointerMove: pointerHandler,
            onPointerHover: isMuMuDeskWindows ? pointerHandler : null,
            child: DesktopTab(
              showTitle: false,
              showMaximize: false,
              showMinimize: true,
              showClose: true,
              onWindowCloseButton: handleWindowCloseButton,
              controller: serverModel.tabController,
              selectedBorderColor: MyTheme.accent,
              maxLabelWidth: 100,
              tail: isMuMuDeskWindows &&
                      serverModel.canCompactCm &&
                      !context.watch<ChatModel>().isShowCMSidePage
                  ? Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          padding: EdgeInsets.zero,
                          tooltip: '收起连接详情',
                          icon: const Icon(Icons.expand_less_rounded, size: 18),
                          onPressed: () =>
                              checkClickTime(serverModel.clients.single.id, () {
                            if (mounted && serverModel.canCompactCm) {
                              serverModel.setCmCompact(true);
                            }
                          }),
                        ),
                        IconButton(
                          padding: EdgeInsets.zero,
                          tooltip: '缩成小图标',
                          icon:
                              const Icon(Icons.remove_circle_outline, size: 18),
                          onPressed: () => checkClickTime(
                              serverModel.clients.single.id, () async {
                            if (mounted &&
                                serverModel.canCompactCm &&
                                !serverModel.showElevation) {
                              await serverModel.setCmCompact(true);
                              await serverModel.setCmIconCompact(true);
                            }
                          }),
                        ),
                      ],
                    )
                  : null,
              tabBuilder: (key, icon, label, themeConf) {
                final client = serverModel.clients
                    .firstWhereOrNull((client) => client.id.toString() == key);
                return Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Tooltip(
                        message: key,
                        waitDuration: Duration(seconds: 1),
                        child: label),
                    unreadMessageCountBuilder(client?.unreadChatMessageCount)
                        .marginOnly(left: 4),
                  ],
                );
              },
              pageViewBuilder: (pageView) => LayoutBuilder(
                builder: (context, constrains) {
                  var borderWidth = 0.0;
                  if (constrains.maxWidth >
                      kConnectionManagerWindowSizeClosedChat.width) {
                    borderWidth = kConnectionManagerWindowSizeOpenChat.width -
                        constrains.maxWidth;
                  } else {
                    borderWidth = kConnectionManagerWindowSizeClosedChat.width -
                        constrains.maxWidth;
                  }
                  if (borderWidth < 0 || borderWidth > 50) {
                    borderWidth = 0;
                  }
                  final realClosedWidth =
                      kConnectionManagerWindowSizeClosedChat.width -
                          borderWidth;
                  final realChatPageWidth =
                      constrains.maxWidth - realClosedWidth;
                  final row = Row(children: [
                    if (constrains.maxWidth >
                        kConnectionManagerWindowSizeClosedChat.width)
                      Consumer<ChatModel>(
                          builder: (_, model, child) => SizedBox(
                                width: realChatPageWidth,
                                child: allowRemoteCMModification()
                                    ? buildSidePage()
                                    : buildRemoteBlock(
                                        child: buildSidePage(),
                                        block: _sidePageBlock,
                                        mask: true),
                              )),
                    SizedBox(
                        width: realClosedWidth,
                        child: SizedBox(
                            width: realClosedWidth,
                            child: allowRemoteCMModification()
                                ? pageView
                                : buildRemoteBlock(
                                    child: _buildKeyEventBlock(pageView),
                                    block: _controlPageBlock,
                                    mask: false,
                                  ))),
                  ]);
                  return Container(
                    color: Theme.of(context).scaffoldBackgroundColor,
                    child: row,
                  );
                },
              ),
            ),
          );
  }

  Widget buildSidePage() {
    final selected = gFFI.serverModel.tabController.state.value.selected;
    if (selected < 0 || selected >= gFFI.serverModel.clients.length) {
      return Offstage();
    }
    final clientType = gFFI.serverModel.clients[selected].type_();
    if (clientType == ClientType.file) {
      return _FileTransferLogPage();
    } else {
      return ChatPage(type: ChatPageType.desktopCM);
    }
  }

  Widget _buildKeyEventBlock(Widget child) {
    return ExcludeFocus(child: child, excluding: true);
  }

  Widget buildTitleBar() {
    return SizedBox(
      height: kDesktopRemoteTabBarHeight,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          const _AppIcon(),
          Expanded(
            child: GestureDetector(
              onPanStart: (d) {
                windowManager.startDragging();
              },
              child: Container(
                color: Theme.of(context).colorScheme.background,
              ),
            ),
          ),
          const SizedBox(
            width: 4.0,
          ),
          const _CloseButton()
        ],
      ),
    );
  }

  Widget buildScrollJumper() {
    final offstage = gFFI.serverModel.clients.length < 2;
    final sc = gFFI.serverModel.tabController.state.value.scrollController;
    return Offstage(
        offstage: offstage,
        child: Row(
          children: [
            ActionIcon(
                icon: Icons.arrow_left, iconSize: 22, onTap: sc.backward),
            ActionIcon(
                icon: Icons.arrow_right, iconSize: 22, onTap: sc.forward),
          ],
        ));
  }

  Future<bool> handleWindowCloseButton() async {
    var tabController = gFFI.serverModel.tabController;
    final connLength = tabController.length;
    if (connLength <= 1) {
      _cmClosedByOperator = true;
      windowManager.close();
      return true;
    } else {
      final bool res;
      if (!option2bool(kOptionEnableConfirmClosingTabs,
          bind.mainGetLocalOption(key: kOptionEnableConfirmClosingTabs))) {
        res = true;
      } else {
        res = await closeConfirmDialog();
      }
      if (res) {
        // After the dialog, never before it: an external close while it is open must not
        // inherit an intent the user had not expressed yet.
        _cmClosedByOperator = true;
        windowManager.close();
      }
      return res;
    }
  }
}

Widget buildConnectionCard(Client client) {
  return Consumer<ServerModel>(
    builder: (context, value, child) {
      return Column(
        mainAxisAlignment: MainAxisAlignment.start,
        crossAxisAlignment: CrossAxisAlignment.start,
        key: ValueKey(client.id),
        children: [
          _CmHeader(client: client),
          client.type_() == ClientType.file ||
                  client.type_() == ClientType.portForward ||
                  client.type_() == ClientType.terminal ||
                  client.disconnected
              ? Offstage()
              : _PrivilegeBoard(client: client),
          Expanded(
            child: Align(
              alignment: Alignment.bottomCenter,
              child: _CmControlPanel(client: client),
            ),
          )
        ],
      ).paddingSymmetric(vertical: 4.0, horizontal: 8.0);
    },
  );
}

class _CompactConnectionCard extends StatelessWidget {
  final Client client;
  final bool compact;
  final bool expanded;
  final bool hidden;
  final VoidCallback onActivity;
  final VoidCallback onToggle;
  final VoidCallback onOpenPanel;
  final Future<void> Function() onCompact;

  const _CompactConnectionCard({
    super.key,
    required this.client,
    required this.compact,
    required this.expanded,
    required this.hidden,
    required this.onActivity,
    required this.onToggle,
    required this.onOpenPanel,
    required this.onCompact,
  });

  String get _details {
    final access = client.keyboard ? '已允许键鼠' : '未允许键鼠';
    final from = client.peerId.trim();
    return from.isEmpty ? '被控端 · $access' : '来自 $from · $access';
  }

  Future<void> _dragToEdge(BuildContext context) async {
    try {
      await windowManager.startDragging();
      if (!context.mounted) return;
      final info = await window_size.getWindowInfo();
      final screen = info.screen;
      if (screen == null) return;
      final position =
          await windowManager.getPosition(ignoreDevicePixelRatio: true);
      final size = await windowManager.getSize(ignoreDevicePixelRatio: true);
      final frame = screen.visibleFrame;
      final leftGap = (position.dx - frame.left).abs();
      final rightGap = (frame.right - position.dx - size.width).abs();
      final x = leftGap <= rightGap ? frame.left : frame.right - size.width;
      final y = position.dy.clamp(frame.top, frame.bottom - size.height);
      await windowManager.setPosition(Offset(x, y),
          ignoreDevicePixelRatio: true);
    } catch (e) {
      debugPrint('Failed to snap connection manager: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final badge = MuMuSessionBadge(
      key: const ValueKey('mumu-compact-connection-bar'),
      compact: compact,
      hidden: hidden,
      controlled: true,
      clock: client.cmSessionClock,
      details: expanded && !compact ? _details : null,
      onPanStart: (_) => _dragToEdge(context),
      onHover: onActivity,
      onToggle: onToggle,
      onOpenPanel: onOpenPanel,
      onCompact: () async {
        if (context.mounted) await onCompact();
      },
      onDisconnect: () => checkClickTime(client.id, () {
        if (context.mounted) bind.cmCloseConnection(connId: client.id);
      }),
    );
    if (compact) {
      // Icon (44x44) and hidden handle (4x44) size themselves inside the
      // compact native window.
      return badge;
    }
    final size =
        expanded ? kMuMuConnectionBarExpandedSize : kMuMuConnectionBarSize;
    return Align(
      alignment: Alignment.topLeft,
      child: SizedBox(width: size.width, height: size.height, child: badge),
    );
  }
}

class _AppIcon extends StatelessWidget {
  const _AppIcon({Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: EdgeInsets.symmetric(horizontal: 4.0),
      child: loadIcon(30),
    );
  }
}

class _CloseButton extends StatelessWidget {
  const _CloseButton({Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return IconButton(
      onPressed: () {
        windowManager.close();
      },
      icon: const Icon(
        IconFont.close,
        size: 18,
      ),
      splashColor: Colors.transparent,
      hoverColor: Colors.transparent,
    );
  }
}

class _CmHeader extends StatefulWidget {
  final Client client;

  const _CmHeader({Key? key, required this.client}) : super(key: key);

  @override
  State<_CmHeader> createState() => _CmHeaderState();
}

class _CmHeaderState extends State<_CmHeader>
    with AutomaticKeepAliveClientMixin {
  Client get client => widget.client;

  final _time = 0.obs;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(Duration(seconds: 1), (_) {
      if (client.authorized && !client.disconnected) {
        _time.value = isMuMuDeskWindows
            ? client.cmSessionClock.elapsed.inSeconds
            : _time.value + 1;
      }
    });
    // Call onSelected in post frame callback, since we cannot guarantee that the callback will not call setState.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      gFFI.serverModel.tabController.onSelected?.call(client.id.toString());
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    if (isMuMuDeskWindows) {
      final kind = client.type_() == ClientType.terminal
          ? '终端'
          : client.type_() == ClientType.file
              ? '文件传输'
              : client.type_() == ClientType.camera
                  ? '摄像头'
                  : client.portForward.isNotEmpty
                      ? '端口转发'
                      : '远程桌面';
      return Container(
        margin: const EdgeInsets.fromLTRB(4, 6, 4, 6),
        padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
        decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(19),
            gradient: const LinearGradient(
                colors: [Color(0xff6552b7), Color(0xff8875d5)])),
        child: Row(children: [
          const MuMuCat(size: 46, paws: true),
          const SizedBox(width: 10),
          Expanded(
              child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                        client.disconnected
                            ? '连接已结束'
                            : client.authorized
                                ? '$kind · 被控端已连接'
                                : '$kind · 请求访问',
                        style: muMuText(fontSize: 12, color: Colors.white))),
                const SizedBox(height: 3),
                Text(client.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: muMuText(
                        fontSize: 17,
                        color: Colors.white,
                        fontWeight: FontWeight.w700)),
                FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(client.peerId,
                        style: muMuText(
                            mono: true, fontSize: 14, color: Colors.white))),
                if (client.portForward.isNotEmpty)
                  FittedBox(
                      child: Text(client.portForward,
                          style: muMuText(fontSize: 11, color: Colors.white))),
                if (client.authorized && !client.disconnected)
                  Obx(() => Text(
                      formatDurationToTime(Duration(
                          seconds: max(_time.value,
                              client.cmSessionClock.elapsed.inSeconds))),
                      style: muMuText(fontSize: 11, color: MuMuPalette.mint))),
              ])),
          if (client.authorized &&
              !client.disconnected &&
              [ClientType.remote, ClientType.file, ClientType.camera]
                  .contains(client.type_()))
            IconButton(
                onPressed: () => checkClickTime(client.id, () {
                      if (client.type_() == ClientType.file) {
                        gFFI.chatModel.toggleCMFilePage();
                      } else {
                        gFFI.chatModel.toggleCMChatPage(
                            MessageKey(client.peerId, client.id));
                      }
                    }),
                tooltip: client.type_() == ClientType.file ? '传输记录' : '聊天',
                icon: Icon(
                    client.type_() == ClientType.file
                        ? Icons.folder_open_rounded
                        : Icons.chat_bubble_rounded,
                    color: Colors.white)),
        ]),
      );
    }
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(10.0),
        gradient: LinearGradient(
          begin: Alignment.topRight,
          end: Alignment.bottomLeft,
          colors: [
            Color(0xff00bfe1),
            Color(0xff0071ff),
          ],
        ),
      ),
      margin: EdgeInsets.symmetric(horizontal: 5.0, vertical: 10.0),
      padding: EdgeInsets.only(
        top: 10.0,
        bottom: 10.0,
        left: 10.0,
        right: 5.0,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildClientAvatar().marginOnly(right: 10.0),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.start,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                FittedBox(
                    child: Text(
                  client.name,
                  style: TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                    fontSize: 20,
                    overflow: TextOverflow.ellipsis,
                  ),
                  maxLines: 1,
                )),
                FittedBox(
                  child: Text(
                    "(${client.peerId})",
                    style: TextStyle(color: Colors.white, fontSize: 14),
                  ),
                ),
                if (client.type_() == ClientType.terminal)
                  FittedBox(
                    child: Text(
                      translate("Terminal"),
                      style: TextStyle(color: Colors.white70, fontSize: 12),
                    ),
                  ),
                if (client.type_() == ClientType.file)
                  FittedBox(
                    child: Text(
                      translate("Transfer file"),
                      style: TextStyle(color: Colors.white70, fontSize: 12),
                    ),
                  ),
                if (client.type_() == ClientType.camera)
                  FittedBox(
                    child: Text(
                      translate("View camera"),
                      style: TextStyle(color: Colors.white70, fontSize: 12),
                    ),
                  ),
                if (client.portForward.isNotEmpty)
                  FittedBox(
                    child: Text(
                      "Port Forward: ${client.portForward}",
                      style: TextStyle(color: Colors.white70, fontSize: 12),
                    ),
                  ),
                SizedBox(height: 10.0),
                FittedBox(
                    child: Row(
                  children: [
                    Text(
                      client.authorized
                          ? client.disconnected
                              ? translate("Disconnected")
                              : translate("Connected")
                          : "${translate("Request access to your device")}...",
                      style: TextStyle(color: Colors.white),
                    ).marginOnly(right: 8.0),
                    if (client.authorized)
                      Obx(
                        () => Text(
                          formatDurationToTime(
                            Duration(seconds: _time.value),
                          ),
                          style: TextStyle(color: Colors.white),
                        ),
                      )
                  ],
                ))
              ],
            ),
          ),
          Offstage(
            offstage: !client.authorized ||
                (client.type_() != ClientType.remote &&
                    client.type_() != ClientType.file &&
                    client.type_() != ClientType.camera),
            child: IconButton(
              onPressed: () => checkClickTime(client.id, () {
                if (client.type_() == ClientType.file) {
                  gFFI.chatModel.toggleCMFilePage();
                } else {
                  gFFI.chatModel
                      .toggleCMChatPage(MessageKey(client.peerId, client.id));
                }
              }),
              icon: SvgPicture.asset(client.type_() == ClientType.file
                  ? 'assets/file_transfer.svg'
                  : 'assets/chat2.svg'),
              splashRadius: kDesktopIconButtonSplashRadius,
            ),
          )
        ],
      ),
    );
  }

  @override
  bool get wantKeepAlive => true;

  Widget _buildClientAvatar() {
    return buildAvatarWidget(
          avatar: client.avatar,
          size: 70,
          borderRadius: 15,
          fallback: _buildInitialAvatar(),
        ) ??
        _buildInitialAvatar();
  }

  Widget _buildInitialAvatar() {
    return Container(
      width: 70,
      height: 70,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: str2color(client.name),
        borderRadius: BorderRadius.circular(15.0),
      ),
      child: Text(
        client.name.isNotEmpty ? client.name[0] : '?',
        style: TextStyle(
          fontWeight: FontWeight.bold,
          color: Colors.white,
          fontSize: 55,
        ),
      ),
    );
  }
}

class _PrivilegeBoard extends StatefulWidget {
  final Client client;

  const _PrivilegeBoard({Key? key, required this.client}) : super(key: key);

  @override
  State<StatefulWidget> createState() => _PrivilegeBoardState();
}

class _PrivilegeBoardState extends State<_PrivilegeBoard> {
  late final client = widget.client;
  Widget buildPermissionIcon(bool enabled, IconData iconData,
      Function(bool)? onTap, String tooltipText,
      {required bool canModify}) {
    return Tooltip(
      message: "$tooltipText: ${enabled ? "ON" : "OFF"}",
      waitDuration: Duration.zero,
      child: Container(
        decoration: BoxDecoration(
          color: isMuMuDeskWindows
              ? (enabled ? MuMuPalette.creamDeep : MuMuPalette.surfaceMuted)
              : enabled
                  ? (canModify
                      ? MyTheme.accent
                      : MyTheme.accent.withOpacity(0.6))
                  : Colors.grey[700],
          borderRadius: BorderRadius.circular(10.0),
        ),
        padding: EdgeInsets.all(isMuMuDeskWindows ? 4 : 8),
        child: InkWell(
          onTap: canModify
              ? () =>
                  checkClickTime(widget.client.id, () => onTap?.call(!enabled))
              : null,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              Expanded(
                child: Icon(
                  iconData,
                  size: isMuMuDeskWindows ? 20 : null,
                  color: isMuMuDeskWindows
                      ? (enabled ? MuMuPalette.tealDark : MuMuPalette.inkMuted)
                      : Colors.white,
                ),
              ),
              if (isMuMuDeskWindows)
                FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Row(children: [
                      Icon(
                          enabled
                              ? Icons.check_circle
                              : Icons.remove_circle_outline,
                          size: 11,
                          color: enabled
                              ? MuMuPalette.teal
                              : MuMuPalette.inkMuted),
                      const SizedBox(width: 2),
                      Text(
                          {
                                Icons.keyboard: '键鼠',
                                Icons.assignment_rounded: '剪贴板',
                                Icons.volume_up_rounded: '声音',
                                Icons.upload_file_rounded: '文件',
                                Icons.restart_alt_rounded: '重启',
                                Icons.videocam_rounded: '录像',
                                Icons.block: '屏蔽输入',
                                Icons.visibility_off: '隐私屏',
                              }[iconData] ??
                              tooltipText,
                          maxLines: 1,
                          style: muMuText(
                              fontSize: 9,
                              color: enabled
                                  ? MuMuPalette.tealDark
                                  : MuMuPalette.inkMuted)),
                    ])),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final crossAxisCount = 4;
    final spacing = isMuMuDeskWindows ? 6.0 : 10.0;
    final canModifyPermission =
        bind.mainGetBuildinOption(key: kOptionEnablePermChangeInAcceptWindow) !=
            'N';
    return Container(
      width: double.infinity,
      height: isMuMuDeskWindows ? 158 : 160.0,
      margin: EdgeInsets.all(5.0),
      padding: EdgeInsets.all(5.0),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(10.0),
        color: isMuMuDeskWindows
            ? MuMuPalette.surface
            : Theme.of(context).colorScheme.background,
        boxShadow: isMuMuDeskWindows
            ? []
            : [
                BoxShadow(
                  color: Colors.black.withOpacity(0.2),
                  spreadRadius: 1,
                  blurRadius: 1,
                  offset: Offset(0, 1.5),
                ),
              ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Text(
            isMuMuDeskWindows ? '本次访问权限' : translate("Permissions"),
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            textAlign: TextAlign.center,
          ).marginOnly(left: 4.0, bottom: 8.0),
          Expanded(
            child: GridView(
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: crossAxisCount,
                mainAxisExtent: isMuMuDeskWindows ? 52 : null,
                mainAxisSpacing: spacing,
                crossAxisSpacing: spacing,
              ),
              padding: EdgeInsets.symmetric(horizontal: spacing),
              children: client.type_() == ClientType.camera
                  ? [
                      buildPermissionIcon(
                        client.audio,
                        Icons.volume_up_rounded,
                        (enabled) {
                          bind.cmSwitchPermission(
                              connId: client.id,
                              name: "audio",
                              enabled: enabled);
                          setState(() {
                            client.audio = enabled;
                          });
                        },
                        translate('Enable audio'),
                        canModify: canModifyPermission,
                      ),
                      buildPermissionIcon(
                        client.recording,
                        Icons.videocam_rounded,
                        (enabled) {
                          bind.cmSwitchPermission(
                              connId: client.id,
                              name: "recording",
                              enabled: enabled);
                          setState(() {
                            client.recording = enabled;
                          });
                        },
                        translate('Enable recording session'),
                        canModify: canModifyPermission,
                      ),
                    ]
                  : [
                      buildPermissionIcon(
                        client.keyboard,
                        Icons.keyboard,
                        (enabled) {
                          bind.cmSwitchPermission(
                              connId: client.id,
                              name: "keyboard",
                              enabled: enabled);
                          setState(() {
                            client.keyboard = enabled;
                          });
                        },
                        translate('Enable keyboard/mouse'),
                        canModify: canModifyPermission,
                      ),
                      buildPermissionIcon(
                        client.clipboard,
                        Icons.assignment_rounded,
                        (enabled) {
                          bind.cmSwitchPermission(
                              connId: client.id,
                              name: "clipboard",
                              enabled: enabled);
                          setState(() {
                            client.clipboard = enabled;
                          });
                        },
                        translate('Enable clipboard'),
                        canModify: canModifyPermission,
                      ),
                      buildPermissionIcon(
                        client.audio,
                        Icons.volume_up_rounded,
                        (enabled) {
                          bind.cmSwitchPermission(
                              connId: client.id,
                              name: "audio",
                              enabled: enabled);
                          setState(() {
                            client.audio = enabled;
                          });
                        },
                        translate('Enable audio'),
                        canModify: canModifyPermission,
                      ),
                      buildPermissionIcon(
                        client.file,
                        Icons.upload_file_rounded,
                        (enabled) {
                          bind.cmSwitchPermission(
                              connId: client.id,
                              name: "file",
                              enabled: enabled);
                          setState(() {
                            client.file = enabled;
                          });
                        },
                        translate('Enable file copy and paste'),
                        canModify: canModifyPermission,
                      ),
                      buildPermissionIcon(
                        client.restart,
                        Icons.restart_alt_rounded,
                        (enabled) {
                          bind.cmSwitchPermission(
                              connId: client.id,
                              name: "restart",
                              enabled: enabled);
                          setState(() {
                            client.restart = enabled;
                          });
                        },
                        translate('Enable remote restart'),
                        canModify: canModifyPermission,
                      ),
                      buildPermissionIcon(
                        client.recording,
                        Icons.videocam_rounded,
                        (enabled) {
                          bind.cmSwitchPermission(
                              connId: client.id,
                              name: "recording",
                              enabled: enabled);
                          setState(() {
                            client.recording = enabled;
                          });
                        },
                        translate('Enable recording session'),
                        canModify: canModifyPermission,
                      ),
                      // only windows support block input
                      if (isWindows)
                        buildPermissionIcon(
                          client.blockInput,
                          Icons.block,
                          (enabled) {
                            bind.cmSwitchPermission(
                                connId: client.id,
                                name: "block_input",
                                enabled: enabled);
                            setState(() {
                              client.blockInput = enabled;
                            });
                          },
                          translate('Enable blocking user input'),
                          canModify: canModifyPermission,
                        ),
                      if (bind.mainSupportedPrivacyModeImpls() != '[]')
                        buildPermissionIcon(
                          client.privacyMode,
                          Icons.visibility_off,
                          (enabled) {
                            bind.cmSwitchPermission(
                                connId: client.id,
                                name: "privacy_mode",
                                enabled: enabled);
                            setState(() {
                              client.privacyMode = enabled;
                            });
                          },
                          translate('Enable privacy mode'),
                          canModify: canModifyPermission,
                        )
                    ],
            ),
          ),
        ],
      ),
    );
  }
}

const double buttonBottomMargin = 8;

class _CmControlPanel extends StatelessWidget {
  final Client client;

  const _CmControlPanel({Key? key, required this.client}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return client.authorized
        ? client.disconnected
            ? buildDisconnected(context)
            : buildAuthorized(context)
        : buildUnAuthorized(context);
  }

  buildAuthorized(BuildContext context) {
    return Column(
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        Offstage(
          offstage: !client.inVoiceCall,
          child: Row(
            children: [
              Expanded(
                child: buildButton(context,
                    color: MyTheme.accent,
                    onClick: null, onTapDown: (details) async {
                  final devicesInfo =
                      await AudioInput.getDevicesInfo(true, true);
                  List<String> devices = devicesInfo['devices'] as List<String>;
                  if (devices.isEmpty) {
                    msgBox(
                      gFFI.sessionId,
                      'custom-nocancel-info',
                      'Prompt',
                      'no_audio_input_device_tip',
                      '',
                      gFFI.dialogManager,
                    );
                    return;
                  }

                  String currentDevice = devicesInfo['current'] as String;
                  final x = details.globalPosition.dx;
                  final y = details.globalPosition.dy;
                  final position = RelativeRect.fromLTRB(x, y, x, y);
                  showMenu(
                    context: context,
                    position: position,
                    items: devices
                        .map((d) => PopupMenuItem<String>(
                              value: d,
                              height: 18,
                              padding: EdgeInsets.zero,
                              onTap: () => AudioInput.setDevice(d, true, true),
                              child: IgnorePointer(
                                  child: RadioMenuButton(
                                value: d,
                                groupValue: currentDevice,
                                onChanged: (v) {
                                  if (v != null)
                                    AudioInput.setDevice(v, true, true);
                                },
                                child: Container(
                                  child: Text(
                                    d,
                                    overflow: TextOverflow.ellipsis,
                                    maxLines: 1,
                                  ),
                                  constraints: BoxConstraints(
                                      maxWidth:
                                          kConnectionManagerWindowSizeClosedChat
                                                  .width -
                                              80),
                                ),
                              )),
                            ))
                        .toList(),
                  );
                },
                    icon: Icon(
                      Icons.call_rounded,
                      color: Colors.white,
                      size: 14,
                    ),
                    text: "Audio input",
                    textColor: Colors.white),
              ),
              Expanded(
                child: buildButton(
                  context,
                  color: Colors.red,
                  onClick: () => closeVoiceCall(),
                  icon: Icon(
                    Icons.call_end_rounded,
                    color: Colors.white,
                    size: 14,
                  ),
                  text: "Stop voice call",
                  textColor: Colors.white,
                ),
              )
            ],
          ),
        ),
        Offstage(
          offstage: !client.incomingVoiceCall,
          child: Row(
            children: [
              Expanded(
                child: buildButton(context,
                    color: MyTheme.accent,
                    onClick: () => handleVoiceCall(true),
                    icon: Icon(
                      Icons.call_rounded,
                      color: Colors.white,
                      size: 14,
                    ),
                    text: "Accept",
                    textColor: Colors.white),
              ),
              Expanded(
                child: buildButton(
                  context,
                  color: Colors.red,
                  onClick: () => handleVoiceCall(false),
                  icon: Icon(
                    Icons.phone_disabled_rounded,
                    color: Colors.white,
                    size: 14,
                  ),
                  text: "Dismiss",
                  textColor: Colors.white,
                ),
              )
            ],
          ),
        ),
        Offstage(
          offstage: !client.fromSwitch,
          child: buildButton(context,
              color: Colors.purple,
              onClick: () => handleSwitchBack(context),
              icon: Icon(Icons.reply, color: Colors.white),
              text: "Switch Sides",
              textColor: Colors.white),
        ),
        Row(
          children: [
            Expanded(
              child: buildButton(context,
                  color: Colors.redAccent,
                  onClick: handleDisconnect,
                  text: 'Disconnect',
                  icon: Icon(
                    Icons.link_off_rounded,
                    color: Colors.white,
                    size: 14,
                  ),
                  textColor: Colors.white),
            ),
          ],
        )
      ],
    ).marginOnly(bottom: buttonBottomMargin);
  }

  buildDisconnected(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Expanded(
            child: buildButton(context,
                color: MyTheme.accent,
                onClick: handleClose,
                text: 'Close',
                textColor: Colors.white)),
      ],
    ).marginOnly(bottom: buttonBottomMargin);
  }

  buildUnAuthorized(BuildContext context) {
    final model = Provider.of<ServerModel>(context);
    final showAccept = model.approveMode != 'password';
    return Column(
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (showAccept)
              Expanded(
                child: Column(
                  children: [
                    buildButton(
                      context,
                      color: MyTheme.accent,
                      onClick: () {
                        handleAccept(context);
                        if (!isMuMuDeskWindows ||
                            client.type_() != ClientType.remote) {
                          windowManager.minimize();
                        }
                      },
                      text: 'Accept',
                      textColor: Colors.white,
                    ),
                  ],
                ),
              ),
            Expanded(
              child: buildButton(
                context,
                color: Colors.transparent,
                border: Border.all(color: Colors.grey),
                onClick: handleDisconnect,
                text: 'Cancel',
                textColor: null,
              ),
            ),
          ],
        ),
      ],
    ).marginOnly(bottom: buttonBottomMargin);
  }

  Widget buildButton(BuildContext context,
      {required Color? color,
      GestureTapCallback? onClick,
      Widget? icon,
      BoxBorder? border,
      required String text,
      required Color? textColor,
      String? tooltip,
      GestureTapDownCallback? onTapDown}) {
    assert(!(onClick == null && onTapDown == null));
    Widget textWidget;
    if (icon != null) {
      textWidget = Text(
        translate(text),
        style: TextStyle(color: textColor),
        textAlign: TextAlign.center,
      );
    } else {
      textWidget = Expanded(
        child: Text(
          translate(text),
          style: TextStyle(color: textColor),
          textAlign: TextAlign.center,
        ),
      );
    }
    if (isMuMuDeskWindows) {
      if (text == 'Accept') color = MuMuPalette.teal;
    }
    final borderRadius = BorderRadius.circular(isMuMuDeskWindows ? 13 : 10);
    final btn = Container(
      height: isMuMuDeskWindows ? 32 : 28,
      decoration: BoxDecoration(
          color: color, borderRadius: borderRadius, border: border),
      child: InkWell(
        borderRadius: borderRadius,
        onTap: () {
          if (onClick == null) return;
          checkClickTime(client.id, onClick);
        },
        onTapDown: (details) {
          if (onTapDown == null) return;
          checkClickTime(client.id, () {
            onTapDown.call(details);
          });
        },
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Offstage(offstage: icon == null, child: icon).marginOnly(right: 5),
            textWidget,
          ],
        ),
      ),
    );
    return (tooltip != null
            ? Tooltip(
                message: translate(tooltip),
                child: btn,
              )
            : btn)
        .marginAll(4);
  }

  void handleDisconnect() {
    bind.cmCloseConnection(connId: client.id);
  }

  void handleAccept(BuildContext context) {
    final model = Provider.of<ServerModel>(context, listen: false);
    model.sendLoginResponse(client, true);
  }

  void handleClose() async {
    await bind.cmRemoveDisconnectedConnection(connId: client.id);
    if (await bind.cmGetClientsLength() == 0) {
      windowManager.close();
    }
  }

  void handleSwitchBack(BuildContext context) {
    bind.cmSwitchBack(connId: client.id);
  }

  void handleVoiceCall(bool accept) {
    bind.cmHandleIncomingVoiceCall(id: client.id, accept: accept);
  }

  void closeVoiceCall() {
    bind.cmCloseVoiceCall(id: client.id);
  }
}

void checkClickTime(int id, Function() callback) async {
  if (allowRemoteCMModification()) {
    callback();
    return;
  }
  var clickCallbackTime = DateTime.now().millisecondsSinceEpoch;
  await bind.cmCheckClickTime(connId: id);
  Timer(const Duration(milliseconds: 120), () async {
    var d = clickCallbackTime - await bind.cmGetClickTime();
    if (d > 120) callback();
  });
}

bool allowRemoteCMModification() {
  return option2bool(kOptionAllowRemoteCmModification,
      bind.mainGetLocalOption(key: kOptionAllowRemoteCmModification));
}

class _FileTransferLogPage extends StatefulWidget {
  _FileTransferLogPage({Key? key}) : super(key: key);

  @override
  State<_FileTransferLogPage> createState() => __FileTransferLogPageState();
}

class __FileTransferLogPageState extends State<_FileTransferLogPage> {
  @override
  Widget build(BuildContext context) {
    return statusList();
  }

  Widget generateCard(Widget child) {
    return Container(
      decoration: BoxDecoration(
        color: Theme.of(context).cardColor,
        borderRadius: BorderRadius.all(
          Radius.circular(15.0),
        ),
      ),
      child: child,
    );
  }

  iconLabel(CmFileLog item) {
    switch (item.action) {
      case CmFileAction.none:
        return Container();
      case CmFileAction.localToRemote:
      case CmFileAction.remoteToLocal:
        return Column(
          children: [
            Transform.rotate(
              angle: item.action == CmFileAction.remoteToLocal ? 0 : pi,
              child: SvgPicture.asset(
                "assets/arrow.svg",
                colorFilter: svgColor(Theme.of(context).tabBarTheme.labelColor),
              ),
            ),
            Text(item.action == CmFileAction.remoteToLocal
                ? translate('Send')
                : translate('Receive'))
          ],
        );
      case CmFileAction.remove:
        return Column(
          children: [
            Icon(
              Icons.delete,
              color: Theme.of(context).tabBarTheme.labelColor,
            ),
            Text(translate('Delete'))
          ],
        );
      case CmFileAction.createDir:
        return Column(
          children: [
            Icon(
              Icons.create_new_folder,
              color: Theme.of(context).tabBarTheme.labelColor,
            ),
            Text(translate('Create Folder'))
          ],
        );
      case CmFileAction.rename:
        return Column(
          children: [
            Icon(
              Icons.drive_file_move_outlined,
              color: Theme.of(context).tabBarTheme.labelColor,
            ),
            Text(translate('Rename'))
          ],
        );
    }
  }

  Widget statusList() {
    return PreferredSize(
      preferredSize: const Size(200, double.infinity),
      child: Container(
          padding: const EdgeInsets.all(12.0),
          child: Obx(
            () {
              final jobTable = gFFI.cmFileModel.currentJobTable;
              statusListView(List<CmFileLog> jobs) => ListView.builder(
                    controller: ScrollController(),
                    itemBuilder: (BuildContext context, int index) {
                      final item = jobs[index];
                      final active = item.state == JobState.inProgress;
                      final status = active && item.percent == 1
                          ? translate("Waiting")
                          : item.display();
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 5),
                        child: generateCard(
                          Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.center,
                                children: [
                                  SizedBox(
                                    width: 50,
                                    child: iconLabel(item),
                                  ).paddingOnly(left: 15),
                                  const SizedBox(
                                    width: 16.0,
                                  ),
                                  Expanded(
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          item.fileName,
                                        ).paddingSymmetric(vertical: 10),
                                        if (item.totalSize > 0 ||
                                            (item.isTransfer() &&
                                                item.state.isTerminal))
                                          Text(
                                            '${readableFileSize(item.finishedSize.toDouble())} / ${readableFileSize(item.totalSize.toDouble())}',
                                            style: TextStyle(
                                              fontSize: 12,
                                              color: MyTheme.darkGray,
                                            ),
                                          ),
                                        if (item.isTransfer() &&
                                            active &&
                                            item.totalSize > 0 &&
                                            item.percent < 1)
                                          Text(
                                            '${translate("Speed")} ${readableFileSize(item.speed)}/s',
                                            style: TextStyle(
                                              fontSize: 12,
                                              color: MyTheme.darkGray,
                                            ),
                                          )
                                        else if (item.isTransfer())
                                          Tooltip(
                                            message: status,
                                            child: Text(
                                              status,
                                              maxLines: 5,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 12,
                                                color:
                                                    item.state == JobState.error
                                                        ? Theme.of(context)
                                                            .colorScheme
                                                            .error
                                                        : MyTheme.darkGray,
                                              ),
                                            ),
                                          ),
                                        if (item.totalSize > 0)
                                          Offstage(
                                            offstage: item.state !=
                                                JobState.inProgress,
                                            child: LinearPercentIndicator(
                                              padding:
                                                  EdgeInsets.only(right: 15),
                                              animateFromLastPercent: true,
                                              center: Text(
                                                '${(item.percent * 100).floor()}%',
                                              ),
                                              barRadius: Radius.circular(15),
                                              percent: item.percent,
                                              progressColor: MyTheme.accent,
                                              backgroundColor:
                                                  Theme.of(context).hoverColor,
                                              lineHeight:
                                                  kDesktopFileTransferRowHeight,
                                            ).paddingSymmetric(vertical: 15),
                                          ),
                                      ],
                                    ),
                                  ),
                                  Row(
                                    mainAxisAlignment: MainAxisAlignment.end,
                                    children: [],
                                  ),
                                ],
                              ),
                            ],
                          ).paddingSymmetric(vertical: 10),
                        ),
                      );
                    },
                    itemCount: jobTable.length,
                  );

              return jobTable.isEmpty
                  ? generateCard(
                      Center(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            SvgPicture.asset(
                              "assets/transfer.svg",
                              colorFilter: svgColor(
                                  Theme.of(context).tabBarTheme.labelColor),
                              height: 40,
                            ).paddingOnly(bottom: 10),
                            Text(
                              translate("No transfers in progress"),
                              textAlign: TextAlign.center,
                              textScaler: TextScaler.linear(1.20),
                              style: TextStyle(
                                  color:
                                      Theme.of(context).tabBarTheme.labelColor),
                            ),
                          ],
                        ),
                      ),
                    )
                  : statusListView(jobTable);
            },
          )),
    );
  }
}
