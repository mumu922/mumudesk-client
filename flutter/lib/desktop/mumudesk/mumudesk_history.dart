import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:intl/intl.dart';

import 'mumudesk_theme.dart';

Future<void> showMuMuHistory(BuildContext context) =>
    showDialog<void>(context: context, builder: (_) => const _HistoryDialog());

class _Entry {
  static const _kinds = {
    'desktop': '远程桌面',
    'file': '文件传输',
    'camera': '远程摄像头',
    'terminal': '远程终端',
    'forward': '端口转发',
    'rdp': 'RDP',
  };

  final String key;
  final String peer;
  final bool incoming;
  final String kind;
  final String route;
  final DateTime started;
  final int? seconds;

  _Entry(Map<String, dynamic> data)
      : key = data['key'] as String,
        peer = (data['peer'] as String).isEmpty ? '未知设备' : data['peer'],
        incoming = data['incoming'] as bool,
        kind = _kinds[data['kind']] ?? '其他连接',
        route = switch (data['direct']) {
          true => '直连',
          false => '中转',
          _ => '',
        },
        started = DateTime.fromMillisecondsSinceEpoch(data['started'] as int),
        seconds = data['seconds'] as int?;

  String get details => [
        if (incoming) '被控授权' else '主动连接',
        kind,
        if (route.isNotEmpty) route,
      ].join(' · ');

  String get duration {
    final value = seconds;
    if (value == null) return '未记录结束时间';
    if (value < 60) return '$value 秒';
    if (value < 3600) return '${value ~/ 60} 分 ${value % 60} 秒';
    return '${value ~/ 3600} 小时 ${value ~/ 60 % 60} 分';
  }
}

class _HistoryDialog extends StatefulWidget {
  const _HistoryDialog();

  @override
  State<_HistoryDialog> createState() => _HistoryDialogState();
}

class _HistoryDialogState extends State<_HistoryDialog> {
  final _date = DateFormat('yyyy-MM-dd HH:mm:ss', 'en_US');
  List<_Entry> _entries = [];
  String _query = '';
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh({String? remove}) async {
    if (!mounted || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (remove != null) {
        await bind.mainSetCommon(key: 'mumudesk-history-clear', value: remove);
      }
      final raw = await bind.mainGetCommon(key: 'mumudesk-history');
      final entries = (jsonDecode(raw) as List)
          .map((e) => _Entry(e as Map<String, dynamic>))
          .toList();
      if (!mounted) return;
      if (remove != null &&
          entries.any((e) => remove == 'all'
              ? _entries.any((previous) => previous.key == e.key)
              : e.key == remove)) {
        _error = '有记录未能删除，请刷新后重试';
      }
      _entries = entries;
    } catch (_) {
      _error = '无法读写本机连接记录，请重试';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _confirm([_Entry? entry]) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        scrollable: true,
        title: Text(entry == null ? '清空全部连接记录？' : '删除此记录？'),
        content: Text(entry == null
            ? '将清空当前 Windows 用户的全部连接记录，包括搜索结果以外的记录。地址簿和最近设备会保留。'
            : '将删除 ${entry.peer} 于 ${_date.format(entry.started)} 的本机记录。'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dialog), child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: const Text('确认删除')),
        ],
      ),
    );
    if (confirmed == true) await _refresh(remove: entry?.key ?? 'all');
  }

  @override
  Widget build(BuildContext context) {
    final visible = _entries
        .where((entry) =>
            '${entry.peer} ${entry.details} ${_date.format(entry.started)}'
                .toLowerCase()
                .contains(_query))
        .toList();
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
      child: SizedBox(
        width: 590,
        height: 510,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Expanded(
                  child: Text('连接记录',
                      style: Theme.of(context).textTheme.titleLarge)),
              IconButton(
                tooltip: '刷新记录',
                onPressed: _busy ? null : _refresh,
                icon: const Icon(Icons.refresh),
              ),
              IconButton(
                tooltip: '清空全部记录',
                onPressed: _busy || _entries.isEmpty ? null : () => _confirm(),
                icon: const Icon(Icons.delete_sweep_outlined),
              ),
              IconButton(
                tooltip: '关闭',
                onPressed: () => Navigator.pop(context),
                icon: const Icon(Icons.close),
              ),
            ]),
            const Text('仅保留此 Windows 用户最近 200 次连接与授权。会话进行中或异常中断时可能没有结束时间。',
                style: TextStyle(fontSize: 12)),
            const SizedBox(height: 10),
            TextField(
              decoration: const InputDecoration(
                isDense: true,
                prefixIcon: Icon(Icons.search, size: 20),
                hintText: '搜索设备 ID、方向、类型、线路或日期',
                border: OutlineInputBorder(),
              ),
              onChanged: (v) => setState(() => _query = v.trim().toLowerCase()),
            ),
            if (_error != null)
              Text(_error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error)),
            if (_busy) const LinearProgressIndicator(),
            Expanded(
                child: visible.isEmpty
                    ? Center(
                        child: Text(_busy || _error != null
                            ? ''
                            : _query.isEmpty
                                ? '暂无连接记录'
                                : '没有匹配的记录'))
                    : ListView.separated(
                        itemCount: visible.length,
                        separatorBuilder: (_, __) => const Divider(height: 1),
                        itemBuilder: (_, index) {
                          final entry = visible[index];
                          return ListTile(
                            contentPadding: EdgeInsets.zero,
                            leading: Icon(
                                entry.incoming
                                    ? Icons.call_received
                                    : Icons.call_made,
                                color: MuMuPalette.teal),
                            title: Text(entry.peer,
                                overflow: TextOverflow.ellipsis),
                            isThreeLine: true,
                            subtitle: Text(
                                '${entry.details}\n${_date.format(entry.started)} · ${entry.duration}'),
                            trailing: IconButton(
                              tooltip: '删除记录',
                              icon: const Icon(Icons.delete_outline, size: 18),
                              onPressed: _busy ? null : () => _confirm(entry),
                            ),
                          );
                        },
                      )),
          ]),
        ),
      ),
    );
  }
}
