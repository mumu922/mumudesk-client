import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/common/widgets/chat_page.dart';
import 'package:flutter_hbb/desktop/mumudesk/mumudesk_theme.dart';
import 'package:flutter_hbb/models/chat_model.dart';
import 'package:flutter_hbb/models/model.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:get/get.dart';

/// Chat is a separate native window so it never covers the remote canvas.
/// The window attaches to the existing authenticated session instead of
/// creating a second connection.
class DesktopChatScreen extends StatefulWidget {
  final Map<String, dynamic> params;

  const DesktopChatScreen({super.key, required this.params});

  @override
  State<DesktopChatScreen> createState() => _DesktopChatScreenState();
}

class _DesktopChatScreenState extends State<DesktopChatScreen> {
  late final FFI _ffi;

  @override
  void initState() {
    super.initState();
    final rawDisplays = widget.params['displays'];
    final displays = rawDisplays is List
        ? rawDisplays.whereType<num>().map((v) => v.toInt()).toList()
        : <int>[0];
    final display = (widget.params['display'] as num?)?.toInt() ?? 0;
    _ffi = FFI(SessionID(widget.params['session_id'] as String));
    _ffi.start(
      widget.params['id'] as String,
      tabWindowId: (widget.params['tab_window_id'] as num?)?.toInt(),
      display: display,
      displays: displays.isEmpty ? <int>[0] : displays,
    );
    _ffi.chatModel.changeCurrentKey(
        MessageKey(widget.params['id'] as String, ChatModel.clientModeID));
    if (widget.params['voice'] == true) {
      bind.sessionRequestVoiceCall(sessionId: _ffi.sessionId);
    }
  }

  @override
  void dispose() {
    // The remote window owns the connection. This window only releases its
    // session view and must never disconnect the active desktop session.
    _ffi.close(closeSession: false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final child = Scaffold(
      backgroundColor: MuMuPalette.cream,
      appBar: AppBar(
        title: const Text('聊天'),
        leading: const Icon(Icons.chat_bubble_rounded),
      ),
      body: widget.params['voice'] == true
          ? _VoiceCallWindow(model: _ffi.chatModel, sessionId: _ffi.sessionId)
          : ChatPage(chatModel: _ffi.chatModel),
    );
    return MuMuPageSurface(
      title: '聊天',
      subtitle: '与对方交换文字消息',
      icon: Icons.chat_bubble_rounded,
      child: child,
    );
  }
}

class _VoiceCallWindow extends StatefulWidget {
  final ChatModel model;
  final SessionID sessionId;

  const _VoiceCallWindow({required this.model, required this.sessionId});

  @override
  State<_VoiceCallWindow> createState() => _VoiceCallWindowState();
}

class _VoiceCallWindowState extends State<_VoiceCallWindow> {
  final _started = DateTime.now();
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final status = widget.model.voiceCallStatus.value;
      final elapsed = DateTime.now().difference(_started);
      final label = switch (status) {
        VoiceCallStatus.connected => '通话中',
        VoiceCallStatus.waitingForResponse => '等待对方接听',
        VoiceCallStatus.incoming => '来电等待接听',
        VoiceCallStatus.notStarted => '未接通',
      };
      return Center(
        child: Container(
          width: 330,
          padding: const EdgeInsets.all(22),
          decoration: BoxDecoration(
            color: MuMuPalette.surface,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: MuMuPalette.border),
          ),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.call_rounded, size: 38, color: MuMuPalette.teal),
            const SizedBox(height: 10),
            Text(label,
                style: muMuText(fontSize: 18, fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            Text(
                '${elapsed.inMinutes.toString().padLeft(2, '0')}:${(elapsed.inSeconds % 60).toString().padLeft(2, '0')}',
                style: muMuText(fontSize: 13, color: MuMuPalette.inkMuted)),
            const SizedBox(height: 18),
            Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              IconButton(
                tooltip: '静音',
                onPressed: () {},
                icon: const Icon(Icons.mic_off_rounded),
              ),
              const SizedBox(width: 14),
              FilledButton.tonalIcon(
                onPressed: () =>
                    bind.sessionCloseVoiceCall(sessionId: widget.sessionId),
                icon: const Icon(Icons.call_end_rounded),
                label: const Text('挂断'),
              ),
            ]),
          ]),
        ),
      );
    });
  }
}
