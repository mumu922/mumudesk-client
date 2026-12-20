import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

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
  static const _scheduleKey = 'mumudesk-contributor-schedule';
  static const _endpointKey = 'mumudesk-contributor-endpoint';
  static const _publicKeyKey = 'mumudesk-contributor-public-key';
  static const _regionKey = 'mumudesk-contributor-region';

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
  double? _probeRttMs;
  double? _probeKbps;
  String? _probeScope;
  DateTime? _lastHeartbeat;
  int _heartbeatSequence = 0;
  Timer? _statusTimer;
  Set<int> _weekdays = {1, 2, 3, 4, 5};
  TimeOfDay _startTime = const TimeOfDay(hour: 9, minute: 0);
  TimeOfDay _endTime = const TimeOfDay(hour: 22, minute: 0);
  late final TextEditingController _upload;
  late final TextEditingController _monthly;
  late final TextEditingController _cpu;
  late final TextEditingController _endpoint;
  late final TextEditingController _publicKey;
  late final TextEditingController _region;

  bool get _loggedIn => MuMuDeskCredential.currentLogin != null;
  bool get _live => _source == 'live';
  bool get _isolated => _source == 'local-isolated';
  bool get _canEdit => (_live || _isolated) && !_busy && _loggedIn;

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
    _endpoint = TextEditingController(text: bind.mainGetLocalOption(key: _endpointKey));
    _publicKey = TextEditingController(text: bind.mainGetLocalOption(key: _publicKeyKey));
    _region = TextEditingController(text: bind.mainGetLocalOption(key: _regionKey));
    final savedSchedule = bind.mainGetLocalOption(key: _scheduleKey);
    if (savedSchedule.isNotEmpty) {
      try {
        _readSchedule(jsonDecode(savedSchedule));
      } catch (_) {
        // Keep the safe weekday/time defaults when a local preference is stale.
      }
    }
    unawaited(_refresh());
    // The service owns the heartbeat. Poll its signed status so a missed
    // heartbeat or directory removal is visible to the user.
    _statusTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (_busy) return;
      unawaited(_enabled && (_live || _isolated) ? _sendHeartbeat() : _refresh());
    });
  }

  @override
  void dispose() {
    _statusTimer?.cancel();
    _upload.dispose();
    _monthly.dispose();
    _cpu.dispose();
    _endpoint.dispose();
    _publicKey.dispose();
    _region.dispose();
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

  void _readProbe(dynamic value) {
    if (value is! Map) return;
    final rtt = value['rtt_ms'];
    final kbps = value['measured_kbps'];
    _probeRttMs = rtt is num ? rtt.toDouble() : null;
    _probeKbps = kbps is num ? kbps.toDouble() : null;
    _probeScope = value['probe_scope'] is String ? value['probe_scope'] as String : null;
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
        _source = body['source']?.toString() == 'local-isolated'
            ? 'local-isolated'
            : 'live';
        _error = null;
        _revision = body['revision'] is int ? body['revision'] as int : null;
        _enabled = body['enabled'] == true;
        _effective = body['effective']?.toString() ?? body['status']?.toString() ?? 'unknown';
        _todayBytes = body['today_bytes'] is int ? body['today_bytes'] as int : null;
        _monthBytes = body['month_bytes'] is int ? body['month_bytes'] as int : null;
        _todayPoints = body['today_points'] is int ? body['today_points'] as int : null;
        _monthPoints = body['month_points'] is int ? body['month_points'] as int : null;
        _activeUsers = body['active_users'] is int ? body['active_users'] as int : null;
        _readProbe(body['probe'] ?? body['last_probe']);
        if (body['endpoint'] is String) _endpoint.text = body['endpoint'] as String;
        if (body['public_key'] is String) _publicKey.text = body['public_key'] as String;
        if (body['region'] is String) _region.text = body['region'] as String;
        _readSchedule(body['schedule']);
        if (body['schedule'] is Map) {
          unawaited(bind.mainSetLocalOption(
              key: _scheduleKey, value: jsonEncode(body['schedule'])));
        }
        final heartbeat = body['last_heartbeat_at'];
        _lastHeartbeat = heartbeat is int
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

  Future<void> _sendHeartbeat() async {
    if (!_loggedIn || !_enabled || !(_live || _isolated)) return;
    try {
      final response = await http.post(
        (await _server()).resolve('/api/contributor/heartbeat'),
        headers: _headers,
        body: jsonEncode({
          'request_id': 'desktop-heartbeat-${DateTime.now().microsecondsSinceEpoch}',
          'sequence': ++_heartbeatSequence,
          'observed_at': DateTime.now().millisecondsSinceEpoch ~/ 1000,
          'active_count': _activeUsers ?? 0,
        }),
      );
      final body = _json(response);
      if (response.statusCode != 200 || body == null) {
        throw FormatException(body?['error']?.toString() ?? '心跳未收到服务端回执');
      }
      if (!mounted) return;
      setState(() {
        _source = body['source']?.toString() == 'local-isolated' ? 'local-isolated' : 'live';
        _error = null;
        _revision = body['revision'] is int ? body['revision'] as int : _revision;
        _effective = body['effective']?.toString() ?? body['status']?.toString() ?? 'unknown';
        final heartbeat = body['last_heartbeat_at'];
        _lastHeartbeat = heartbeat is int ? DateTime.fromMillisecondsSinceEpoch(heartbeat * 1000) : null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _source = 'unknown';
        _effective = 'unknown';
        _error = e.toString().replaceFirst('FormatException: ', '');
      });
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

  String _time(TimeOfDay value) =>
      '${value.hour.toString().padLeft(2, '0')}:${value.minute.toString().padLeft(2, '0')}';

  String get _scheduleLabel {
    if (_weekdays.length == 7) return '每天 ${_time(_startTime)}–${_time(_endTime)}';
    if (_weekdays.length == 5 && _weekdays.containsAll({1, 2, 3, 4, 5})) {
      return '工作日 ${_time(_startTime)}–${_time(_endTime)}';
    }
    const labels = ['一', '二', '三', '四', '五', '六', '日'];
    final days = _weekdays.toList()..sort();
    return '${days.map((d) => labels[d - 1]).join('、')} ${_time(_startTime)}–${_time(_endTime)}';
  }

  Map<String, dynamic> get _schedule => {
        'timezone': 'Asia/Shanghai',
        'windows': [
          {
            'weekdays': (_weekdays.toList()..sort()),
            'start': _time(_startTime),
            'end': _time(_endTime),
          }
        ],
      };

  void _readSchedule(dynamic value) {
    if (value is! Map) return;
    final windows = value['windows'];
    if (windows is! List || windows.isEmpty || windows.first is! Map) return;
    final window = Map<String, dynamic>.from(windows.first as Map);
    final days = (window['weekdays'] as List?)
        ?.whereType<num>()
        .map((v) => v.toInt())
        .where((v) => v >= 1 && v <= 7)
        .toSet();
    TimeOfDay parse(dynamic raw, TimeOfDay fallback) {
      final parts = raw?.toString().split(':') ?? const <String>[];
      if (parts.length != 2) return fallback;
      final hour = int.tryParse(parts[0]);
      final minute = int.tryParse(parts[1]);
      if (hour == null || minute == null || hour > 23 || minute > 59) return fallback;
      return TimeOfDay(hour: hour, minute: minute);
    }
    if (days != null && days.isNotEmpty) _weekdays = days;
    _startTime = parse(window['start'], _startTime);
    _endTime = parse(window['end'], _endTime);
  }

  Future<void> _editSchedule() async {
    if (!_canEdit) return;
    final days = Set<int>.from(_weekdays);
    var start = _startTime;
    var end = _endTime;
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('可用时段'),
          content: SizedBox(
            width: 360,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Wrap(spacing: 4, children: [
                for (var day = 1; day <= 7; day++)
                  FilterChip(
                    label: Text(['一', '二', '三', '四', '五', '六', '日'][day - 1]),
                    selected: days.contains(day),
                    onSelected: (on) => setDialogState(() => on ? days.add(day) : days.remove(day)),
                  ),
              ]),
              const SizedBox(height: 12),
              Row(children: [
                Expanded(child: OutlinedButton.icon(
                  icon: const Icon(Icons.schedule, size: 16),
                  label: Text('开始 ${_time(start)}'),
                  onPressed: () async {
                    final picked = await showTimePicker(context: context, initialTime: start);
                    if (picked != null) setDialogState(() => start = picked);
                  },
                )),
                const SizedBox(width: 8),
                Expanded(child: OutlinedButton.icon(
                  icon: const Icon(Icons.schedule, size: 16),
                  label: Text('结束 ${_time(end)}'),
                  onPressed: () async {
                    final picked = await showTimePicker(context: context, initialTime: end);
                    if (picked != null) setDialogState(() => end = picked);
                  },
                )),
              ]),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('取消')),
            FilledButton(onPressed: days.isEmpty ? null : () => Navigator.pop(context, true), child: const Text('应用')),
          ],
        ),
      ),
    );
    if (accepted == true && mounted) {
      setState(() {
        _weekdays = days;
        _startTime = start;
        _endTime = end;
      });
      await bind.mainSetLocalOption(key: _scheduleKey, value: jsonEncode(_schedule));
    }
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
            'schedule': _schedule,
            'endpoint': _endpoint.text.trim(),
            'public_key': _publicKey.text.trim(),
            'region': _region.text.trim(),
            'revision': _revision,
            'request_id': 'desktop-${DateTime.now().microsecondsSinceEpoch}',
          }));
      final body = _json(response);
      if (response.statusCode == 202) {
        if (mounted) setState(() {
          _enabled = enabled;
          _effective = 'starting';
          _source = body?['source']?.toString() == 'local-isolated'
              ? 'local-isolated'
              : 'live';
        });
        await bind.mainSetLocalOption(key: _enabledKey, value: enabled ? 'Y' : 'N');
        await bind.mainSetLocalOption(key: _uploadKey, value: '$upload');
        await bind.mainSetLocalOption(key: _monthlyKey, value: '$monthly');
        await bind.mainSetLocalOption(key: _cpuKey, value: '$cpu');
        await bind.mainSetLocalOption(key: _endpointKey, value: _endpoint.text.trim());
        await bind.mainSetLocalOption(key: _publicKeyKey, value: _publicKey.text.trim());
        await bind.mainSetLocalOption(key: _regionKey, value: _region.text.trim());
        await bind.mainSetLocalOption(key: _scheduleKey, value: jsonEncode(_schedule));
        showToast(enabled ? '贡献请求已排队，等待服务端上线回执' : '停止请求已排队，等待摘除回执');
        return;
      }
      if (response.statusCode != 200 || body == null) {
        if (response.statusCode == 409) {
          await _refresh();
          throw const FormatException('贡献配置已变化，已刷新服务端版本，请重新确认后保存');
        }
        throw FormatException(body?['error']?.toString() ?? '服务端未确认配置');
      }
      if (!mounted) return;
      setState(() {
        _source = body?['source']?.toString() == 'local-isolated'
            ? 'local-isolated'
            : 'live';
        _enabled = body['enabled'] == true;
        _effective = body['effective']?.toString() ?? body['status']?.toString() ?? 'unknown';
        _revision = body['revision'] is int ? body['revision'] as int : _revision;
      });
      await bind.mainSetLocalOption(key: _enabledKey, value: enabled ? 'Y' : 'N');
      await bind.mainSetLocalOption(key: _uploadKey, value: '$upload');
      await bind.mainSetLocalOption(key: _monthlyKey, value: '$monthly');
      await bind.mainSetLocalOption(key: _cpuKey, value: '$cpu');
      await bind.mainSetLocalOption(key: _endpointKey, value: _endpoint.text.trim());
      await bind.mainSetLocalOption(key: _publicKeyKey, value: _publicKey.text.trim());
      await bind.mainSetLocalOption(key: _regionKey, value: _region.text.trim());
      await bind.mainSetLocalOption(key: _scheduleKey, value: jsonEncode(_schedule));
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
      final probe = await _probe();
      final response = await http.post((await _server()).resolve('/api/contributor/self-test'), headers: _headers, body: jsonEncode({
        'request_id': 'desktop-${DateTime.now().microsecondsSinceEpoch}',
        'probe': probe,
      }));
      final body = _json(response);
      if (response.statusCode != 200 || body == null) throw const FormatException('自测未收到服务端回执');
      if (mounted) setState(() {
        _error = null;
        _source = body?['source']?.toString() == 'local-isolated'
            ? 'local-isolated'
            : 'live';
        _effective = body?['effective']?.toString() ?? body?['status']?.toString() ?? _effective;
        _revision = body?['revision'] is int ? body!['revision'] as int : _revision;
        _readProbe(body['probe'] ?? body['last_probe']);
      });
      showToast('自测回执已收到，只有目录发布后才会显示在线');
    } catch (e) {
      if (mounted) setState(() { _source = 'unknown'; _error = e.toString().replaceFirst('FormatException: ', ''); });
    } finally { if (mounted) setState(() => _busy = false); }
  }

  Future<Map<String, dynamic>> _probe() async {
    final raw = _endpoint.text.trim();
    if (raw.isEmpty) {
      if (_isolated) return _loopbackProbe();
      throw const FormatException('未收到服务端 endpoint，不能开始自测');
    }
    final uri = Uri.parse(raw.contains('://') ? raw : 'tcp://$raw');
    final port = uri.hasPort ? uri.port : 21117;
    final host = uri.host;
    if (host.isEmpty || port < 1 || port > 65535) {
      throw const FormatException('endpoint 格式无效，不能开始自测');
    }
    final started = DateTime.now().microsecondsSinceEpoch;
    final socket = await Socket.connect(host, port, timeout: const Duration(seconds: 3));
    await socket.close();
    final elapsed = (DateTime.now().microsecondsSinceEpoch - started) / 1000.0;
    return {
      'rtt_ms': double.parse(elapsed.toStringAsFixed(2)),
      'measured_kbps': null,
      'probe_scope': (host == '127.0.0.1' || host == '::1' || host == 'localhost') ? 'loopback' : 'real',
    };
  }

  Future<Map<String, dynamic>> _loopbackProbe() async {
    final payload = Uint8List(64 * 1024);
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final received = Completer<int>();
    unawaited(() async {
      try {
        final peer = await server.first;
        var count = 0;
        await for (final chunk in peer) {
          count += chunk.length;
          if (count >= payload.length) {
            if (!received.isCompleted) received.complete(count);
            await peer.close();
            break;
          }
        }
      } catch (error) {
        if (!received.isCompleted) received.completeError(error);
      }
    }());
    final started = DateTime.now().microsecondsSinceEpoch;
    final client = await Socket.connect(InternetAddress.loopbackIPv4, server.port,
        timeout: const Duration(seconds: 3));
    try {
      client.add(payload);
      await client.flush();
      final count = await received.future.timeout(const Duration(seconds: 3));
      final elapsed = (DateTime.now().microsecondsSinceEpoch - started) / 1000.0;
      final seconds = elapsed / 1000.0;
      return {
        'rtt_ms': double.parse(elapsed.toStringAsFixed(2)),
        'measured_kbps': double.parse((count * 8.0 / seconds / 1000.0).toStringAsFixed(2)),
        'probe_scope': 'loopback',
      };
    } finally {
      await client.close();
      await server.close();
    }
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
          Text(_live ? 'Lux 服务端回执' : _isolated ? '本地隔离回执' : '状态未知', style: muMuText(fontSize: 11, color: MuMuPalette.inkMuted)),
          const Spacer(),
          if (_busy) const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2)),
        ]),
        if (_lastHeartbeat != null) Text('最近心跳 ${_lastHeartbeat!.toLocal().toString().substring(0, 16)}', style: muMuText(fontSize: 11, color: MuMuPalette.inkMuted)),
        if (_error != null) Text(_error!, style: muMuText(fontSize: 11.5, color: MuMuPalette.coral)),
        const SizedBox(height: 10),
        Wrap(spacing: 14, runSpacing: 6, children: [
          Text('今日流量：${_number(_todayBytes, '字节')}', style: muMuText(fontSize: 12)),
          Text('本月流量：${_number(_monthBytes, '字节')}', style: muMuText(fontSize: 12)),
          Text('今日积分：${_number(_todayPoints, '分')}', style: muMuText(fontSize: 12)),
          Text('本月积分：${_number(_monthPoints, '分')}', style: muMuText(fontSize: 12)),
          Text('当前使用人数：${_activeUsers?.toString() ?? '未知'}', style: muMuText(fontSize: 12)),
        ]),
        const SizedBox(height: 6),
        Text(
          _probeScope == null
              ? '最近自测：未知'
              : '最近自测：${_probeRttMs?.toStringAsFixed(2) ?? '未知'} ms · '
                  '${_probeKbps?.toStringAsFixed(2) ?? '未知'} kbps · '
                  '范围 ${_probeScope == 'real' ? '真实节点' : _probeScope == 'loopback' ? '本机回环' : _probeScope}',
          style: muMuText(fontSize: 12, color: MuMuPalette.inkMuted),
        ),
        const Divider(height: 22, color: MuMuPalette.border),
        _limitRow('上行带宽上限（Mbps，0=服务端上限）', _upload),
        _limitRow('每月流量上限（字节，0=服务端上限）', _monthly),
        _limitRow('CPU 上限（百分比，0=服务端上限）', _cpu),
        _textRow('节点 endpoint', _endpoint, '由服务端确认可达地址，用户不能自填中转节点'),
        _textRow('节点公钥', _publicKey, '只显示服务端登记的设备公钥，不提交私钥'),
        _textRow('地区', _region, '由服务端登记，用于目录展示和选路'),
        _scheduleRow(),
        const SizedBox(height: 8),
        Wrap(spacing: 8, children: [
          OutlinedButton.icon(onPressed: _canEdit ? _selfTest : null, icon: const Icon(Icons.speed_rounded, size: 16), label: const Text('开始自测')),
          ElevatedButton(onPressed: _canEdit ? () => _save(enabled: _enabled) : null, child: const Text('保存限制')),
        ]),
        const SizedBox(height: 5),
        Text(_live
            ? '积分、在线状态和心跳只采用 Lux 回执。'
            : _isolated
                ? '本地隔离回执，仅用于客户端状态机验证，不代表生产节点或积分。'
                : '当前为未知状态，接口未部署或未登录，保存和自测已禁用。',
            style: muMuText(fontSize: 11, color: MuMuPalette.inkMuted, height: 1.4)),
      ],
    );
  }

  Widget _limitRow(String label, TextEditingController controller) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Row(children: [
          Expanded(child: Text(label, style: muMuText(fontSize: 12.5))),
          SizedBox(width: 130, child: TextField(controller: controller, enabled: _canEdit, keyboardType: TextInputType.number, decoration: const InputDecoration(isDense: true, border: OutlineInputBorder()))),
        ]),
      );

  Widget _textRow(String label, TextEditingController controller, String hint) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Row(children: [
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: muMuText(fontSize: 12.5)),
            Text(hint, style: muMuText(fontSize: 10.5, color: MuMuPalette.inkMuted)),
          ])),
          SizedBox(width: 250, child: TextField(controller: controller, enabled: _canEdit, readOnly: true, decoration: const InputDecoration(isDense: true, border: OutlineInputBorder()))),
        ]),
      );

  Widget _scheduleRow() => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Row(children: [
          Expanded(child: Text('可用时段（北京时间）', style: muMuText(fontSize: 12.5))),
          Text(_scheduleLabel, style: muMuText(fontSize: 12, color: MuMuPalette.inkMuted)),
          const SizedBox(width: 8),
          OutlinedButton(onPressed: _canEdit ? _editSchedule : null, child: const Text('设置')),
        ]),
      );
}
