import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/consts.dart'
    show kOptionAllowWebSocket, kOptionForceAlwaysRelay;
import 'package:flutter_hbb/models/model.dart' show FFI;
import 'package:flutter_hbb/models/platform_model.dart';

import 'mumudesk_theme.dart';

String muMuRouteSummary({
  required bool? direct,
  required String transport,
  required bool forced,
}) {
  if (direct == null) return '等待连接结果';
  final kind = direct ? '直连' : '中转';
  final protocol = const {'TCP', 'UDP', 'IPv6', 'WebRTC'}.contains(transport)
      ? ' · $transport'
      : '';
  final next = forced ? '强制中转' : '优先直连';
  return '当前$kind$protocol · 偏好$next';
}

/// Reads the local peer preference when the menu opens, not the cloud record.
class MuMuRelaySwitch extends PopupMenuEntry<String> {
  final String id;
  final FFI? session;

  MuMuRelaySwitch(this.id, {this.session}) : super(key: ValueKey(id));

  @override
  double get height => 64;

  @override
  bool represents(String? value) => false;

  @override
  State<MuMuRelaySwitch> createState() => _MuMuRelaySwitchState();
}

class _MuMuRelaySwitchState extends State<MuMuRelaySwitch> {
  static const _key = kOptionForceAlwaysRelay;
  bool? _active;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _update();
  }

  Future<void> _update([bool? value]) async {
    if (_busy) return;
    final id = widget.id;
    final session = widget.session;
    setState(() => _busy = true);
    if (value != null && session != null) {
      // The submenu can unmount while the session's confirmation is open.
      Actions.maybeInvoke(context, const DismissIntent());
      var confirmed = false;
      try {
        confirmed = await _confirmReconnect(session, value);
      } catch (_) {
        // The session overlay may have closed together with its window.
        if (!session.closed) showToast('无法显示确认窗口，当前连接保持不变');
      }
      if (!confirmed || session.closed) {
        if (mounted) setState(() => _busy = false);
        return;
      }
    }
    bool? saved;
    try {
      // A missing key must not undo an explicit /r retry before login.
      // Use an explicit N to turn off the preference on the next round.
      final requested = value == null ? null : (value ? 'Y' : 'N');
      if (requested != null) {
        await bind.mainSetPeerOption(id: id, key: _key, value: requested);
      }
      // An unset preference defaults to off, but cannot confirm a saved N.
      final raw = await bind.mainGetPeerOption(id: id, key: _key);
      if (requested == null
          ? raw.isEmpty || raw == 'Y' || raw == 'N'
          : raw == requested) {
        saved = option2bool(_key, raw);
      }
    } catch (_) {
      // Offer a fresh read instead of guessing the device's current policy.
    }
    if (session != null && value != null && !session.closed) {
      if (saved == null) {
        showToast('无法确认中转设置，当前连接保持不变');
      } else {
        try {
          final started = session.ffiModel.reconnect(
              session.dialogManager, session.sessionId, saved,
              requireRelayPreference: true);
          if (!started) showToast('连接状态已变化，本次未重复重连。偏好将在下次连接时使用');
        } catch (_) {
          showToast('无法确认重连状态，请查看当前会话');
        }
      }
    }
    if (!mounted) return;
    setState(() {
      _active = saved;
      _busy = false;
    });
  }

  Future<bool> _confirmReconnect(FFI session, bool relay) async {
    var note = '';
    if (isWindows && !relay) {
      if (await bind.mainGetProxyStatus()) {
        note = '当前配置了代理，关闭设备强制中转后仍会使用中转。';
      } else if (mainGetBoolOptionSync(kOptionAllowWebSocket)) {
        note = 'WebSocket 已启用，常规打洞不可用。实际通道取决于 WebRTC 或中转。';
      }
    }
    if (session.closed) return false;
    final result = await session.dialogManager.show<bool>(
      (_, close, __) => AlertDialog(
        scrollable: true,
        title: Row(children: [
          const Icon(Icons.alt_route_rounded,
              color: MuMuPalette.teal, size: 22),
          const SizedBox(width: 10),
          Text('切换转发通道',
              style: muMuText(fontSize: 18, fontWeight: FontWeight.w700)),
        ]),
        content: SizedBox(
          width: 328,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                relay
                    ? '开启强制中转后，这台设备将通过中转连接。'
                    : note.isNotEmpty
                        ? note
                        : '关闭强制中转后，将优先尝试打洞直连，失败时自动使用中转。',
                style: muMuText(fontSize: 14, height: 1.5),
              ),
              const SizedBox(height: 10),
              Text('远控会短暂断开并自动重连，可能需要重新验证。',
                  style: muMuText(
                      fontSize: 12, color: MuMuPalette.inkMuted, height: 1.5)),
            ],
          ),
        ),
        actionsPadding: const EdgeInsets.fromLTRB(20, 0, 20, 18),
        actions: [
          OutlinedButton(
              onPressed: () => close(false), child: const Text('取消')),
          ElevatedButton(
              onPressed: () => close(true), child: const Text('切换并重连')),
        ],
      ),
      backDismiss: true,
    );
    return result == true;
  }

  @override
  Widget build(BuildContext context) {
    final active = _active;
    if (!_busy && active == null) {
      return TextButton.icon(
        onPressed: () => _update(),
        icon: const Icon(Icons.refresh_rounded, size: 17),
        label: const Text('强制中转设置异常，重新读取'),
      );
    }
    final locked = isOptionFixed(_key);
    final model = widget.session?.ffiModel;
    return MergeSemantics(
      child: InkWell(
        onTap:
            _busy || locked || active == null ? null : () => _update(!active),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 12, 9),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(children: [
                Icon(Icons.alt_route_rounded,
                    size: 17,
                    color: active == true ? MuMuPalette.teal : MuMuPalette.ink),
                const SizedBox(width: 9),
                Text('强制中转',
                    style: muMuText(fontSize: 13, fontWeight: FontWeight.w600)),
                const Spacer(),
                if (_busy || active == null)
                  const SizedBox(
                      width: 58,
                      height: 36,
                      child: Center(
                        child: SizedBox.square(
                            dimension: 16,
                            child: CircularProgressIndicator(strokeWidth: 2)),
                      ))
                else
                  Switch(
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    value: active,
                    onChanged: locked ? null : _update,
                  ),
              ]),
              Padding(
                padding: const EdgeInsets.only(left: 26),
                child: ListenableBuilder(
                  listenable: model ?? const AlwaysStoppedAnimation(null),
                  builder: (context, _) => Text(
                    locked
                        ? '管理员已锁定'
                        : model != null && active != null
                            ? muMuRouteSummary(
                                direct: model.direct,
                                transport: model.cachedPeerData.streamType,
                                forced: active)
                            : active == null
                                ? '正在读取设备偏好'
                                : active
                                    ? '下次连接使用中转'
                                    : '优先打洞，失败后自动中转',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: muMuText(fontSize: 11, color: MuMuPalette.inkMuted),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
