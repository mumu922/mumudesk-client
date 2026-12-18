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
  Map<String, dynamic> _result = {};
  String? _message;

  String _size(int bytes) => '${(bytes / 1048576).toStringAsFixed(2)} MiB';

  Future<void> _run(String action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _message = action == 'stage'
          ? '正在校验并下载需要的文件块，当前会话继续运行…'
          : action == 'apply'
              ? '正在核对连接状态…'
              : '正在检查更新…';
    });
    final key = action == 'check' ? action : '$action/${_result['hash']}';
    try {
      final reply =
          jsonDecode(await bind.mainGetCommon(key: 'mumudesk-update/$key'));
      if (!mounted) return;
      final status = reply['state'];
      if (status == 'error') {
        if (action != 'apply') _result = {};
        _message = reply['message'] ?? '无法确认更新状态';
      } else {
        _result = Map<String, dynamic>.from(reply);
        _message = switch (status) {
          'current' => '当前已是最新构建',
          'available' =>
            '可更新至构建 #${reply['build']}，需下载 ${_size(reply['transfer'])}，完整包 ${_size(reply['size'])}。',
          'ready' => '构建 #${reply['build']} 已完成签名与文件校验。' +
              (reply['installed'] == true ? '仅在会话结束后安装。' : '便携版请在退出后打开已校验的文件。'),
          'launched' => '已提交安装，请在重启后核对版本。',
          _ => '未收到有效的更新信息',
        };
      }
    } catch (_) {
      _result = {};
      _message = '检查或下载失败，请重新检查更新';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ready = _result['state'] == 'ready';
    return MuMuSettingsCard(
        title: '客户端更新',
        icon: Icons.system_update_alt_rounded,
        subtitle: _message ?? '优先复用本地安装包，下载期间保持当前会话。',
        children: [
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
                  child: const Text('空闲时安装')),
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
          ]),
        ]);
  }
}
