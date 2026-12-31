import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart' hide Dialog;
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/utils/http_service.dart' as http;

import 'mumudesk_feedback_io.dart'
    if (dart.library.html) 'mumudesk_feedback_stub.dart';
import 'mumudesk_theme.dart';

Future<void> showMuMuFeedbackDialog(BuildContext context) async {
  String bundle;
  try {
    // The bundle is assembled synchronously from local files. Using the sync
    // bridge avoids the async common-value path returning an empty placeholder
    // before the native collector has finished.
    try {
      bundle = bind.mainGetCommonSync(key: 'mumudesk-feedback-bundle');
    } on UnimplementedError {
      bundle = await bind.mainGetCommon(key: 'mumudesk-feedback-bundle');
    }
    if (bundle.trim().isEmpty) {
      throw StateError('采集器返回空反馈包');
    }
  } catch (error) {
    showToast('日志收集失败：$error');
    return;
  }
  Map<String, dynamic>? decoded;
  try {
    final value = jsonDecode(bundle);
    if (value is Map<String, dynamic>) decoded = value;
  } catch (_) {}
  final pretty = const JsonEncoder.withIndent('  ').convert(decoded ?? {'raw': bundle});
  if (!context.mounted) return;
  await showDialog<void>(
    context: context,
    builder: (dialogContext) => _FeedbackPreviewDialog(
      bundle: bundle,
      pretty: pretty,
    ),
  );
}

class _FeedbackPreviewDialog extends StatefulWidget {
  final String bundle;
  final String pretty;

  const _FeedbackPreviewDialog({required this.bundle, required this.pretty});

  @override
  State<_FeedbackPreviewDialog> createState() => _FeedbackPreviewDialogState();
}

class _FeedbackPreviewDialogState extends State<_FeedbackPreviewDialog> {
  final _summary = TextEditingController();
  bool _busy = false;
  String? _notice;

  @override
  void dispose() {
    _summary.dispose();
    super.dispose();
  }

  Future<void> _export() async {
    final path = await FilePicker.platform.saveFile(
      dialogTitle: '导出反馈日志',
      fileName: 'mumudesk-feedback-${DateTime.now().millisecondsSinceEpoch}.json',
      allowedExtensions: ['json'],
      type: FileType.custom,
    );
    if (path == null) return;
    try {
      await writeFeedbackFile(path, widget.bundle);
      if (mounted) setState(() => _notice = '已导出脱敏反馈文件');
    } catch (error) {
      if (mounted) setState(() => _notice = '导出失败：$error');
    }
  }

  Future<void> _send() async {
    if (_busy) return;
    setState(() { _busy = true; _notice = null; });
    try {
      final server = Uri.parse(await bind.mainGetApiServer());
      if (server.scheme != 'https' || server.host != 'desk.521015.xyz') {
        throw const FormatException('反馈上传地址不受信任');
      }
      final response = await http.HttpService().sendRequest(
        server.resolve('/api/feedback'),
        http.HttpMethod.post,
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer ${bind.mainGetLocalOption(key: 'access_token')}',
        },
        body: jsonEncode({
          'payload': jsonDecode(widget.bundle),
          'summary': _summary.text.trim(),
          'product_version': kMuMuAppVersion,
          'channel': kMuMuAppVersion.contains('-beta') ? 'beta' : (kMuMuAppVersion.contains('-rc') ? 'rc' : 'stable'),
          'source': 'client',
          'device_id': await bind.mainGetMyId(),
        }),
      );
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw FormatException('服务端返回 HTTP ${response.statusCode}');
      }
      if (mounted) {
        setState(() => _notice = '反馈已提交，感谢帮助定位问题');
        await Future<void>.delayed(const Duration(milliseconds: 800));
        if (mounted) Navigator.of(context).pop();
      }
    } catch (error) {
      if (mounted) setState(() => _notice = '上传失败，可改用导出文件：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('一键反馈（已脱敏）'),
      content: SizedBox(
        width: 720,
        height: 520,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('发送前请预览。内容包含最近 7 天日志、连接阶段、FPS/码率和版本信息，不包含密码或访问令牌。'),
            const SizedBox(height: 8),
            TextField(
              controller: _summary,
              maxLength: 500,
              decoration: const InputDecoration(labelText: '问题描述（可选）', hintText: '例如：拖动窗口时画面卡顿'),
            ),
            Expanded(
              child: DecoratedBox(
                decoration: BoxDecoration(color: MuMuPalette.surfaceMuted, borderRadius: BorderRadius.circular(10)),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(10),
                  child: SelectableText(widget.pretty, style: const TextStyle(fontFamily: 'monospace', fontSize: 11)),
                ),
              ),
            ),
            if (_notice != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_notice!)),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.of(context).pop(), child: const Text('取消')),
        OutlinedButton.icon(onPressed: _busy ? null : _export, icon: const Icon(Icons.download_outlined), label: const Text('导出文件')),
        FilledButton.icon(onPressed: _busy ? null : _send, icon: const Icon(Icons.send_outlined), label: Text(_busy ? '发送中…' : '发送反馈')),
      ],
    );
  }
}
