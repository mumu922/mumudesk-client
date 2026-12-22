import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart' show showToast;
import 'package:flutter_hbb/models/platform_model.dart';

import 'mumudesk_theme.dart';

class MuMuUpdateCard extends StatefulWidget {
  const MuMuUpdateCard({super.key});

  @override
  State<MuMuUpdateCard> createState() => _MuMuUpdateCardState();
}

class _MuMuUpdateCardState extends State<MuMuUpdateCard> {
  bool _busy = false;
  String _channel = 'stable';
  int _downloaded = 0;
  int _operationId = 0;
  Map<String, dynamic> _result = {};
  String? _message;
  String? _phase;

  @override
  void initState() {
    super.initState();
    final saved = bind.mainGetLocalOption(key: 'mumudesk-update-channel').trim();
    if (saved == 'stable' || saved == 'rc' || saved == 'beta') {
      _channel = saved;
    }
  }

  String get _channelLabel => switch (_channel) {
        'beta' => 'Beta（最不稳定）',
        'rc' => 'RC 测试版（发布前验证）',
        _ => '正式版（最稳）',
      };

  String _size(int bytes) => '${(bytes / 1048576).toStringAsFixed(2)} MiB';

  String _phaseLabel(String? phase) => switch (phase) {
        'check' => '检查阶段',
        'download' => '下载阶段',
        'verify' => '校验阶段',
        'apply' => '安装阶段',
        'cancel' => '已取消',
        _ => '更新阶段',
      };

  Future<void> _cancelInFlight() async {
    if (!_busy) return;
    _operationId++;
    await bind.mainSetCommon(key: 'mumudesk-update-cancel', value: '1');
    if (!mounted) return;
    setState(() {
      _busy = false;
      _downloaded = 0;
      _result = {};
      _phase = 'cancel';
      _message = '已取消当前更新任务，可以切换通道后重新检查。';
    });
  }

  Future<void> _run(String action) async {
    if (_busy) return;
    final operationId = ++_operationId;
    setState(() {
      _busy = true;
      _downloaded = 0;
      _phase = action == 'check' ? 'check' : action == 'stage' ? 'download' : 'apply';
      _message = action == 'stage'
          ? '正在下载 Windows 更新包，完成后将核对 SHA-256…'
          : action == 'apply'
              ? '正在确认会话已结束，安装后将重新打开沐木…'
              : '正在检查更新…';
    });
    final suffix = action == 'check' ? action : '$action/${_result['hash']}';
    final key = '$_channel/$suffix';
    Timer? progress;
    if (action == 'stage') {
      progress = Timer.periodic(const Duration(milliseconds: 350), (timer) {
        if (!mounted || !_busy) { timer.cancel(); return; }
        final bytes = int.tryParse(bind.mainGetCommonSync(
            key: 'mumudesk-update-progress'));
        if (bytes != null && bytes > _downloaded) {
          setState(() => _downloaded = bytes);
        }
      });
    }
    try {
      final reply =
          jsonDecode(await bind.mainGetCommon(key: 'mumudesk-update/$key'));
      if (!mounted || operationId != _operationId) return;
      final status = reply['state'];
      if (status == 'error') {
        _result = {'state': 'error'};
        _phase = reply['phase']?.toString() ?? _phase;
        _message = '${_phaseLabel(_phase)}：${reply['message'] ?? '无法确认更新状态'}';
      } else {
        _result = Map<String, dynamic>.from(reply);
        _phase = null;
        _message = switch (status) {
          'current' => '本机 v$kMuMuAppVersion 已是最新${_channelLabel.split('（').first}',
          'available' =>
            '发现 ${reply['version']}，下载大小 ${_size(reply['size'])}。',
          'ready' => '${reply['version']} 的 SHA-256 已核对。' +
              (reply['installed'] == true ? '安装前请结束所有连接。' : '将自动替换便携版并重启，配置与地址簿会保留。'),
          'launched' => '已交给 Windows 安装。请确认系统提示，重启后核对版本。',
          _ => '未收到有效的更新信息',
        };
      }
    } catch (error) {
      if (!mounted || operationId != _operationId) return;
      _result = {'state': 'error'};
      _phase = action == 'check' ? 'check' : action == 'stage' ? 'download' : 'apply';
      _message = '${_phaseLabel(_phase)}：$error';
    } finally {
      progress?.cancel();
      if (mounted && operationId == _operationId) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ready = _result['state'] == 'ready';
    final total = _result['size'] is int ? _result['size'] as int : 0;
    final showBytes = _busy && _downloaded > 0 && total > 0;
    return MuMuSettingsCard(
        title: '客户端更新',
        icon: Icons.system_update_alt_rounded,
        subtitle: _message ?? '当前 v$kMuMuAppVersion  ·  $_channelLabel',
        children: [
          if (_message != null)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              margin: const EdgeInsets.only(bottom: 10),
              decoration: BoxDecoration(
                color: _phase == 'cancel' || _result['state'] == 'error'
                    ? MuMuPalette.coralSoft
                    : MuMuPalette.surfaceMuted,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: MuMuPalette.border),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    _phase == 'cancel' || _result['state'] == 'error'
                        ? Icons.info_outline_rounded
                        : _busy
                            ? Icons.sync_rounded
                            : Icons.check_circle_outline_rounded,
                    size: 18,
                    color: _phase == 'cancel' || _result['state'] == 'error'
                        ? MuMuPalette.coral
                        : MuMuPalette.teal,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '${_phaseLabel(_phase)}：$_message',
                      style: muMuText(fontSize: 12, color: MuMuPalette.ink),
                    ),
                  ),
                ],
              ),
            ),
          Row(
            children: [
              Text('更新通道', style: muMuText(fontSize: 13, fontWeight: FontWeight.w700)),
              const SizedBox(width: 12),
              DropdownButton<String>(
                value: _channel,
                isDense: true,
                items: const [
                  DropdownMenuItem(value: 'stable', child: Text('正式版（最稳）')),
                  DropdownMenuItem(value: 'rc', child: Text('RC 测试版')),
                  DropdownMenuItem(value: 'beta', child: Text('Beta（最不稳定）')),
                ],
                onChanged: (value) async {
                        if (value == null) return;
                        if (_busy) await _cancelInFlight();
                        setState(() {
                          _channel = value;
                          _result = {};
                          _message = null;
                        });
                        await bind.mainSetLocalOption(
                            key: 'mumudesk-update-channel', value: value);
                      },
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (_busy) ...[
            LinearProgressIndicator(
                value: showBytes ? (_downloaded / total).clamp(0.0, 1.0) : null,
                minHeight: 4),
            if (showBytes)
              Text(_size(_downloaded) + ' / ' + _size(total),
                  style: muMuText(fontSize: 12, color: MuMuPalette.inkMuted)),
            const SizedBox(height: 12),
          ],
          if ((_result['version'] ?? '').toString().isNotEmpty)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: MuMuPalette.surfaceMuted,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: MuMuPalette.border),
              ),
              child: Row(
                children: [
                  const Icon(Icons.new_releases_outlined,
                      size: 18, color: MuMuPalette.teal),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '${_result['release_name'] ?? 'GitHub Release'} · ${_result['version']}',
                      style:
                          muMuText(fontSize: 13, fontWeight: FontWeight.w700),
                    ),
                  ),
                  if ((_result['published_at'] ?? '').toString().isNotEmpty)
                    Text(
                      (_result['published_at'] as String).split('T').first,
                      style:
                          muMuText(fontSize: 11, color: MuMuPalette.inkMuted),
                    ),
                ],
              ),
            ),
          if ((_result['notes'] ?? '').toString().trim().isNotEmpty) ...[
            const SizedBox(height: 10),
            Container(
              constraints: const BoxConstraints(maxHeight: 150),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: MuMuPalette.cream,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: MuMuPalette.border),
              ),
              child: SingleChildScrollView(
                child: SelectableText(
                  (_result['notes'] as String).trim(),
                  style: muMuText(
                      fontSize: 12, color: MuMuPalette.inkMuted, height: 1.45),
                ),
              ),
            ),
          ],
          Wrap(spacing: 10, runSpacing: 8, children: [
            OutlinedButton(
                onPressed: _busy ? null : () => _run('check'),
                child: const Text('检查更新')),
            if (_result['state'] == 'available')
              FilledButton(
                  onPressed: _busy ? null : () => _run('stage'),
                  child: const Text('下载并校验')),
            if (ready && _result['installed'] == true)
              FilledButton(
                  onPressed: _busy ? null : () => _run('apply'),
                  child: const Text('安装并重启')),
            if (ready && _result['installed'] != true)
              FilledButton(
                  onPressed: _busy ? null : () => _run('apply'),
                  child: const Text('更新并重启')),
            if (ready)
              TextButton(
                  onPressed: () async {
                    try {
                      await Clipboard.setData(
                          ClipboardData(text: _result['path']));
                      showToast('已复制更新文件路径');
                    } catch (_) {
                      showToast('复制失败，请检查剪贴板');
                    }
                  },
                  child: const Text('复制文件路径')),
            if ((_result['source'] ?? '').toString().isNotEmpty)
              TextButton.icon(
                icon: const Icon(Icons.link_rounded, size: 16),
                label: const Text('复制 Release 地址'),
                onPressed: () async {
                  await Clipboard.setData(
                      ClipboardData(text: _result['source'].toString()));
                  showToast('已复制 Release 地址');
                },
              ),
            if (_busy)
              TextButton.icon(
                icon: const Icon(Icons.close_rounded, size: 16),
                label: const Text('取消当前任务'),
                onPressed: _cancelInFlight,
              ),
          ]),
        ]);
  }
}
