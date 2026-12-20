import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart' show showToast;
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/utils/http_service.dart' as http;
import 'package:flutter_hbb/utils/mumudesk_credentials.dart';

import 'mumudesk_theme.dart';

/// Contributor relay controls. The card never invents online state or points.
/// A missing Lux endpoint is shown as unknown and disables mutating controls.
class MuMuContributorCard extends StatefulWidget {
  /// Return null if this device is not running the named relay. A remote
  /// active_users snapshot must never be echoed back as a local measurement.
  final Future<int?> Function(String nodeId)? readActiveCount;

  const MuMuContributorCard({super.key, this.readActiveCount});

  @override
  State<MuMuContributorCard> createState() => _MuMuContributorCardState();
}

class _MuMuContributorCardState extends State<MuMuContributorCard> {
  Map<String, dynamic> _receipt = const {};
  String? _login;
  String? _notice;
  String? _error;
  bool _busy = false;
  int? _draftRevision;
  bool _ownDevice = false;
  double? _probeRttMs;
  double? _probeKbps;
  String? _probeScope;
  int _heartbeatSequence = 0;
  Timer? _statusTimer;
  Timer? _expiryTimer;
  Set<int> _weekdays = {1, 2, 3, 4, 5};
  TimeOfDay _startTime = const TimeOfDay(hour: 9, minute: 0);
  TimeOfDay _endTime = const TimeOfDay(hour: 22, minute: 0);
  final _upload = TextEditingController();
  final _monthly = TextEditingController();
  final _cpu = TextEditingController();
  final _endpoint = TextEditingController();
  final _publicKey = TextEditingController();
  final _region = TextEditingController();

  bool get _current => mounted && _login != null &&
      MuMuDeskCredential.currentLogin == _login;
  bool get _enabled => _receipt['enabled'] == true;
  bool get _live => _receipt['source'] == 'production';
  bool get _isolated => _receipt['source'] == 'local-isolated';
  bool get _canEdit => !_busy && _current && (_live || _isolated);
  bool get _canProbe => _isolated || (_ownDevice && _endpoint.text.isNotEmpty);
  bool get _registered => _isolated ||
      (_canProbe && _publicKey.text.isNotEmpty && _region.text.isNotEmpty);
  int? _value(String key) => _receipt[key] is int ? _receipt[key] as int : null;
  DateTime? _timeStamp(String key) {
    final seconds = _value(key);
    if (seconds == null || seconds <= 0 || seconds > 253402300799) return null;
    return DateTime.fromMillisecondsSinceEpoch(seconds * 1000);
  }

  String get _effective {
    final value = _receipt['effective'];
    final status = value is String && value.isNotEmpty ? value : _receipt['status'];
    if (status == 'stopped' && _enabled) return 'unknown';
    if (status == 'online' || status == 'limited') {
      final last = _timeStamp('last_heartbeat_at');
      final until = _timeStamp('online_until');
      if (!_enabled || value == false || last == null || until == null ||
          !until.isAfter(last)) return 'unknown';
      final now = DateTime.now();
      if (!until.isAfter(now) ||
          now.difference(last) >= const Duration(minutes: 2)) return 'expired';
      if (last.isAfter(now.add(const Duration(seconds: 30)))) return 'unknown';
    }
    return status is String ? status : 'unknown';
  }

  @override
  void initState() {
    super.initState();
    unawaited(_refresh());
    _statusTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (!_busy) unawaited(_refresh(heartbeat: true));
    });
  }

  @override
  void dispose() {
    _statusTimer?.cancel();
    _expiryTimer?.cancel();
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
    final valid = value is Map && (value['probe_scope'] == 'real' ||
        value['probe_scope'] == 'loopback');
    final rtt = valid ? value['rtt_ms'] : null;
    final kbps = valid ? value['measured_kbps'] : null;
    _probeRttMs = rtt is num && rtt >= 0 ? rtt.toDouble() : null;
    _probeKbps = kbps is num && kbps >= 0 ? kbps.toDouble() : null;
    _probeScope = valid ? value['probe_scope'] as String : null;
  }

  void _clear({bool clearDraft = false}) {
    _expiryTimer?.cancel();
    _receipt = const {};
    _ownDevice = false;
    _notice = null;
    _readProbe(null);
    _endpoint.clear();
    _publicKey.clear();
    _region.clear();
    if (clearDraft) {
      _draftRevision = null;
      _heartbeatSequence = 0;
      _upload.clear();
      _monthly.clear();
      _cpu.clear();
      _weekdays = {1, 2, 3, 4, 5};
      _startTime = const TimeOfDay(hour: 9, minute: 0);
      _endTime = const TimeOfDay(hour: 22, minute: 0);
    }
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy || !mounted) return;
    final login = MuMuDeskCredential.currentLogin;
    setState(() {
      if (_login != login) _clear(clearDraft: true);
      _login = login;
      _busy = true;
      _error = null;
    });
    try {
      if (login == null) throw const FormatException('登录后才能读取贡献节点状态');
      await action();
    } catch (error) {
      if (!mounted) return;
      _clear();
      _error = error is FormatException ? error.message : '贡献状态读取失败，请刷新重试';
    } finally {
      if (mounted) {
        setState(() {
          if (login != MuMuDeskCredential.currentLogin) {
            _clear(clearDraft: true);
            _error = '登录状态已变化，请刷新贡献状态';
          }
          _busy = false;
        });
      }
    }
  }

  Future<Map<String, dynamic>> _request(
      http.HttpMethod method, String route, {Map<String, dynamic>? data}) async {
    final server = Uri.parse(await bind.mainGetApiServer());
    final local = server.host == '127.0.0.1' && server.scheme == 'http';
    if (server.userInfo.isNotEmpty ||
        (!local && server.origin != 'https://desk.521015.xyz')) {
      throw const FormatException('贡献接口地址不受信任');
    }
    final source = local ? 'local-isolated' : 'production';
    if (!_current || (_receipt.isNotEmpty && _receipt['source'] != source)) {
      throw const FormatException('登录或服务地址已变化，请刷新贡献状态');
    }
    final response = await http.HttpService().sendRequest(
      server.resolve('/api/contributor/$route'), method,
      headers: {
        'Content-Type': 'application/json',
        'Authorization': 'Bearer ${bind.mainGetLocalOption(key: 'access_token')}',
      },
      body: data == null ? null : jsonEncode({
        ...data,
        'request_id': 'desktop-${DateTime.now().microsecondsSinceEpoch}',
      }),
    );
    if (!_current) throw const FormatException('登录状态已变化，请刷新贡献状态');
    final body = _json(response);
    if (response.statusCode == 409 && (method == http.HttpMethod.put || route == 'stop')) {
      await _readStatus();
      _draftRevision = _value('revision');
      _notice = '贡献配置已变化，已更新版本并保留草稿，请重新确认后保存';
      return const {};
    }
    if (response.statusCode != 200 && response.statusCode != 202) {
      throw FormatException(body?['error']?.toString() ??
          '贡献节点请求失败（HTTP ${response.statusCode}）');
    }
    if (body == null || body['source'] != source || body['error'] != null) {
      throw const FormatException('贡献回执来源或内容无效，请刷新确认');
    }
    if (response.statusCode == 202) {
      if (method != http.HttpMethod.put && route != 'stop') {
        throw const FormatException('尚未收到贡献状态回执');
      }
      _notice = route == 'stop' ? '已申请停止，等待摘除回执' : '已提交配置，等待服务端确认';
      return const {};
    }
    return body;
  }

  Future<void> _readStatus() async {
    final body = await _request(http.HttpMethod.get, 'me');
    if (body['enabled'] is! bool || body['revision'] is! int ||
        (body['revision'] as int) < 0) {
      throw const FormatException('贡献状态缺少开关或有效版本，请刷新确认');
    }
    final uuid = await bind.mainGetUuid();
    if (!_current) return;
    if (_receipt.isNotEmpty &&
        (_receipt['source'] != body['source'] || _receipt['node_id'] != body['node_id'])) {
      _clear(clearDraft: true);
    }
    _receipt = body;
    _ownDevice = uuid.isNotEmpty && uuid == body['device_uuid'];
    _notice = body['error_code']?.toString();
    if (body['probe'] != null || body['last_probe'] != null) {
      _readProbe(body['probe'] ?? body['last_probe']);
    }
    String field(String key) => body[key] is String ? (body[key] as String).trim() : '';
    _endpoint.text = field('endpoint');
    _publicKey.text = field('public_key');
    _region.text = field('region');
    if (_draftRevision == null) {
      final limits = body['limits'];
      String limit(String key) {
        final value = body[key] ?? (limits is Map ? limits[key] : null);
        return value is int && value >= 0 ? '$value' : '';
      }
      _upload.text = limit('upload_limit_mbps');
      _monthly.text = limit('monthly_limit_bytes');
      _cpu.text = limit('cpu_limit_percent');
      _readSchedule(body['schedule']);
    }
    _expiryTimer?.cancel();
    if (_effective == 'online' || _effective == 'limited') {
      final until = _timeStamp('online_until')!;
      final expiry = _timeStamp('last_heartbeat_at')!.add(const Duration(minutes: 2));
      _expiryTimer = Timer((until.isBefore(expiry) ? until : expiry).difference(DateTime.now()),
          () { if (mounted) setState(() {}); });
    }
  }

  Future<void> _refresh({bool heartbeat = false}) => _run(() async {
    await _readStatus();
    final readCount = widget.readActiveCount;
    final id = _receipt['node_id'];
    if (!heartbeat || !_current || !_enabled || !_ownDevice ||
        readCount == null || id is! String || id.isEmpty ||
        !const {'starting', 'online', 'limited', 'offline', 'expired'}.contains(_effective)) {
      return;
    }
    final count = await readCount(id);
    if (count == null || count < 0) {
      _notice = '本机节点未返回实时连接数，未发送心跳';
      return;
    }
    await _request(http.HttpMethod.post, 'heartbeat', data: {
      'sequence': ++_heartbeatSequence,
      'observed_at': DateTime.now().millisecondsSinceEpoch ~/ 1000,
      'active_count': count,
    });
    await _readStatus();
  });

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
      if (hour == null || minute == null || hour < 0 || minute < 0 || hour > 23 || minute > 59) return fallback;
      return TimeOfDay(hour: hour, minute: minute);
    }
    if (days != null && days.isNotEmpty) _weekdays = days;
    _startTime = parse(window['start'], _startTime);
    _endTime = parse(window['end'], _endTime);
  }

  Future<void> _editSchedule() async {
    if (!_canEdit) return;
    final login = _login;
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
    if (accepted == true && _current && _login == login) {
      setState(() {
        _draftRevision ??= _value('revision');
        _weekdays = days;
        _startTime = start;
        _endTime = end;
      });
    }
  }

  Future<void> _save({required bool enabled}) async {
    if (!_canEdit) return;
    if (_enabled && !enabled) {
      return _run(() async {
        final body = await _request(http.HttpMethod.post, 'stop', data: {
          'revision': _receipt['revision'],
        });
        if (body.isEmpty) return;
        await _readStatus();
        if (_enabled || _effective != 'stopped' || body['accepting_new_sessions'] == true) {
          throw const FormatException('停止尚未确认，请刷新查看节点状态');
        }
      });
    }
    if (enabled && !_registered) return;
    final upload = _integer(_upload, '上行带宽');
    final monthly = _integer(_monthly, '月流量上限');
    final cpu = _integer(_cpu, 'CPU 上限');
    if (upload == null || monthly == null || cpu == null) return;
    if (cpu > 100) {
      showToast('CPU 上限不能超过 100%');
      return;
    }
    return _run(() async {
      final body = await _request(http.HttpMethod.put, 'me', data: {
        'enabled': enabled,
        'upload_limit_mbps': upload,
        'monthly_limit_bytes': monthly,
        'cpu_limit_percent': cpu,
        'schedule': _schedule,
        if (enabled) ...{
          'endpoint': _endpoint.text,
          'public_key': _publicKey.text,
          'region': _region.text,
        },
        'revision': _draftRevision ?? _receipt['revision'],
      });
      if (body.isEmpty) return;
      _draftRevision = null;
      await _readStatus();
      if (_enabled != enabled) {
        _notice = '节点开关尚未生效，请核对服务端状态';
      }
    });
  }

  Future<void> _selfTest() async {
    if (!_canEdit || !_enabled || !_canProbe) return;
    return _run(() async {
      final probe = await _probe();
      final body = await _request(http.HttpMethod.post, 'self-test', data: {
        'probe': probe,
      });
      final echo = body['probe'];
      if (echo is! Map || !probe.entries.every(
          (entry) => echo.containsKey(entry.key) && echo[entry.key] == entry.value)) {
        throw const FormatException('自测回执与本机实测不一致，请重试');
      }
      _readProbe(echo);
      await _readStatus();
    });
  }

  Future<Map<String, dynamic>> _probe() async {
    if (_isolated) return _loopbackProbe();
    final raw = _endpoint.text.trim();
    if (raw.isEmpty) {
      throw const FormatException('未收到服务端 endpoint，不能开始自测');
    }
    final uri = Uri.parse(raw.contains('://') ? raw : 'tcp://$raw');
    final port = uri.hasPort ? uri.port : 21117;
    final host = uri.host;
    if (uri.scheme != 'tcp' || uri.userInfo.isNotEmpty || host.isEmpty || port < 1 || port > 65535) {
      throw const FormatException('endpoint 格式无效，不能开始自测');
    }
    final timer = Stopwatch()..start();
    final socket = await Socket.connect(host, port, timeout: const Duration(seconds: 3));
    timer.stop();
    final loopback = socket.remoteAddress.isLoopback;
    socket.destroy();
    final elapsed = timer.elapsedMicroseconds / 1000.0;
    return {
      'rtt_ms': double.parse(elapsed.toStringAsFixed(2)),
      'measured_kbps': null,
      'probe_scope': loopback ? 'loopback' : 'real',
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
        'offline' => '离线（服务端已确认）',
        'expired' => '离线（心跳已过期）',
        'stopping' => '正在停止，等待摘除回执',
        'banned' => '已封禁',
        'frozen' => '已冻结',
        'stopped' => '已停止（服务端已确认）',
        _ => '状态未知',
      };

  String _number(int? value, String unit) => value == null ? '未知' : '$value $unit';

  @override
  Widget build(BuildContext context) {
    final lastHeartbeat = _timeStamp('last_heartbeat_at');
    final canConfigure = _canEdit &&
        const {'stopped', 'starting', 'offline', 'expired', 'online', 'limited'}.contains(_effective);
    final canEnable = canConfigure && _registered;
    final statusColor = _effective == 'online' ? MuMuPalette.online : MuMuPalette.amber;
    return MuMuSettingsCard(
      icon: Icons.volunteer_activism_outlined,
      title: '贡献节点',
      subtitle: '贡献会占用本机上行带宽。关闭后停止新连接并摘除目录，已有连接以服务端回执为准。',
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        IconButton(onPressed: _busy ? null : _refresh, tooltip: '刷新贡献状态', icon: const Icon(Icons.refresh_rounded, size: 18)),
        Switch(value: _enabled, onChanged: (_enabled ? _canEdit : canEnable) ? (value) => _save(enabled: value) : null),
      ]),
      children: [
        Row(children: [
          Icon(Icons.circle, size: 11, color: statusColor),
          const SizedBox(width: 8),
          Text(_statusLabel(), style: muMuText(fontSize: 13, fontWeight: FontWeight.w700)),
          const SizedBox(width: 10),
          Text(_live ? '生产回执' : _isolated ? '本地模拟' : '未确认来源', style: muMuText(fontSize: 11, color: MuMuPalette.inkMuted)),
          const Spacer(),
          if (_busy) const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2)),
        ]),
        if (lastHeartbeat != null) Text('最近心跳 ${lastHeartbeat.toLocal().toString().substring(0, 16)}', style: muMuText(fontSize: 11, color: MuMuPalette.inkMuted)),
        if (_live && !_registered)
          Text(_canProbe ? '尚未确认节点公钥和地区，无法开启贡献。' : '尚未确认本机节点身份和地址，无法开启或自测。', style: muMuText(fontSize: 11.5, color: MuMuPalette.amber)),
        if (_live && _enabled && (widget.readActiveCount == null || !_ownDevice))
          Text('未接入本机节点的实时连接数，仅刷新服务端状态，不发送心跳。', style: muMuText(fontSize: 11.5, color: MuMuPalette.amber)),
        if (_notice != null) Text(_notice!, style: muMuText(fontSize: 11.5, color: MuMuPalette.amber)),
        if (_error != null) Text(_error!, style: muMuText(fontSize: 11.5, color: MuMuPalette.coral)),
        const SizedBox(height: 10),
        Wrap(spacing: 14, runSpacing: 6, children: [
          Text('今日流量：${_number(_value('today_bytes'), '字节')}', style: muMuText(fontSize: 12)),
          Text('本月流量：${_number(_value('month_bytes'), '字节')}', style: muMuText(fontSize: 12)),
          Text('今日积分：${_number(_value('today_points'), '分')}', style: muMuText(fontSize: 12)),
          Text('本月积分：${_number(_value('month_points'), '分')}', style: muMuText(fontSize: 12)),
          Text('当前使用人数：${_effective == 'expired' ? '未知' : _value('active_users')?.toString() ?? '未知'}', style: muMuText(fontSize: 12)),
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
          OutlinedButton.icon(onPressed: canConfigure && _canProbe && _enabled ? _selfTest : null, icon: const Icon(Icons.speed_rounded, size: 16), label: const Text('开始自测')),
          ElevatedButton(onPressed: (_enabled ? canEnable : canConfigure) ? () => _save(enabled: _enabled) : null, child: const Text('保存限制')),
        ]),
        const SizedBox(height: 5),
        Text(_live
            ? '积分和节点状态来自服务端回执，心跳超过两分钟视为离线。'
            : _isolated
                ? '本地模拟 · 未连接真实服务，流量和积分仅供验证。'
                : '尚未确认节点状态，保存和自测已禁用。',
            style: muMuText(fontSize: 11, color: MuMuPalette.inkMuted, height: 1.4)),
      ],
    );
  }

  Widget _limitRow(String label, TextEditingController controller) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Row(children: [
          Expanded(child: Text(label, style: muMuText(fontSize: 12.5))),
          SizedBox(width: 130, child: TextField(controller: controller, enabled: _canEdit, onChanged: (_) => _draftRevision ??= _value('revision'), keyboardType: TextInputType.number, decoration: const InputDecoration(isDense: true, border: OutlineInputBorder()))),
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
