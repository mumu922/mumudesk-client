import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../common.dart';
import '../models/platform_model.dart';
import 'http_service.dart' as http;
import 'mumudesk_api.dart';

class MuMuDeskAccountReporter {
  final Future<void> Function() onUnauthorized;
  Timer? _timer;
  bool _enabled = false;
  bool _inFlight = false;
  String? _lastSysinfoId;
  DateTime? _retrySysinfoAfter;
  String? _lastWebInvitationSession;

  MuMuDeskAccountReporter(this.onUnauthorized);

  void start() {
    if (!isWindows || desktopType != DesktopType.main || _enabled) return;
    _enabled = true;
    if (!_inFlight) unawaited(_report());
  }

  void stop() {
    _enabled = false;
    _timer?.cancel();
    _timer = null;
    _lastSysinfoId = null;
    _retrySysinfoAfter = null;
    _lastWebInvitationSession = null;
  }

  bool _isCurrent(String token) =>
      _enabled &&
      token.isNotEmpty &&
      bind.mainGetLocalOption(key: 'access_token') == token;

  Future<http.Response?> _post(String url, String endpoint,
      Map<String, dynamic> body, String token) async {
    if (!_isCurrent(token)) return null;
    final response = await http.post(Uri.parse('$url/api/$endpoint'),
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $token',
        },
        body: jsonEncode(body));
    if (!_isCurrent(token)) return null;
    if (muMuSessionError(response.statusCode, response.bodyBytes) != null) {
      stop();
      await onUnauthorized();
      return null;
    }
    if (response.statusCode != 200) {
      debugPrint('MuMuDesk $endpoint: HTTP ${response.statusCode}');
    }
    return response;
  }

  Future<void> _report() async {
    if (!_enabled || _inFlight) return;
    _inFlight = true;
    try {
      final token = bind.mainGetLocalOption(key: 'access_token');
      if (token.isEmpty) {
        stop();
        return;
      }
      final url = await bind.mainGetApiServer();
      final id = await bind.mainGetMyId();
      final uuid = await bind.mainGetUuid();
      final version = await bind.mainGetVersion();
      if (!_isCurrent(token) || id.isEmpty || uuid.isEmpty) return;
      final now = DateTime.now();
      // A retry delay belongs to the ID that failed, never to a new ID.
      final retry = _retrySysinfoAfter;
      if (_lastSysinfoId != id || (retry != null && !now.isBefore(retry))) {
        _lastSysinfoId = id;
        _retrySysinfoAfter = now.add(const Duration(seconds: 120));
        try {
          final info = jsonDecode(
              await bind.mainGetCommon(key: 'mumudesk-account-sysinfo'));
          final body = Map<String, dynamic>.from(info);
          body.addAll({'id': id, 'uuid': uuid, 'version': version});
          final response = await _post(url, 'sysinfo', body, token);
          if (response == null) return;
          if (response.statusCode == 200 &&
              decode_http_response(response).trim() == 'SYSINFO_UPDATED') {
            _retrySysinfoAfter = null;
          } else if (response.statusCode == 200) {
            debugPrint('MuMuDesk sysinfo: 服务器未确认系统信息更新');
          }
        } catch (error) {
          debugPrint('MuMuDesk sysinfo: 上报失败 (${error.runtimeType})');
        }
      }
      final response = await _post(
          url,
          'heartbeat',
          {
            'id': id,
            'uuid': uuid,
            'ver': bind.versionToNumber(v: version),
            'modified_at': int.tryParse(
                    bind.mainGetLocalOption(key: 'strategy_timestamp')) ??
                0,
          },
          token);
      if (response != null && response.statusCode == 200) {
        final body = jsonDecode(decode_http_response(response));
        if (body is! Map || body['error'] != null) {
          debugPrint('MuMuDesk heartbeat: 服务器未确认心跳');
        } else {
          await _deliverWebInvitation(body, id);
        }
      }
    } catch (error) {
      debugPrint('MuMuDesk heartbeat: 上报失败 (${error.runtimeType})');
    } finally {
      _inFlight = false;
      if (_enabled) {
        _timer = Timer(const Duration(seconds: 15), () => unawaited(_report()));
      }
    }
  }

  Future<void> _deliverWebInvitation(dynamic body, String id) async {
    if (body is! Map) return;
    final raw = body['web_invitation'];
    if (raw is! Map) return;
    final invitation = Map<String, dynamic>.from(raw);
    if (invitation['peer_id'] != id) return;
    final session = invitation['session_id'];
    if (session is! String || session.isEmpty || session == _lastWebInvitationSession) {
      return;
    }
    // Keep the one-shot session from being delivered again on every heartbeat
    // after the IPC handoff returns. The service performs the final validation.
    await bind.mainSetCommon(
        key: 'mumudesk-web-invitation', value: jsonEncode(invitation));
    _lastWebInvitationSession = session;
  }
}
