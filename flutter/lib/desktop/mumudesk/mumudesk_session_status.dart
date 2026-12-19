import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart' show showToast;
import 'package:flutter_hbb/models/model.dart' show FFI;
import 'package:flutter_hbb/models/platform_model.dart' show bind;

import 'mumudesk_game_mode.dart';
import 'mumudesk_theme.dart';

class MuMuSessionStatus extends StatelessWidget {
  final FFI ffi;
  final bool compact;
  final bool displaySettings;

  const MuMuSessionStatus(
      {super.key,
      required this.ffi,
      required this.compact,
      required this.displaySettings});

  Map<String, String> _details() {
    final model = ffi.ffiModel;
    final quality = ffi.qualityMonitorModel;
    final data = quality.data;
    final connected = !ffi.closed && model.direct != null;
    final transport = model.cachedPeerData.streamType;
    final fps = connected ? quality.currentDecodedFps : null;
    final screen = model.pi.tryGetDisplayIfNotAllDisplay();
    final relayEndpoint = model.direct == false
        ? bind.mainGetCommonSync(key: 'mumudesk-relay-endpoint').trim()
        : '';
    final route = model.direct == true
        ? '直连'
        : relayEndpoint.isEmpty
            ? '中转 · 节点待回报'
            : '中转 · $relayEndpoint';
    return {
      '连接方式': !connected
          ? '连接中'
          : transport.isEmpty || transport == 'Relay'
              ? route
              : '$route · $transport',
      '网络延迟': fps == null || data.delay == null ? '—' : '${data.delay} ms',
      '解码帧率': fps == null ? '—' : '$fps FPS',
      '接收速率': fps == null ? '—' : data.speed ?? '—',
      '屏幕分辨率': screen == null ||
              !connected ||
              screen.width <= 0 ||
              screen.height <= 0
          ? '—'
          : '${screen.width} × ${screen.height}',
      '编码格式': fps == null ? '—' : data.codecFormat ?? '—',
      '色度采样': fps == null ? '—' : data.chroma ?? '—',
      '传输保护': !connected || model.secure == null
          ? '待确认'
          : model.secure == true
              ? '端到端加密'
              : '未加密',
    };
  }

  @override
  Widget build(BuildContext context) {
    final changes = Listenable.merge([ffi.ffiModel, ffi.qualityMonitorModel]);
    return AnimatedBuilder(
      animation: changes,
      builder: (context, _) {
        final fields = _details();
        return TextButton(
          style: TextButton.styleFrom(
              minimumSize: const Size(34, 32),
              padding: const EdgeInsets.symmetric(horizontal: 7)),
          onPressed: () => showDialog<void>(
            context: context,
            builder: (dialog) => Dialog(
              alignment: Alignment.topRight,
              insetPadding: const EdgeInsets.fromLTRB(12, 48, 12, 12),
              child: SizedBox(
                  width: 340,
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(20, 12, 14, 18),
                    child: AnimatedBuilder(
                        animation: changes,
                        builder: (_, __) {
                          final info = _details();
                          return Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Row(children: [
                                  Expanded(
                                      child: Text('连接信息',
                                          style: muMuText(
                                              fontSize: 16,
                                              fontWeight: FontWeight.w700))),
                                  IconButton(
                                      tooltip: '关闭',
                                      icon: const Icon(Icons.close_rounded),
                                      onPressed: () => Navigator.pop(dialog)),
                                ]),
                                for (final row in info.entries)
                                  Padding(
                                      padding: const EdgeInsets.symmetric(
                                          vertical: 6),
                                      child: Row(children: [
                                        Text(row.key),
                                        const SizedBox(width: 12),
                                        Expanded(
                                            child: Text(row.value,
                                                textAlign: TextAlign.end,
                                                style: const TextStyle(
                                                    fontWeight:
                                                        FontWeight.w600))),
                                      ])),
                                const SizedBox(height: 12),
                                OutlinedButton.icon(
                                    icon: const Icon(Icons.copy_rounded,
                                        size: 16),
                                    label: const Text('复制连接信息'),
                                    onPressed: () async {
                                      try {
                                        await Clipboard.setData(ClipboardData(
                                            text: info.entries
                                                .map((e) =>
                                                    '${e.key}  ${e.value}')
                                                .join('\n')));
                                        showToast('连接信息已复制');
                                      } catch (_) {
                                        showToast('无法写入剪贴板');
                                      }
                                    }),
                                if (displaySettings &&
                                    !ffi.closed &&
                                    ffi.ffiModel.direct != null)
                                  TextButton.icon(
                                      icon: const Icon(Icons.tune_rounded,
                                          size: 17),
                                      label: const Text('画质、帧率与游戏模式'),
                                      onPressed: () {
                                        Navigator.pop(dialog);
                                        showDialog<void>(
                                            context: context,
                                            builder: (_) => MuMuGameModePanel(
                                                id: ffi.id, ffi: ffi));
                                      }),
                              ]);
                        }),
                  )),
            ),
          ),
          child: Tooltip(
              message: '连接信息',
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(
                    ffi.ffiModel.secure == true
                        ? Icons.network_check_rounded
                        : Icons.shield_outlined,
                    size: 18),
                if (!compact) ...[
                  const SizedBox(width: 5),
                  Text(
                      [fields['连接方式']!, fields['解码帧率']!, fields['网络延迟']!]
                          .where((item) => item != '—')
                          .join('  '),
                      style:
                          muMuText(fontSize: 11, fontWeight: FontWeight.w600)),
                ],
              ])),
        );
      },
    );
  }
}
