import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart' show showToast;
import 'package:flutter_hbb/models/platform_model.dart';
import '../../models/mumudesk_directory.dart';
import 'mumudesk_theme.dart';

class MuMuDirectoryCard extends StatefulWidget {
  final MuMuDirectory model;
  const MuMuDirectoryCard(this.model, {super.key});

  @override
  State<MuMuDirectoryCard> createState() => _MuMuDirectoryCardState();
}

class _MuMuDirectoryCardState extends State<MuMuDirectoryCard> {
  Timer? _timer;
  static const _preferenceKey = 'mumudesk-relay-node';
  String _preference = 'auto';

  @override
  void initState() {
    super.initState();
    _preference = bind.mainGetLocalOption(key: _preferenceKey).trim();
    if (_preference.isEmpty) _preference = 'auto';
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(widget.model.refresh());
    });
    _timer = Timer.periodic(const Duration(seconds: 5), (_) {
      unawaited(widget.model.refresh());
      setState(() {});
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  String _time(int seconds) {
    final t = DateTime.fromMillisecondsSinceEpoch(seconds * 1000);
    return [t.hour, t.minute, t.second]
        .map((v) => v.toString().padLeft(2, '0'))
        .join(':');
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: widget.model,
        builder: (context, _) {
          final model = widget.model;
          final s = model.snapshot;
          final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
          final expires = s?['expires_at'] as int?;
          final stale = expires != null && expires <= now;
          final source = switch (s?['source']) {
            'online' => '已验签 · 版本 ${s?['revision']}',
            'cache' => '本机缓存 · 版本 ${s?['revision']}',
            'builtin' => '内置兜底',
            _ => model.failed ? '暂时无法读取' : '正在读取',
          };
          final issue = switch (s?['issue']) {
            'missing-key' => '此版本尚未配置官方目录验签公钥。',
            'signature' => '目录签名未通过，已拒绝替换。',
            'rollback' => '收到旧版本或冲突版本，已拒绝替换。',
            'expired' => '签名时间无效，请检查系统时钟。',
            'offline' => '目录服务暂不可达。',
            'http' => '目录服务未返回有效快照。',
            'invalid' => '目录内容不符合约定，已拒绝使用。',
            'cache-write' => '本机缓存写入失败。',
            _ => '',
          };
          final rows = (s?['nodes'] as List? ?? []).whereType<Map>().toList();
          return MuMuSettingsCard(
            icon: Icons.public_rounded,
            title: '中转服务器',
            subtitle: stale ? '快照已过期，请刷新' : source,
            trailing: OutlinedButton.icon(
              onPressed: model.busy ? null : () => model.refresh(manual: true),
              icon: const Icon(Icons.refresh_rounded, size: 16),
              label: Text(model.busy ? '刷新中' : '刷新'),
            ),
            children: [
              if (model.busy) const LinearProgressIndicator(minHeight: 2),
              if (issue.isNotEmpty)
                Text(issue,
                    style: muMuText(fontSize: 12, color: MuMuPalette.amber)),
              if (!stale)
                for (final node in rows) _row(node, now, s?['shared'] == true),
              if (!stale && rows.isNotEmpty) _preferencePicker(rows),
              if (s != null && !stale && rows.isEmpty)
                const Text('当前没有可用中转，请稍后刷新。'),
              if (s != null)
                Text(
                    '${_time(s['checked_at'])} 更新 · 每 5 分钟刷新 · ${s['proxy'] == true ? '使用代理时不直接测速' : '延迟为 TCP 探测结果，实际路径见连接信息'}',
                    style:
                        muMuText(fontSize: 11.5, color: MuMuPalette.inkMuted)),
            ],
          );
        },
      );

  Widget _preferencePicker(List<Map> nodes) {
    final known = nodes
        .map((node) => (node['id'] ?? node['node_id'])?.toString() ?? '')
        .where((id) => id.isNotEmpty)
        .toSet();
    final selected = known.contains(_preference) ? _preference : 'auto';
    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 4),
      child: Row(children: [
        const Icon(Icons.tune_rounded, size: 17, color: MuMuPalette.teal),
        const SizedBox(width: 8),
        Text('中转偏好',
            style: muMuText(fontSize: 12, fontWeight: FontWeight.w700)),
        const SizedBox(width: 10),
        Expanded(
          child: DropdownButton<String>(
            isExpanded: true,
            value: selected,
            items: [
              const DropdownMenuItem(value: 'auto', child: Text('自动测速选优')),
              for (final node
                  in nodes.where((node) => node['kind'] == 'official'))
                DropdownMenuItem(
                  value: (node['id'] ?? node['node_id'])?.toString(),
                  child: Text(
                      '${node['name'] ?? node['id'] ?? node['node_id']} · ${node['region'] ?? ''}'),
                ),
            ],
            onChanged: (value) async {
              if (value == null) return;
              await bind.mainSetLocalOption(key: _preferenceKey, value: value);
              if (!mounted) return;
              setState(() => _preference = value);
              showToast(value == 'auto' ? '已恢复自动测速选优' : '已选择中转，下一次连接生效');
            },
          ),
        ),
      ]),
    );
  }

  Widget _row(Map node, int now, bool shared) {
    final contributor = node['kind'] == 'contributor';
    final expired = contributor && (node['online_until'] as int? ?? 0) <= now;
    final latency = node['latency_ms'] as int?;
    final probeStatus = node['probe_status']?.toString();
    final status = expired
        ? '心跳过期'
        : contributor && !shared
            ? '未启用'
            : node['measured'] != true
                ? switch (probeStatus) {
                    'timeout' => '探测超时（不代表节点离线）',
                    'refused' => '端口拒绝（不代表节点离线）',
                    'error' => '路径探测失败（不代表节点离线）',
                    'invalid-endpoint' => '地址无效',
                    'not-tested' => '未测',
                    _ => '未确认',
                  }
                : latency == null
                    ? '未确认'
                    : '$latency ms';
    final detail = [
      node['endpoint'],
      node['region'],
      node['carrier'],
      if ((node['bandwidth_mbps'] as int? ?? 0) > 0)
        '${node['bandwidth_mbps']} Mbps',
    ].whereType<String>().where((v) => v.isNotEmpty).join(' · ');
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 6),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
          color: MuMuPalette.surfaceMuted,
          borderRadius: BorderRadius.circular(15)),
      child: Row(children: [
        MuMuCat(size: 30, sleepy: latency == null || expired),
        const SizedBox(width: 10),
        Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${contributor ? '贡献节点' : '官方中转'} · ${node['name']}',
              style: muMuText(fontSize: 13.5, fontWeight: FontWeight.w700)),
          Text(detail,
              style: muMuText(fontSize: 11.5, color: MuMuPalette.inkMuted)),
        ])),
        const SizedBox(width: 8),
        Text(status,
            style: muMuText(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: latency != null && !expired
                    ? MuMuPalette.online
                    : MuMuPalette.inkMuted)),
      ]),
    );
  }
}
