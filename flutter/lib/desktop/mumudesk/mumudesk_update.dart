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
  String _channel = 'stable';
  int _downloaded = 0;
  String? _taskId;
  String? _nextChannel;
  Timer? _progress;
  Map<String, dynamic> _result = {};
  String? _message;
  String? _phase;

  bool get _busy => _taskId != null || _phase == 'saving';
  bool get _locked =>
      _busy &&
      (_phase == 'apply' || _phase == 'cancelling' || _phase == 'saving');

  @override
  void initState() {
    super.initState();
    final saved =
        bind.mainGetLocalOption(key: 'mumudesk-update-channel').trim();
    if (saved == 'stable' || saved == 'rc' || saved == 'beta') {
      _channel = saved;
    }
  }

  @override
  void dispose() {
    _progress?.cancel();
    final id = _taskId;
    if (id != null && !_locked) {
      try {
        bind.mainGetCommonSync(key: 'mumudesk-update-cancel/$id');
      } catch (error) {
        debugPrint('关闭更新卡时取消任务失败：$error');
      }
    }
    super.dispose();
  }

  String get _channelLabel => switch (_channel) {
        'beta' => 'Beta',
        'rc' => 'RC 测试版',
        _ => '正式版',
      };

  String _size(int bytes) => '${(bytes / 1048576).toStringAsFixed(2)} MiB';

  static const _stages = {
    'check': '检查阶段',
    'manifest': '读取校验清单',
    'download': '下载阶段',
    'verify': '校验阶段',
    'cleanup': '清理阶段',
    'prepare': '安装准备',
    'apply': '安装阶段',
  };

  String? get _status => switch (_phase) {
        'check' => '正在检查$_channelLabel更新…',
        'manifest' => '正在读取校验清单…',
        'download' => '正在下载 Windows 更新包…',
        'verify' => '正在校验更新包的 SHA-256…',
        'prepare' => '正在检查安装条件…',
        'apply' => '正在安装，不可取消',
        'cancelling' => '正在取消…',
        'saving' => '正在保存更新通道…',
        _ => _message,
      };

  void _finish(Map<String, dynamic> result, String message) {
    _progress?.cancel();
    setState(() {
      _taskId = null;
      _phase = null;
      _nextChannel = null;
      _downloaded = 0;
      _result = result;
      _message = message;
    });
  }

  void _error(String stage, Object error) {
    final prefix = '${_stages[stage] ?? stage}：';
    final reason = error.toString();
    _finish({'state': 'error'},
        reason.startsWith(prefix) ? reason : '$prefix$reason');
  }

  Future<void> _requestCancel(String id) async {
    try {
      // Signal directly even when all asynchronous FFI workers are occupied.
      // Only the original operation can confirm cleanup and completion.
      final answer = bind.mainGetCommonSync(key: 'mumudesk-update-cancel/$id');
      if (answer == 'requested' || answer == 'not-active') return;
      if (answer == 'installing') {
        setState(() {
          _nextChannel = null;
          _phase = 'apply';
        });
        return;
      }
      throw const FormatException('取消请求未获确认');
    } catch (_) {
      if (!mounted || _taskId != id) return;
      try {
        await bind.mainSetCommon(key: 'mumudesk-update-cancel', value: id);
      } catch (fallbackError) {
        if (mounted && _taskId == id) _error('取消失败', fallbackError);
      }
    }
  }

  void _cancelInFlight([String? nextChannel]) {
    final id = _taskId;
    if (id == null || _locked) return;
    _progress?.cancel();
    setState(() {
      _phase = 'cancelling';
      _nextChannel = nextChannel;
    });
    unawaited(_requestCancel(id));
  }

  Future<void> _changeChannel(String? channel) async {
    if (channel == null || channel == _channel || _locked) return;
    if (_taskId != null) {
      _cancelInFlight(channel);
      return;
    }
    setState(() => _phase = 'saving');
    try {
      await bind.mainSetLocalOption(
          key: 'mumudesk-update-channel', value: channel);
      if (!mounted) return;
      _channel = channel;
      _finish({}, '已切换到$_channelLabel，请重新检查更新。');
    } catch (error) {
      if (mounted) _error('保存更新通道失败', error);
    }
  }

  void _pollProgress(String id) {
    if (!mounted || _taskId != id || _locked) return;
    try {
      final progress = jsonDecode(
          bind.mainGetCommonSync(key: 'mumudesk-update-progress/$id'));
      final phase = progress['phase'];
      final bytes = progress['bytes'];
      if (!_stages.containsKey(phase)) return;
      setState(() {
        _phase = phase;
        _message = null;
        if (bytes is int && bytes >= 0) _downloaded = bytes;
      });
    } catch (error) {
      // A missing sample does not terminate the outstanding request.
      if (_message == null) {
        debugPrint('更新进度读取失败：$error');
        setState(() => _message = '进度暂时不可用，正在等待更新结果。');
      }
    }
  }

  Future<void> _run(String action) async {
    if (_busy) return;
    final stage = switch (action) {
      'stage' => 'download',
      'apply' => 'prepare',
      _ => 'check',
    };
    String? id;
    try {
      final taskId =
          bind.mainGetCommonSync(key: 'mumudesk-update-begin').trim();
      if ((int.tryParse(taskId) ?? 0) < 1) {
        throw const FormatException('更新任务未能启动，请稍后重试');
      }
      id = taskId;
      setState(() {
        _taskId = taskId;
        _phase = stage;
        _message = null;
        if (action == 'check') _result = {};
      });
      _progress = Timer.periodic(
          const Duration(milliseconds: 250), (_) => _pollProgress(taskId));
      final suffix = action == 'check' ? action : '$action/${_result['hash']}';
      final key = 'mumudesk-update/$taskId/$_channel/$suffix';
      final reply = jsonDecode(await bind.mainGetCommon(key: key));
      if (!mounted || _taskId != taskId) return;
      final status = reply['state'];
      final next = _nextChannel;
      if (status == 'error') {
        final phase = reply['phase'];
        _error(_stages.containsKey(phase) ? phase : stage,
            reply['message'] ?? '无法确认更新状态');
      } else if (status == 'cancelled') {
        _finish({}, '当前更新任务已取消。');
      } else {
        final message = switch (status) {
          'current' => '$_channelLabel通道暂无更高版本。',
          'available' => '发现 ${reply['version']}，下载大小 ${_size(reply['size'])}。',
          'ready' => '${reply['version']} 的 SHA-256 已核对。'
              '${reply['installed'] == true ? '安装前请结束所有连接。' : '退出所有连接后可更新便携版并重启。'}',
          'launched' => '已交给 Windows 安装。请确认系统提示，重启后核对版本。',
          _ => throw const FormatException('未收到有效的更新信息'),
        };
        _finish(status == 'current' ? {} : Map<String, dynamic>.from(reply),
            message);
      }
      if (next != null &&
          status != 'error' &&
          status != 'launched' &&
          reply['phase'] != 'cleanup' &&
          reply['phase'] != 'apply') {
        await _changeChannel(next);
      }
    } catch (error) {
      if (mounted && _taskId == id) {
        if (id != null) {
          try {
            bind.mainGetCommonSync(key: 'mumudesk-update-cancel/$id');
          } catch (cancelError) {
            debugPrint('释放更新任务失败：$cancelError');
          }
        }
        _error(stage, error);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final ready = _result['state'] == 'ready';
    final total = _result['size'] is int ? _result['size'] as int : 0;
    final showBytes = (_phase == 'download' || _phase == 'verify') &&
        _downloaded > 0 &&
        total > 0;
    final status = _busy && !_locked && _message != null ? _message : _status;
    return MuMuSettingsCard(
        title: '客户端更新',
        icon: Icons.system_update_alt_rounded,
        subtitle: '当前版本 $kMuMuAppVersionLabel',
        children: [
          if (status != null)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              margin: const EdgeInsets.only(bottom: 10),
              decoration: BoxDecoration(
                color: _result['state'] == 'error'
                    ? MuMuPalette.coralSoft
                    : MuMuPalette.surfaceMuted,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: MuMuPalette.border),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    _result['state'] == 'error'
                        ? Icons.info_outline_rounded
                        : _busy
                            ? Icons.sync_rounded
                            : Icons.check_circle_outline_rounded,
                    size: 18,
                    color: _result['state'] == 'error'
                        ? MuMuPalette.coral
                        : MuMuPalette.teal,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      status,
                      style: muMuText(fontSize: 12, color: MuMuPalette.ink),
                    ),
                  ),
                ],
              ),
            ),
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            children: [
              Text('更新通道',
                  style: muMuText(fontSize: 13, fontWeight: FontWeight.w700)),
              DropdownButton<String>(
                value: _channel,
                isDense: true,
                items: const [
                  DropdownMenuItem(value: 'stable', child: Text('正式版（最稳）')),
                  DropdownMenuItem(value: 'rc', child: Text('RC 测试版')),
                  DropdownMenuItem(value: 'beta', child: Text('Beta（最不稳定）')),
                ],
                onChanged: _locked ? null : _changeChannel,
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (_busy) ...[
            LinearProgressIndicator(
                value: showBytes ? (_downloaded / total).clamp(0.0, 1.0) : null,
                minHeight: 4),
            if (showBytes)
              Text('${_size(_downloaded)} / ${_size(total)}',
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
                child: Text(
                    _taskId != null && _phase == 'check' ? '检查中…' : '检查更新')),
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
            if (_taskId != null)
              TextButton.icon(
                icon: const Icon(Icons.close_rounded, size: 16),
                label: const Text('取消当前任务'),
                onPressed: _locked ? null : _cancelInFlight,
              ),
          ]),
        ]);
  }
}
