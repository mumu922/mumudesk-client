import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/utils/http_service.dart' as http;
import 'package:flutter_hbb/utils/mumudesk_credentials.dart';

import 'mumudesk_theme.dart';

/// Contributor relay controls. The card never invents online state or points.
/// Relay identity and reporting details remain internal to the state machine.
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
  String? _operation;
  bool _busy = false;
  int? _draftRevision;
  int _uploadLimit = 0;
  int _monthlyLimit = 0;
  int _cpuLimit = 0;
  Timer? _statusTimer;
  Timer? _expiryTimer;

  bool get _current => mounted && _login != null &&
      MuMuDeskCredential.currentLogin == _login;
  bool get _enabled => _receipt['enabled'] == true;
  bool get _live => _receipt['source'] == 'production' ||
      _receipt['source'] == 'contributor-service';
  bool get _isolated => _receipt['source'] == 'local-isolated';
  bool get _canEdit => !_busy && _current && (_live || _isolated);
  // The receipt remains internal. Enabling requires a complete server
  // identity for this device, while the card exposes only the simple switch.
  bool get _registered => _receipt['node_id'] is String &&
      (_receipt['node_id'] as String).trim().isNotEmpty &&
      _receipt['device_uuid'] is String &&
      (_receipt['device_uuid'] as String).trim().isNotEmpty;
  bool _sourceMatches(dynamic value, String expected) =>
      value == expected ||
      (expected == 'production' && value == 'contributor-service') ||
      (expected == 'local-isolated' && value == 'contributor-service');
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

  void _clear({bool clearDraft = false}) {
    _expiryTimer?.cancel();
    _receipt = const {};
    _notice = null;
    if (clearDraft) {
      _draftRevision = null;
      _uploadLimit = 0;
      _monthlyLimit = 0;
      _cpuLimit = 0;
    }
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy || !mounted) return;
    final login = MuMuDeskCredential.currentLogin;
    if (login == null) {
      setState(() {
        _login = null;
        _busy = false;
        _error = null;
        _operation = null;
      });
      return;
    }
    setState(() {
      if (_login != login) _clear(clearDraft: true);
      _login = login;
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } catch (error) {
      if (!mounted) return;
      _error = error is FormatException ? error.message : '贡献状态读取失败，请刷新重试';
    } finally {
      if (mounted) {
        setState(() {
          if (login != MuMuDeskCredential.currentLogin) {
            _clear(clearDraft: true);
            _error = '登录状态已变化，请刷新贡献状态';
          }
          _busy = false;
          _operation = null;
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
    if (!_current ||
        (_receipt.isNotEmpty && !_sourceMatches(_receipt['source'], source))) {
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
    if (body == null || !_sourceMatches(body['source'], source) || body['error'] != null) {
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
    if (!_current) return;
    if (_receipt.isNotEmpty &&
        (_receipt['source'] != body['source'] || _receipt['node_id'] != body['node_id'])) {
      _clear(clearDraft: true);
    }
    _receipt = body;
    _notice = body['error_code']?.toString();
    if (_draftRevision == null) {
      final limits = body['limits'];
      int limit(String key) {
        final value = body[key] ?? (limits is Map ? limits[key] : null);
        return value is int && value >= 0 ? value : 0;
      }
      _uploadLimit = limit('upload_limit_mbps');
      _monthlyLimit = limit('monthly_limit_bytes');
      _cpuLimit = limit('cpu_limit_percent');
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
  });

  Map<String, dynamic> get _schedule => {
        'timezone': 'Asia/Shanghai',
        'windows': [
          {
            'weekdays': [1, 2, 3, 4, 5],
            'start': '09:00',
            'end': '22:00',
          }
        ],
      };

  Future<void> _save({required bool enabled}) async {
    if (!_canEdit) return;
    if (_enabled && !enabled) {
      _operation = 'disabling';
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
    _operation = 'enabling';
    return _run(() async {
      final body = await _request(http.HttpMethod.put, 'me', data: {
        'enabled': enabled,
        'upload_limit_mbps': _uploadLimit,
        'monthly_limit_bytes': _monthlyLimit,
        'cpu_limit_percent': _cpuLimit,
        'schedule': _schedule,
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

  String _userStatusLabel() {
    if (_login == null) return '登录后即可开启贡献。';
    if (_error != null) return '暂时无法连接服务器，请稍后重试。';
    if (_notice == 'service-unavailable') return '服务暂不可用，请稍后重试。';
    if (_notice == '已提交配置，等待服务端确认') return '正在开启…';
    if (_notice == '已申请停止，等待摘除回执') return '正在关闭…';
    if (_operation == 'enabling') return '正在开启…';
    if (_operation == 'disabling') return '正在关闭…';
    if (!_enabled) return '未开启。开启后可分享闲置带宽。';
    if (const {'online', 'limited'}.contains(_effective)) {
      return '已开启，正在共享闲置带宽。';
    }
    return '已开启，暂时无法共享，正在自动重试。';
  }

  @override
  Widget build(BuildContext context) {
    final canConfigure = _canEdit &&
        const {'stopped', 'starting', 'offline', 'expired', 'online', 'limited'}.contains(_effective);
    final canEnable = canConfigure && _registered;
    final statusColor = _enabled && const {'online', 'limited'}.contains(_effective)
        ? MuMuPalette.online
        : MuMuPalette.inkMuted;
    return MuMuSettingsCard(
      icon: Icons.volunteer_activism_outlined,
      title: '贡献节点',
      subtitle: '把多余的上网带宽分享给其他用户，可获得积分。只共享带宽，不会访问你的屏幕或文件。',
      trailing: Switch(
        value: _enabled,
        onChanged: (_enabled ? _canEdit : canEnable)
            ? (value) => _save(enabled: value)
            : null,
      ),
      children: [
        Row(children: [
          Icon(Icons.circle, size: 11, color: statusColor),
          const SizedBox(width: 8),
          Expanded(child: Text(_userStatusLabel(), style: muMuText(fontSize: 13, fontWeight: FontWeight.w700))),
          const SizedBox(width: 8),
          if (_busy) const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2)),
        ]),
      ],
    );
  }
}
