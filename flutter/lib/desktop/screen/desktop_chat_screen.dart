import 'dart:async';
import 'dart:convert';

import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:flutter/material.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/desktop/mumudesk/mumudesk_theme.dart';

/// Detached chat/voice UI. It never creates an FFI session. All commands are
/// forwarded to the owning remote tab, so closing this OS window cannot tear
/// down the desktop connection.
class DesktopChatScreen extends StatefulWidget {
  final Map<String, dynamic> params;
  const DesktopChatScreen({super.key, required this.params});

  @override
  State<DesktopChatScreen> createState() => _DesktopChatScreenState();
}

class _DetachedMessage {
  final String text;
  final bool mine;
  _DetachedMessage(this.text, this.mine);
}

class _DesktopChatScreenState extends State<DesktopChatScreen>
    with MultiWindowListener {
  late final int _ownerWindowId;
  late final String _peerId;
  late final bool _voice;
  final _input = TextEditingController();
  final _messages = <_DetachedMessage>[];
  Timer? _poll;
  bool _muted = false;
  DateTime _started = DateTime.now();

  @override
  void initState() {
    super.initState();
    DesktopMultiWindow.addListener(this);
    _ownerWindowId = (widget.params['tab_window_id'] as num?)?.toInt() ?? 0;
    _peerId = widget.params['id'] as String? ?? '';
    _voice = widget.params['voice'] == true;
    if (_voice) {
      _invoke(kWindowEventDetachedVoiceRequest);
      _poll = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() {});
      });
    } else {
      _refresh();
      _poll = Timer.periodic(const Duration(milliseconds: 700), (_) => _refresh());
    }
  }

  Future<dynamic> _invoke(String method, [Map<String, dynamic>? extra]) {
    return DesktopMultiWindow.invokeMethod(
      _ownerWindowId,
      method,
      jsonEncode({'id': _peerId, ...?extra}),
    );
  }

  Future<void> _refresh() async {
    if (!mounted) return;
    try {
      final raw = await _invoke(kWindowEventDetachedChatSnapshot);
      final data = jsonDecode(raw as String) as Map<String, dynamic>;
      final next = (data['messages'] as List<dynamic>? ?? const [])
          .map((item) {
            final value = item as Map<String, dynamic>;
            return _DetachedMessage(value['text'] as String? ?? '', value['mine'] == true);
          })
          .toList();
      if (mounted) {
        setState(() {
          _messages
            ..clear()
            ..addAll(next);
        });
      }
    } catch (_) {
      // The owner tab may be closing. The detached window remains closable.
    }
  }

  @override
  void dispose() {
    DesktopMultiWindow.removeListener(this);
    _poll?.cancel();
    _input.dispose();
    if (_voice) _invoke(kWindowEventDetachedVoiceClose);
    super.dispose();
  }

  @override
  void onWindowClose() {
    if (_voice) {
      unawaited(_invoke(kWindowEventDetachedVoiceClose));
    }
    final windowId = (widget.params['windowId'] as num?)?.toInt();
    if (windowId == null) return;
    final controller = WindowController.fromWindowId(windowId);
    unawaited(controller.setPreventClose(false).then((_) => controller.close()));
  }

  void _send() {
    final text = _input.text.trim();
    if (text.isEmpty) return;
    _input.clear();
    _invoke(kWindowEventDetachedChatSend, {'text': text});
  }

  @override
  Widget build(BuildContext context) {
    return MuMuPageSurface(
      title: _voice ? '语音通话' : '聊天',
      subtitle: _voice ? '独立通话窗口' : '与对方交换文字消息',
      icon: _voice ? Icons.call_rounded : Icons.chat_bubble_rounded,
      child: _voice ? _voiceBody() : _chatBody(),
    );
  }

  Widget _chatBody() => Padding(
        padding: const EdgeInsets.all(12),
        child: Column(children: [
          Expanded(
            child: ListView.builder(
              itemCount: _messages.length,
              itemBuilder: (_, index) {
                final message = _messages[index];
                return Align(
                  alignment: message.mine ? Alignment.centerRight : Alignment.centerLeft,
                  child: Container(
                    margin: const EdgeInsets.symmetric(vertical: 3),
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                    decoration: BoxDecoration(
                      color: message.mine ? MuMuPalette.forest : MuMuPalette.surfaceMuted,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(message.text,
                        style: muMuText(color: message.mine ? Colors.white : MuMuPalette.ink)),
                  ),
                );
              },
            ),
          ),
          Row(children: [
            Expanded(
              child: TextField(
                controller: _input,
                minLines: 1,
                maxLines: 3,
                onSubmitted: (_) => _send(),
                decoration: const InputDecoration(hintText: '写一条消息…'),
              ),
            ),
            IconButton(onPressed: _send, icon: const Icon(Icons.send_rounded)),
          ]),
        ]),
      );

  Widget _voiceBody() {
    return StatefulBuilder(builder: (context, setState) {
      final elapsed = DateTime.now().difference(_started);
      return Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.call_rounded, size: 42, color: MuMuPalette.teal),
          const SizedBox(height: 10),
          Text('通话中 · ${elapsed.inMinutes.toString().padLeft(2, '0')}:${(elapsed.inSeconds % 60).toString().padLeft(2, '0')}'),
          const SizedBox(height: 18),
          Row(mainAxisSize: MainAxisSize.min, children: [
            IconButton(
              tooltip: _muted ? '取消静音' : '静音',
              onPressed: () {
                setState(() => _muted = !_muted);
                _invoke(kWindowEventDetachedVoiceToggleMute, {'muted': !_muted});
              },
              icon: Icon(_muted ? Icons.mic_off_rounded : Icons.mic_rounded),
            ),
            const SizedBox(width: 12),
            FilledButton.tonalIcon(
              onPressed: () => _invoke(kWindowEventDetachedVoiceClose),
              icon: const Icon(Icons.call_end_rounded),
              label: const Text('挂断'),
            ),
          ]),
        ]),
      );
    });
  }
}
