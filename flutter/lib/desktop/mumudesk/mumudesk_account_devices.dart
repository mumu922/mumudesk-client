import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart' show decode_http_response, gFFI;
import 'package:flutter_hbb/common/formatter/id_formatter.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/utils/http_service.dart' as http;
import 'package:flutter_hbb/utils/mumudesk_api.dart';
import 'package:flutter_hbb/utils/mumudesk_credentials.dart';

import 'mumudesk_theme.dart';

typedef _Device = ({String id, String name, String seen});

class MuMuAccountDevices extends StatefulWidget {
  final ValueChanged<String> onAdd;
  final String? login;

  MuMuAccountDevices({required this.onAdd})
      : login = MuMuDeskCredential.currentLogin,
        super(key: ValueKey(MuMuDeskCredential.currentLogin));

  @override
  State<MuMuAccountDevices> createState() => _MuMuAccountDevicesState();
}

class _MuMuAccountDevicesState extends State<MuMuAccountDevices> {
  // Native HTTP responses are indexed by URL across page and login changes.
  static Future<void>? _pending;
  late Future<List<_Device>> _devices;

  bool get _current =>
      mounted &&
      widget.login != null &&
      widget.login == MuMuDeskCredential.currentLogin;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  void _refresh() {
    _devices = _readDevices();
  }

  Future<List<_Device>> _readDevices() async {
    while (_pending != null) {
      await _pending;
    }
    if (!_current) return [];
    final request = _load();
    _pending = request.then<void>((_) {}, onError: (Object error) {
      debugPrint('MuMuDesk 设备列表读取失败 (${error.runtimeType})');
    }).whenComplete(() => _pending = null);
    return request;
  }

  Future<List<_Device>> _load() async {
    final server = Uri.parse(await bind.mainGetApiServer());
    if (server.scheme != 'https' &&
        !(server.scheme == 'http' && server.host == '127.0.0.1')) {
      throw const FormatException('设备列表需要 HTTPS 连接');
    }
    if (!_current) return [];
    final token = bind.mainGetLocalOption(key: 'access_token');
    final response = await http.get(server.resolve('/api/console/devices'),
        headers: {'Authorization': 'Bearer $token'});
    if (!_current) return [];
    if (muMuSessionError(response.statusCode, response.bodyBytes) != null) {
      await gFFI.userModel.reset(resetOther: true);
      return [];
    }
    if (response.statusCode != 200) throw const FormatException();
    final body = jsonDecode(decode_http_response(response));
    if (body is! Map || body['devices'] is! List) throw const FormatException();
    final local = trimID(await bind.mainGetMyId());
    if (local.isEmpty) throw const FormatException();
    final seen = {local};
    final rows = <_Device>[];
    for (final row in body['devices'] as List) {
      if (row is! Map || row['id'] is! String) throw const FormatException();
      final id = row['id'] as String;
      if (!RegExp(r'^(?:[0-9]{6,16}|[A-Za-z][A-Za-z0-9_-]{5,15})$')
              .hasMatch(id) ||
          !seen.add(id)) continue;
      final seconds = row['last_seen'];
      final seenAt = seconds is int && seconds > 0
          ? DateTime.fromMillisecondsSinceEpoch(seconds * 1000)
              .toString()
              .substring(0, 16)
          : '未知';
      rows.add((
        id: id,
        name: (row['hostname'] as String? ?? '').trim(),
        seen: seenAt
      ));
    }
    return rows;
  }

  @override
  Widget build(BuildContext context) {
    final book = gFFI.abModel.peersModel;
    return FutureBuilder<List<_Device>>(
      future: _devices,
      builder: (context, snapshot) {
        if (!_current) return const SizedBox.shrink();
        final loading = snapshot.connectionState != ConnectionState.done;
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(
                child: Text('同账号的其他设备',
                    style: muMuText(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: MuMuPalette.ink))),
            IconButton(
                tooltip: '刷新账号设备',
                onPressed: loading ? null : () => setState(_refresh),
                icon: const Icon(Icons.refresh_rounded, size: 18)),
          ]),
          if (loading || snapshot.hasError)
            Text(loading ? '正在读取设备…' : '无法获取账号设备，请刷新重试')
          else
            AnimatedBuilder(
              animation: Listenable.merge([book, gFFI.serverModel]),
              builder: (context, _) {
                final excluded = {
                  trimID(gFFI.serverModel.serverId.text),
                  for (final peer in book.peers) peer.id
                };
                final others =
                    snapshot.requireData.where((d) => !excluded.contains(d.id));
                if (others.isEmpty) return const Text('暂无未加入地址簿的其他设备');
                return Column(children: [
                  for (final device in others)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text([
                        if (device.name.isNotEmpty) device.name,
                        formatID(device.id)
                      ].join(' · ')),
                      subtitle: Text('上次上报 ${device.seen}'),
                      trailing: TextButton(
                          onPressed: () {
                            if (_current) widget.onAdd(device.id);
                          },
                          child: const Text('加入地址簿')),
                    ),
                ]);
              },
            ),
          const SizedBox(height: 14),
        ]);
      },
    );
  }
}
