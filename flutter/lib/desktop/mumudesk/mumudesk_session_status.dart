import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart' show showToast;
import 'package:flutter_hbb/models/model.dart' show FFI;

import 'mumudesk_game_mode.dart';
import 'mumudesk_theme.dart';

String muMuRouteText(bool? direct, String detail, {bool compact = false}) {
  if (direct == null) return '连接中';
  if (direct) {
    return switch (detail) {
      'lan' => '局域网直连',
      'ip' => '指定地址直连',
      'punch' => '打洞直连',
      _ => '直连',
    };
  }
  if (detail == 'turn') return 'WebRTC 中转 · TURN';
  final fields = detail.split('|');
  if (fields.length < 2 || fields.length > 3 || fields[1].isEmpty) {
    return '中转 · 节点未回报';
  }
  final endpoint = fields[1];
  final revision = fields.length == 3 ? int.tryParse(fields[2]) : null;
  final label = switch (fields.first) {
    'qclaw' => '腾讯 QClaw',
    'shanghai' => '华为上海',
    'shared' => '共享节点',
    String name when name.startsWith('official:') =>
      '官方中转 · ${name.substring(9)}',
    String name when name.startsWith('contributor:') =>
      '贡献节点 · ${name.substring(12)}',
    _ => '',
  };
  if (fields.first.startsWith('official:') ||
      fields.first.startsWith('contributor:')) {
    if (compact) return label;
    final source = revision == null ? '目录版本未回报' : '目录 v$revision';
    return '$label  $endpoint · $source';
  }
  if (label.isEmpty) return '中转 · 节点待核实 · $endpoint';
  return compact ? '中转 · $label' : '中转 · $label  $endpoint';
}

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
    final connected = !ffi.closed && data.issue == null && model.direct != null;
    final transport = model.cachedPeerData.streamType;
    final hint = quality.sessionHint;
    final screen = model.pi.tryGetDisplayIfNotAllDisplay();
    final route = muMuRouteText(model.direct, model.cachedPeerData.muMuRoute);
    return {
      '连接方式': !connected
          ? _pendingRoute()
          : transport.isEmpty || transport == 'Relay'
              ? route
              : '$route · $transport',
      if (hint != null) '当前状态': hint,
      ...quality.sessionSamples,
      if (connected && data.peerReady && screen != null &&
          screen.width > 0 && screen.height > 0)
        '屏幕分辨率': '${screen.width} × ${screen.height}',
      '传输保护': !connected || model.secure == null
          ? ffi.closed || data.issue != null ? '无活动连接' : '待确认'
          : model.secure == true
              ? '端到端加密'
              : '未加密',
    };
  }

  String _pendingRoute() {
    if (ffi.closed) return '会话已结束';
    if (ffi.qualityMonitorModel.data.issue != null) return '连接失败';
    return '连接中';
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
                  width: 378,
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
                          const MuMuCat(size: 44, paws: true),
                          const SizedBox(width: 10),
                          Expanded(child: Text('连接信息',
                            style: muMuText(fontSize: 18, fontWeight: FontWeight.w800))),
                          IconButton(
                            tooltip: '关闭', icon: const Icon(Icons.close_rounded),
                            onPressed: () => Navigator.pop(dialog)),
                        ]),
                        const SizedBox(height: 12),
                        Container(
                          decoration: BoxDecoration(color: MuMuPalette.cream,
                              borderRadius: BorderRadius.circular(16)),
                          padding: const EdgeInsets.all(14),
                          child: Row(children: [
                            const Icon(Icons.route_rounded, color: MuMuPalette.teal),
                            const SizedBox(width: 12),
                            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Text(info['连接方式']!,style: muMuText(fontSize: 14,
                                fontWeight: FontWeight.w700, color: MuMuPalette.forestDeep)),
                              const SizedBox(height: 4),
                              Text(info['传输保护']!,style: muMuText(fontSize: 12,
                                  color: ffi.ffiModel.secure == true
                                      ? MuMuPalette.inkMuted : MuMuPalette.amber)),
                            ])),
                          ]),
                        ),
                        const SizedBox(height: 10),
                        for (final row in info.entries)
                          if (row.key != '传输保护' && row.key != '连接方式')
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 8,horizontal: 4),
                              child: Row(children: [
                                Text(row.key,style: muMuText(fontSize: 13, color: MuMuPalette.inkMuted)),
                                const SizedBox(width: 12),
                                Expanded(child: Text(row.value,textAlign: TextAlign.end,
                                    style: muMuText(fontWeight: FontWeight.w700))),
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
                                    ffi.qualityMonitorModel.data.issue == null &&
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
                      [if (ffi.closed || ffi.qualityMonitorModel.data.issue != null)
                          _pendingRoute()
                        else
                          muMuRouteText(ffi.ffiModel.direct,
                              ffi.ffiModel.cachedPeerData.muMuRoute, compact: true),
                        fields['解码帧率'], fields['网络延迟']]
                          .whereType<String>()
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
