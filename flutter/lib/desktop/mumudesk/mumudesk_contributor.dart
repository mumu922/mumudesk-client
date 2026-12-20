import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart' show bind, showToast;
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/utils/http_service.dart' as http;
import 'package:flutter_hbb/utils/mumudesk_credentials.dart';

import 'mumudesk_theme.dart';

/// Contributor relay controls. The card never invents online state or points.
/// A missing Lux endpoint is shown as unknown and disables mutating controls.
class MuMuContributorCard extends StatefulWidget {
  const MuMuContributorCard({super.key});

  @override
  State<MuMuContributorCard> createState() => _MuMuContributorCardState();
}

class _MuMuContributorCardState extends State<MuMuContributorCard> {
  static const _enabledKey = 'mumudesk-contributor-enabled';
  static const _uploadKey = 'mumudesk-contributor-upload-mbps';
  static const _monthlyKey = 'mumudesk-contributor-monthly-bytes';
  static const _cpuKey = 'mumudesk-contributor-cpu-percent';

  bool _enabled = false;
  bool _busy = false;
  String _effective = 'unknown';
  String _source = 'unknown';
  String? _error;
  int? _revision;
  int? _todayBytes;
  int? _monthBytes;
  int? _todayPoints;
  int? _monthPoints;
  int? _activeUsers;
  DateTime? _heartbeat;
  late final TextEditingController _upload;
  late final TextEditingController _monthly;
  late final TextEditingController _cpu;

  bool get _loggedIn => MuMuDeskCredential.currentLogin != null;
  bool get _live => _source == 'live';
  bool get _canEdit => _live && !_busy && _loggedIn;

  @override
  void initState() {
    super.initState();
    _enabled = bind.mainGetLocalOption(key: _enabledKey) == 'Y';
    _upload = TextEditingController(
        text: bind.mainGetLocalOption(key: _uploadKey).isEmpty
            ? '0'
            : bind.mainGetLocalOption(key: _uploadKey));
    _monthly = TextEditingController(
        text: bind.mainGetLocalOption(key: _monthlyKey).isEmpty
            ? '0'
            : bind.mainGetLocalOption(key: _monthlyKey));
    _cpu = TextEditingController(
        text: bind.mainGetLocalOption(key: _cpuKey).isEmpty
            ? '0'
            : bind.mainGetLocalOption(key: _cpuKey));
    unawaited(_refresh());
  }

  @override
  void dispose() {
    _upload.dispose();
    _monthly.dispose();
    _cpu.dispose();
    super.dispose();
  }

  Map<String, dynamic>? _json(http.Response response) {
    try {
      final value = jsonDecode(utf8.decode(response.bodyBytes));
      return value is Map ? Map<String, dynamic>.from(value) : null;
    } catch (_) {
      return null;
    }
  }

  Future<Uri> _server() async {
    final server = Uri.parse(await bind.mainGetApiServer());
    if (server.scheme != 'https' &&
        !(server.scheme == 'http' && server.host == '127.0.0.1')) {
      throw const FormatException('贡献节点接口需要 HTTPS 连接');
    }
    return server;
  }

  Map<String, String> get _headers => {
        'Content-Type': 'application/json',
        'Authorization':
            'Bearer ${bind.mainGetLocalOption(key: 'access_token')}',
      };

  Future<void> _refresh() async {
    if (!_loggedIn) {
      if (mounted) setState(() { _source = 'unknown'; _error = '登录后才能读取贡献节点状态'; });
      return;
    }
    try {
      final response = await http.get((await _server()).resolve('/api/contributor/me'), headers: _headers);
      final body = _json(response);
      if (response.statusCode == 404) {
        throw const FormatException('Lux 尚未提供贡献节点接口');
      }
      if (response.statusCode != 200 || body == null) {
        throw FormatException(body?['error']?.toString() ?? '贡献状态读取失败');
      }
      if (!mounted) return;
      setState(() {
        _source = 'live';
        _error = null;
        _revision = body['revision'] is int ? body['revision'] as int : null;
        _enabled = body['enabled'] == true;
        _effective = body['effective']?.toString() ?? body['status']?.toString() ?? 'unknown';
        _todayBytes = body['today_bytes'] is int ? body['today_bytes'] as int : null;
        _monthBytes = body['month_bytes'] is int ? body['month_bytes'] as int : null;
        _todayPoints = body['today_points'] is int ? body['today_points'] as int : null;
        _monthPoints = body['month_points'] is int ? body['month_points'] as int : null;
        _activeUsers = body['active_users'] is int ? body['active_users'] as int : null;
        final heartbeat = body['last_heartbeat_at'];
        _heartbeat = heartbeat is int
            ? DateTime.fromMillisecondsSinceEpoch(heartbeat * 1000)
            : null;
        final limits = body['limits'];
        if (limits is Map) {
          if (limits['upload_limit_mbps'] is int) _upload.text = '${limits['upload_limit_mbps']}';
          if (limits['monthly_limit_bytes'] is int) _monthly.text = '${limits['monthly_limit_bytes']}';
          if (limits['cpu_limit_percent'] is int) _cpu.text = '${limits['cpu_limit_percent']}';
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() { _source = 'unknown'; _effective = 'unknown'; _error = e.toString().replaceFirst('FormatException: ', ''); });
    }
  }

  int? _integer(TextEditingController controller, String label) {
    final value = int.tryParse(controller.text.trim());
    if (value == null || value < 0) {
      showToast('$label必须是非负整数');
      return null;
    }
    return value;
  }

  Future<void> _save({required bool enabled}) async {
    if (!_canEdit) {
      showToast(_loggedIn ? '贡献接口未连接，当前状态未知' : '请先登录账号');
      return;
    }
    final upload = _integer(_upload, '上行带宽');
    final monthly = _integer(_monthly, '月流量上限');
    final cpu = _integer(_cpu, 'CPU上限');
    if (upload == null || monthly == null || cpu == null) return;
    setState(() { _busy = true; _error = null; });
    try {
      final response = await http.put((await _server()).resolve('/api/contributor/me'),
          headers: _headers,
          body: jsonEncode({
            'enabled': enabled,
            'upload_limit_mbps': upload,
            'monthly_limit_bytes': monthly,
            'cpu_limit_percent': cpu,
            'revision': _revision,
            'request_id': 'desktop-${DateTime.now().microsecondsSinceEpoch}',
          }));
      final body = _json(response);
      if (response.statusCode == 202) {
        if (mounted) setState(() { _enabled = enabled; _effective = 'starting'; _source = 'live'; });
        await bind.mainSetLocalOption(key: _enabledKey, value: enabled ? 'Y' : 'N');
        showToast(enabled ? '贡献请求已排队，等待服务端上线回执' : '停止请求已排队，等待摘除回执');
        return;
      }
      if (response.statusCode != 200 || body == null) {
        throw FormatException(body?['error']?.toString() ?? '服务端未确认配置');
      }
      if (!mounted) return;
      setState(() {
        _source = 'live';
        _enabled = body['enabled'] == true;
        _effective = body['effective']?.toString() ?? body['status']?.toString() ?? 'unknown';
        _revision = body['revision'] is int ? body['revision'] as int : _revision;
      });
      await bind.mainSetLocalOption(key: _enabledKey, value: enabled ? 'Y' : 'N');
      await _refresh();
    } catch (e) {
      if (mounted) setState(() { _source = 'unknown'; _effective = 'unknown'; _error = e.toString().replaceFirst('FormatException: ', ''); });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _selfTest() async {
    if (!_canEdit) { showToast('服务端状态未知，不能开始自测'); return; }
    setState(() => _busy = true);
    try {
      final response = await http.post((await _server()).resolve('/api/contributor/self-test'), headers: _headers, body: jsonEncode({'request_id': 'desktop-${DateTime.now().microsecondsSinceEpoch}'}));
      final body = _json(response);
      if (response.statusCode != 200 || body == null) throw const FormatException('自测未收到服务端回执');
      if (mounted) setState(() { _error = null; _source = 'live'; });
      showToast('自测回执已收到，只有目录发布后才会显示在线');
    } catch (e) {
      if (mounted) setState(() { _source = 'unknown'; _error = e.toString().replaceFirst('FormatException: ', ''); });
    } finally { if (mounted) setState(() => _busy = false); }
  }

  String _statusLabel() => switch (_effective) {
        'online' => '在线（服务端已确认）',
        'starting' => '正在自测与申请上线',
        'limited' => '在线但受限',
        'offline' => '离线（心跳或目录已摘除）',
        'frozen' => '已冻结',
        'stopped' => '已停止（服务端已确认）',
        _ => '状态未知',
      };

  String _number(int? value, String unit) => value == null ? '未知' : '$value $unit';

  @override
  Widget build(BuildContext context) {
    final statusColor = _effective == 'online' ? MuMuPalette.online : MuMuPalette.amber;
    return MuMuSettingsCard(
      icon: Icons.volunteer_activism_outlined,
      title: '贡献节点',
      subtitle: '自愿贡献本机中转能力。关闭后停止新连接并摘除目录。',
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        IconButton(onPressed: _busy ? null : _refresh, tooltip: '刷新贡献状态', icon: const Icon(Icons.refresh_rounded, size: 18)),
        Switch(value: _enabled, onChanged: _busy ? null : (value) => _save(enabled: value)),
      ]),
      children: [
        Row(children: [
          Icon(Icons.circle, size: 11, color: statusColor),
          const SizedBox(width: 8),
          Text(_statusLabel(), style: muMuText(fontSize: 13, fontWeight: FontWeight.w700)),
          const SizedBox(width: 10),
          Text(_source == 'live' ? '服务端回执' : '状态未知', style: muMuText(fontSize: 11, color: MuMuPalette.inkMuted)),
          const Spacer(),
          if (_busy) const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2)),
        ]),
        if (_heartbeat != null) Text('最近心跳 ${_heartbeat!.toLocal().toString().substring(0, 16)}', style: muMuText(fontSize: 11, color: MuMuPalette.inkMuted)),
        if (_error != null) Text(_error!, style: muMuText(fontSize: 11.5, color: MuMuPalette.coral)),
        const SizedBox(height: 10),
        Wrap(spacing: 14, runSpacing: 6, children: [
          Text('今日流量：${_number(_todayBytes, '字节')}', style: muMuText(fontSize: 12)),
          Text('本月流量：${_number(_monthBytes, '字节')}', style: muMuText(fontSize: 12)),
          Text('今日积分：${_number(_todayPoints, '分')}', style: muMuText(fontSize: 12)),
          Text('本月积分：${_number(_monthPoints, '分')}', style: muMuText(fontSize: 12)),
          Text('当前使用人数：${_activeUsers?.toString() ?? '未知'}', style: muMuText(fontSize: 12)),
        ]),
        const Divider(height: 22, color: MuMuPalette.border),
        _limitRow('上行带宽上限（Mbps，0=服务端上限）', _upload),
        _limitRow('每月流量上限（字节，0=服务端上限）', _monthly),
        _limitRow('CPU 上限（百分比，0=服务端上限）', _cpu),
        const SizedBox(height: 8),
        Wrap(spacing: 8, children: [
          OutlinedButton.icon(onPressed: _canEdit ? _selfTest : null, icon: const Icon(Icons.speed_rounded, size: 16), label: const Text('开始自测')),
          ElevatedButton(onPressed: _canEdit ? () => _save(enabled: _enabled) : null, child: const Text('保存限制')),
        ]),
        const SizedBox(height: 5),
        Text(_live ? '积分、在线状态和心跳只采用 Lux 回执。接口未部署时不显示虚构的在线或收益。' : '当前为未知状态，接口未部署或未登录，保存和自测已禁用。', style: muMuText(fontSize: 11, color: MuMuPalette.inkMuted, height: 1.4)),
      ],
    );
  }

  Widget _limitRow(String label, TextEditingController controller) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Row(children: [
          Expanded(child: Text(label, style: muMuText(fontSize: 12.5))),
          SizedBox(width: 130, child: TextField(controller: controller, enabled: _live && !_busy, keyboardType: TextInputType.number, decoration: const InputDecoration(isDense: true, border: OutlineInputBorder()))),
        ]),
      );
}
