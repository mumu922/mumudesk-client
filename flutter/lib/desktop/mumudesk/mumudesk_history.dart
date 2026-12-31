import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart';
import 'package:flutter_hbb/common.dart' show showToast;
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/utils/http_service.dart' as http;
import 'package:flutter_hbb/utils/mumudesk_credentials.dart';

import 'mumudesk_theme.dart';

final _historyChanged = ValueNotifier(0);

Future<void> showMuMuHistory(BuildContext context) async {
  await showDialog<void>(context: context, builder: (_) => const _HistoryDialog());
  _historyChanged.value++;
}

Future<List<_Entry>> _readHistory() async {
  final raw = await bind.mainGetCommon(key: 'mumudesk-history');
  return (jsonDecode(raw) as List)
      .map((e) => _Entry(e as Map<String, dynamic>))
      .toList();
}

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
  final String kindCode;
  final bool? direct;
  final DateTime started;
  final int? seconds;

  String get localTime => started.toString().split('.').first;

  _Entry(Map<String, dynamic> data)
      : key = data['key'] as String,
        peer = (data['peer'] as String).isEmpty ? '未知设备' : data['peer'],
        incoming = data['incoming'] as bool,
        kindCode = data['kind'] as String,
        direct = data['direct'] as bool?,
        started = DateTime.fromMillisecondsSinceEpoch(data['started'] as int),
        seconds = data['seconds'] as int?;

  String get activity =>
      '${incoming ? '被控授权' : '主动连接'} · ${_kinds[kindCode] ?? '其他连接'}';

  String get route => direct == null ? '线路未知' : direct! ? '直连' : '中转';

  Map<String, dynamic> get summary => {
        'key': key.split('-').last,
        'tail': MuMuDeskCredential.supportsId(peer)
            ? peer.substring(peer.length - 4)
            : '',
        'kind': kindCode,
        'incoming': incoming,
        'direct': direct,
        'started': started.millisecondsSinceEpoch,
        'seconds': seconds,
      };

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
      final entries = await _readHistory();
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
            : '将删除 ${entry.peer} 于 ${entry.localTime} 的本机记录。'),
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

  Future<void> _upload(List<_Entry> visible) async {
    final login = MuMuDeskCredential.currentLogin;
    final account = MuMuDeskCredential.currentAccount;
    if (login == null || account == null) {
      showToast('请先登录沐木账号');
      return;
    }
    final records =
        visible.where((e) => e.seconds != null).map((e) => e.summary).toList();
    if (records.isEmpty) {
      showToast('当前筛选中没有已结束的连接');
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        scrollable: true,
        title: const Text('上传筛选内的已结束记录？'),
        content:
            Text('将 ${records.length} 条记录上传至 ${account.split('/').last} 的网页控制台。'
                '本机记录可能来自不同账号，请先核对筛选结果。\n\n'
                '上传记录编号、设备 ID 末四位、时间、时长、方向、类型和线路。'
                '控制台保留最近 200 条。删除本机记录不会删除网页副本。'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dialog), child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: const Text('上传一次')),
        ],
      ),
    );
    if (!mounted || confirmed != true || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    bool current() =>
        login == MuMuDeskCredential.currentLogin &&
        account == MuMuDeskCredential.currentAccount;
    try {
      final server = Uri.parse(await bind.mainGetApiServer());
      if (!mounted || !current() || server.scheme != 'https') {
        throw const FormatException('登录或服务器已变化，请重新打开连接记录');
      }
      final response =
          await http.post(server.resolve('/api/console/connections'),
              headers: {
                'Content-Type': 'application/json',
                'Authorization':
                    'Bearer ${bind.mainGetLocalOption(key: 'access_token')}',
              },
              body: jsonEncode({'records': records}));
      if (!mounted || !current()) return;
      if (response.statusCode != 200) {
        _error =
            response.statusCode == 404 ? '服务器尚未提供连接记录接口' : '控制台未确认上传，请刷新后重试';
        return;
      }
      final saved =
          jsonDecode(utf8.decode(response.bodyBytes))['records'] as List;
      final keys = saved.map((e) => e['key']).toSet();
      final count = records.where((e) => keys.contains(e['key'])).length;
      showToast('控制台已确认保留 $count / ${records.length} 条记录');
    } catch (_) {
      _error = '无法确认网页记录，请检查登录状态和网络';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _record(_Entry entry) {
    final incoming = entry.incoming;
    final muted = muMuText(fontSize: 12, color: MuMuPalette.inkMuted);
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 6, 10),
      decoration: BoxDecoration(
        color: MuMuPalette.surface,
        border: Border.all(color: MuMuPalette.border),
        borderRadius: BorderRadius.circular(15),
      ),
      child: Row(children: [
        MuMuBadge(
          incoming ? Icons.south_west_rounded : Icons.north_east_rounded,
          color: incoming ? const Color(0xFFA73C62) : MuMuPalette.tealDark,
          tint: incoming ? MuMuPalette.coralSoft : MuMuPalette.mint,
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Wrap(
              spacing: 10,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Tooltip(
                  message: entry.peer,
                  child: Text(entry.peer,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: muMuText(
                          fontSize: 15, fontWeight: FontWeight.w700, mono: true)),
                ),
                Text(entry.activity, style: muted),
              ],
            ),
            const SizedBox(height: 5),
            Wrap(spacing: 12, runSpacing: 3, children: [
              Text(entry.localTime, style: muted),
              Text(entry.duration, style: muted),
            ]),
          ]),
        ),
        const SizedBox(width: 8),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: MuMuPalette.cream,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Text(entry.route,
              style: muMuText(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: entry.direct == null
                      ? MuMuPalette.inkMuted
                      : MuMuPalette.tealDark)),
        ),
        IconButton(
          tooltip: '删除记录',
          icon: const Icon(Icons.delete_outline_rounded, size: 18),
          color: MuMuPalette.inkMuted,
          onPressed: _busy ? null : () => _confirm(entry),
        ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final visible = _entries
        .where((entry) =>
            '${entry.peer} ${entry.activity} ${entry.route} ${entry.localTime}'
                .toLowerCase()
                .contains(_query))
        .toList();
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
      backgroundColor: MuMuPalette.surfaceMuted,
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(22),
          side: const BorderSide(color: MuMuPalette.border)),
      child: SizedBox(
        width: 654,
        height: 510,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 14),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              const MuMuCat(size: 40, paws: true),
              const SizedBox(width: 10),
              Expanded(
                child: Wrap(
                  spacing: 10,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text('连接记录',
                        style: muMuText(
                            fontSize: 18, fontWeight: FontWeight.w800)),
                    if (!_busy && _error == null)
                      Text(
                          _query.isEmpty
                              ? '本机 ${_entries.length} 条'
                              : '匹配 ${visible.length} / ${_entries.length} 条',
                          style: muMuText(
                              fontSize: 12, color: MuMuPalette.inkMuted)),
                  ],
                ),
              ),
              IconButton(
                tooltip: '刷新记录',
                onPressed: _busy ? null : _refresh,
                icon: const Icon(Icons.refresh_rounded, size: 19),
                color: MuMuPalette.tealDark,
              ),
              IconButton(
                tooltip: '关闭',
                onPressed: () => Navigator.pop(context),
                icon: const Icon(Icons.close_rounded, size: 20),
                color: MuMuPalette.ink,
              ),
            ]),
            const SizedBox(height: 8),
            TextField(
              style: muMuText(fontSize: 13),
              decoration: InputDecoration(
                isDense: true,
                prefixIcon: const Icon(Icons.search_rounded, size: 20),
                prefixIconConstraints:
                    const BoxConstraints(minWidth: 38, minHeight: 38),
                filled: true,
                fillColor: MuMuPalette.surface,
                contentPadding: const EdgeInsets.symmetric(vertical: 11),
                hintText: '搜索设备 ID、方向、类型、线路或日期',
                border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14)),
              ),
              onChanged: (v) => setState(() => _query = v.trim().toLowerCase()),
            ),
            const SizedBox(height: 10),
            if (_error != null)
              Text(_error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error)),
            if (_busy) const LinearProgressIndicator(),
            Expanded(
              child: visible.isEmpty
                  ? Center(
                      child: _busy || _error != null
                          ? null
                          : Column(mainAxisSize: MainAxisSize.min, children: [
                              const MuMuCat(size: 54, sleepy: true),
                              const SizedBox(height: 8),
                              Text(_query.isEmpty ? '暂无连接记录' : '没有匹配的记录',
                                  style: muMuText(
                                      fontSize: 13, color: MuMuPalette.inkMuted)),
                            ]))
                  : ListView.separated(
                      itemCount: visible.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 7),
                      itemBuilder: (_, index) => _record(visible[index]),
                    ),
            ),
            const SizedBox(height: 10),
            Row(children: [
              Expanded(
                child: Text('本机保留最近 200 条。只有手动上传的已结束记录会出现在网页控制台。',
                    style: muMuText(
                        fontSize: 12, color: MuMuPalette.inkMuted, height: 1.45)),
              ),
              const SizedBox(width: 10),
              Tooltip(
                message: '上传筛选内的已结束记录到网页控制台',
                child: OutlinedButton.icon(
                  onPressed: _busy || !visible.any((e) => e.seconds != null)
                      ? null
                      : () => _upload(visible),
                  icon: const Icon(Icons.cloud_upload_outlined, size: 17),
                  label: const Text('上传记录'),
                ),
              ),
              IconButton(
                tooltip: '清空全部记录',
                onPressed: _busy || _entries.isEmpty ? null : () => _confirm(),
                icon: const Icon(Icons.delete_sweep_outlined, size: 20),
                color: const Color(0xFFA73C62),
              ),
            ]),
          ]),
        ),
      ),
    );
  }
}

class MuMuRecents extends StatefulWidget {
  final ValueChanged<String> onSelect;
  const MuMuRecents({super.key, required this.onSelect});

  @override
  State<MuMuRecents> createState() => _MuMuRecentsState();
}

class _MuMuRecentsState extends State<MuMuRecents> with WindowListener {
  late Future<List<_Entry>> _recent = _readHistory();

  @override
  void initState() {
    super.initState();
    windowManager.addListener(this);
    _historyChanged.addListener(onWindowFocus);
  }

  @override
  void onWindowFocus() {
    if (mounted) setState(() => _recent = _readHistory());
  }

  @override
  void dispose() {
    windowManager.removeListener(this);
    _historyChanged.removeListener(onWindowFocus);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 20),
    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        const MuMuBadge(Icons.history_rounded, size: 30),
        const SizedBox(width: 9),
        Text('最近连接', style: muMuText(fontSize: 16, fontWeight: FontWeight.w700)),
        const Spacer(),
        TextButton(onPressed: () => showMuMuHistory(context), child: const Text('查看全部  ›')),
      ]),
      const SizedBox(height: 8),
      FutureBuilder<List<_Entry>>(future: _recent, builder: (context, state) {
        final ids = <String>{};
        final recent = (state.data ?? const <_Entry>[])
            .where((e) => !e.incoming && e.peer != '未知设备' && ids.add(e.peer))
            .take(3).toList();
        if (recent.isEmpty) {
          return Container(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
              decoration: BoxDecoration(color: MuMuPalette.surface,
                borderRadius: BorderRadius.circular(18), border: Border.all(color: MuMuPalette.border)),
              child: Row(children: [
                const MuMuCat(size: 39, sleepy: true),
                const SizedBox(width: 12),
                Expanded(child: Text(state.hasError ? '暂时读不到连接记录' :
                  state.hasData ? '还没有主动连接记录。连接过的电脑会出现在这里。' : '正在读取本机记录…',
                  style: muMuText(fontSize: 13, color: MuMuPalette.inkMuted))),
                if (state.hasError) TextButton(onPressed:onWindowFocus, child: const Text('重试')),
              ]));
        }
        return LayoutBuilder(builder: (_, box) {
          final count = box.maxWidth >= 825 ? 3 : box.maxWidth >= 556 ? 2 : 1;
          return Wrap(spacing: 12,runSpacing: 10,children: [
            for (final entry in recent)
              SizedBox(width:(box.maxWidth-12*(count-1))/count, child: Material(
                color: Colors.white, shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(18), side: const BorderSide(color: MuMuPalette.border)),
                child: InkWell(borderRadius: BorderRadius.circular(18),
                  onTap: () => widget.onSelect(entry.peer),
                  child: Padding(padding: const EdgeInsets.all(14),child: Row(children: [
                    const MuMuBadge(Icons.desktop_windows_outlined, size: 38,
                      color: Color(0xff31856e),tint: Color(0xffdef7ee)),
                    const SizedBox(width: 12),
                    Expanded(child:Column(crossAxisAlignment: CrossAxisAlignment.start,children: [
                      Text(entry.peer, maxLines: 1,overflow:TextOverflow.ellipsis,
                        style:muMuText(fontWeight:FontWeight.w700,mono:true,fontSize:16)),
                      const SizedBox(height:4),
                      Text(entry.localTime, style:muMuText(fontSize:11,color:MuMuPalette.inkMuted)),
                    ])),
                    const Tooltip(message: '填入设备 ID', child:Icon(Icons.north_east_rounded,
                      size:18,color:MuMuPalette.teal)),
                  ])),
                ),
              )),
          ]);
        });
      }),
    ]),
  );
}
