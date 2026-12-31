import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart' show showToast;
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/utils/http_service.dart' as http;
import 'package:flutter_hbb/utils/mumudesk_credentials.dart';

import 'mumudesk_theme.dart';

/// Invite and usage status from the service. The card never derives rewards locally.
/// Reward progress and balances are displayed only after a server response.
class MuMuInviteCard extends StatefulWidget {
  const MuMuInviteCard({super.key});

  @override
  State<MuMuInviteCard> createState() => _MuMuInviteCardState();
}

class _MuMuInviteCardState extends State<MuMuInviteCard> {
  bool _loading = false;
  bool _resetting = false;
  String? _error;
  String? _code;
  String? _link;
  int? _invitedCount;
  int? _earnedPoints;
  int? _usageSeconds;
  int? _rewardPoints;
  String? _usageStatus;

  Map<String, String> get _headers => {
        'Accept': 'application/json',
        'Content-Type': 'application/json',
        'Authorization': 'Bearer ${bind.mainGetLocalOption(key: 'access_token')}',
      };

  Future<Uri> _server() async {
    final uri = Uri.parse(await bind.mainGetApiServer());
    if (uri.scheme != 'https' && !(uri.scheme == 'http' && uri.host == '127.0.0.1')) {
      throw const FormatException('邀请码接口需要 HTTPS 连接');
    }
    return uri;
  }

  Map<String, dynamic>? _body(http.Response response) {
    try {
      final value = jsonDecode(utf8.decode(response.bodyBytes));
      return value is Map ? Map<String, dynamic>.from(value) : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> _refresh() async {
    if (MuMuDeskCredential.currentLogin == null) return;
    if (mounted) setState(() { _loading = true; _error = null; });
    try {
      final response = await http.get((await _server()).resolve('/api/account/invite'), headers: _headers);
      final body = _body(response);
      if (response.statusCode != 200 || body == null) {
        throw FormatException(body?['error']?.toString() ?? '邀请码状态读取失败');
      }
      if (!mounted) return;
      setState(() {
        _code = body['code']?.toString();
        _link = body['link']?.toString() ?? body['invite_link']?.toString();
        _invitedCount = _int(body['invited_count']);
        _earnedPoints = _int(body['earned_points']);
        _usageSeconds = _int(body['usage_seconds'] ?? body['used_seconds']);
        _rewardPoints = _int(body['reward_points'] ?? body['pending_reward_points']);
        _usageStatus = body['usage_status']?.toString() ?? body['reward_status']?.toString();
      });
    } catch (e) {
      if (mounted) setState(() { _error = e.toString().replaceFirst('FormatException: ', ''); _code = null; _link = null; });
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  int? _int(dynamic value) => value is num ? value.toInt() : null;

  Future<void> _copy(String value, String label) async {
    await Clipboard.setData(ClipboardData(text: value));
    if (mounted) showToast('$label已复制');
  }

  Future<void> _reset() async {
    if (_resetting) return;
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('重置邀请码？'),
        content: const Text('旧邀请码会立即失效，已分享的链接也不能继续注册。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('重置')),
        ],
      ),
    );
    if (accepted != true || !mounted) return;
    setState(() { _resetting = true; _error = null; });
    try {
      final response = await http.post(
        (await _server()).resolve('/api/account/invite/reset'),
        headers: _headers,
        body: jsonEncode({'request_id': 'desktop-${DateTime.now().microsecondsSinceEpoch}'}),
      );
      final body = _body(response);
      if ((response.statusCode != 200 && response.statusCode != 201) || body == null) {
        throw FormatException(body?['error']?.toString() ?? '重置未收到服务端回执');
      }
      if (!mounted) return;
      setState(() {
        _code = body['code']?.toString() ?? body['invite_code']?.toString();
        _link = body['link']?.toString() ?? body['invite_link']?.toString();
        _invitedCount = _int(body['invited_count']);
        _earnedPoints = _int(body['earned_points']);
      });
      showToast('新邀请码已生效，旧邀请码已停用');
    } catch (e) {
      if (mounted) setState(() { _error = e.toString().replaceFirst('FormatException: ', ''); _code = null; _link = null; });
    } finally {
      if (mounted) setState(() => _resetting = false);
    }
  }

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final loggedIn = MuMuDeskCredential.currentLogin != null;
    final progress = _usageSeconds == null ? null : (_usageSeconds! / 600).clamp(0.0, 1.0).toDouble();
    return MuMuSettingsCard(
      icon: Icons.card_giftcard_rounded,
      title: '邀请码与奖励',
      subtitle: loggedIn ? '邀请码和奖励进度均来自服务端。' : '登录后查看邀请码和奖励进度。',
      trailing: IconButton(onPressed: _loading || !loggedIn ? null : _refresh, icon: const Icon(Icons.refresh_rounded, size: 18)),
      children: [
        if (!loggedIn)
          Text('未登录，客户端不会生成本地邀请码或奖励。', style: muMuText(fontSize: 12, color: MuMuPalette.inkMuted))
        else ...[
          if (_error != null) Text(_error!, style: muMuText(fontSize: 11.5, color: MuMuPalette.coral)),
          Row(children: [
            Expanded(child: _valueTile('邀请码', _code ?? '未知')),
            const SizedBox(width: 10),
            Expanded(child: _valueTile('已邀请', _invitedCount == null ? '未知' : '${_invitedCount!} 人')),
            const SizedBox(width: 10),
            Expanded(child: _valueTile('已赚积分', _earnedPoints == null ? '未知' : '${_earnedPoints!} 分')),
          ]),
          const SizedBox(height: 10),
          if (_code != null || _link != null)
            Wrap(spacing: 8, runSpacing: 8, children: [
              if (_code != null) OutlinedButton.icon(onPressed: () => _copy(_code!, '邀请码'), icon: const Icon(Icons.copy_rounded, size: 16), label: const Text('复制邀请码')),
              if (_link != null) OutlinedButton.icon(onPressed: () => _copy(_link!, '邀请链接'), icon: const Icon(Icons.link_rounded, size: 16), label: const Text('复制邀请链接')),
              OutlinedButton.icon(onPressed: _resetting ? null : _reset, icon: const Icon(Icons.autorenew_rounded, size: 16), label: const Text('重置邀请码')),
            ])
          else
            Text('服务端尚未返回可用邀请码。', style: muMuText(fontSize: 11.5, color: MuMuPalette.inkMuted)),
          const Divider(height: 24, color: MuMuPalette.border),
          Text('真实使用奖励进度', style: muMuText(fontSize: 13, fontWeight: FontWeight.w700)),
          const SizedBox(height: 5),
          if (progress == null)
            Text('使用时长未知，等待服务端回执。', style: muMuText(fontSize: 11.5, color: MuMuPalette.inkMuted))
          else ...[
            LinearProgressIndicator(value: progress, minHeight: 7, borderRadius: BorderRadius.circular(7), color: MuMuPalette.teal, backgroundColor: MuMuPalette.mint),
            const SizedBox(height: 5),
            Text('${_usageSeconds! > 600 ? 600 : _usageSeconds!} / 600 秒${_rewardPoints == null ? '' : ' · 奖励 $_rewardPoints 分'}${_usageStatus == null ? '' : ' · $_usageStatus'}', style: muMuText(fontSize: 11.5, color: MuMuPalette.inkMuted)),
          ],
          const SizedBox(height: 6),
          Text('奖励是否到账只看服务端状态，客户端不会提前显示或自行发放积分。', style: muMuText(fontSize: 11, color: MuMuPalette.inkMuted, height: 1.35)),
        ],
      ],
    );
  }

  Widget _valueTile(String label, String value) => Container(
        padding: const EdgeInsets.all(11),
        decoration: BoxDecoration(color: MuMuPalette.cream, borderRadius: BorderRadius.circular(12)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label, style: muMuText(fontSize: 11, color: MuMuPalette.inkMuted)),
          const SizedBox(height: 4),
          Text(value, maxLines: 1, overflow: TextOverflow.ellipsis, style: muMuText(fontSize: 15, fontWeight: FontWeight.w800)),
        ]),
      );
}
