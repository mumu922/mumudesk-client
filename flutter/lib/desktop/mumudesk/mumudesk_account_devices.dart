import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart'
    show decode_http_response, gFFI, showToast;
import 'package:flutter_hbb/common/formatter/id_formatter.dart';
import 'package:flutter_hbb/models/ab_model.dart' show LegacyAb;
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
  static final _id = RegExp(r'^(?:[0-9]{6,16}|[A-Za-z][A-Za-z0-9_-]{5,15})$');
  late Future<List<_Device>> _devices;
  bool _syncing = false;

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
      if (row is! Map || (row['id'] is! String && row['id'] is! int)) {
        throw const FormatException();
      }
      final id = row['id'].toString().trim();
      if (!_id.hasMatch(id) || !seen.add(id)) continue;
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

  Future<void> _sync() async {
    if (!_current || _syncing) return;
    setState(() {
      _syncing = true;
      _refresh();
    });
    try {
      final devices = await _devices;
      if (!_current) return;
      final model = gFFI.abModel;
      final loaded = await model.refreshForLogin();
      if (!_current) return;
      final book = model.current;
      if (!loaded ||
          book is! LegacyAb ||
          !book.readyForCurrentLogin ||
          book.revisionTag == null) {
        throw const FormatException('无法核对云端地址簿版本，请刷新账号信息后重试');
      }
      final version = book.revisionTag;
      final local = trimID(await bind.mainGetMyId());
      if (!_current) return;
      if (local.isEmpty) throw const FormatException('无法确认本机 ID');
      final excluded = {local, for (final peer in book.peers) peer.id};
      final choices = {
        for (final d in devices)
          if (!excluded.contains(d.id)) d.id: d.name,
      };
      final owned = choices.keys.toSet();
      final raw = await bind.mainLoadRecentPeersForAb(filter: '[]');
      if (!_current) return;
      // Only an explicitly selected ID and alias may leave this computer.
      for (final row in raw.isEmpty ? const [] : jsonDecode(raw) as List) {
        if (row is! Map) continue;
        final id = row['id'];
        if (id is! String || !_id.hasMatch(id) || excluded.contains(id)) {
          continue;
        }
        final alias = row['alias'];
        if (alias is String && alias.trim().isNotEmpty) {
          choices[id] = alias.trim();
        } else {
          choices.putIfAbsent(id, () => '');
        }
      }
      if (choices.isEmpty) {
        showToast('已回读地址簿 ${book.peers.length} 台，暂无可加入的其他设备');
        return;
      }
      final selected = {...owned};
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialog) => StatefulBuilder(
          builder: (_, update) => AlertDialog(
            title: const Text('同步到地址簿'),
            scrollable: true,
            content: SizedBox(
              width: 360,
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                        '云端已有 ${book.peers.length} 台。仅上传勾选设备的 ID 和备注，不上传密码或覆盖已有设备。'),
                    for (final entry in choices.entries)
                      CheckboxListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        value: selected.contains(entry.key),
                        title: Text([
                          if (entry.value.isNotEmpty) entry.value,
                          formatID(entry.key)
                        ].join(' · ')),
                        subtitle: Text(
                            owned.contains(entry.key) ? '同账号设备' : '本机最近连接'),
                        onChanged: (value) => update(() {
                          if (value == true) {
                            selected.add(entry.key);
                          } else {
                            selected.remove(entry.key);
                          }
                        }),
                      ),
                  ]),
            ),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(dialog),
                  child: const Text('取消')),
              FilledButton(
                onPressed:
                    selected.isEmpty ? null : () => Navigator.pop(dialog, true),
                child: Text('同步 ${selected.length} 台'),
              ),
            ],
          ),
        ),
      );
      if (!_current || confirmed != true) return;
      if (model.current != book ||
          !book.readyForCurrentLogin ||
          book.revisionTag != version ||
          book.peers.any((peer) => selected.contains(peer.id))) {
        throw const FormatException('地址簿已变化，请重新同步');
      }
      final error = await model.addPeersTo([
        for (final id in selected) {'id': id, 'alias': choices[id]},
      ], book.name());
      if (!_current) return;
      if (error != null) {
        throw FormatException(
            book.pushError.value.isEmpty ? error : book.pushError.value);
      }
      final verified = await model.refreshForLogin();
      if (!_current) return;
      if (!verified ||
          model.current != book ||
          !book.readyForCurrentLogin ||
          !selected.every((id) => model.find(id)?.alias == choices[id])) {
        throw const FormatException('未能回读全部设备和备注，请刷新地址簿核对');
      }
      showToast('已同步并回读 ${selected.length} 台设备');
    } catch (error) {
      if (_current) {
        showToast(error is FormatException && error.message.isNotEmpty
            ? error.message
            : '同步失败，请刷新地址簿后重试');
      }
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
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
            TextButton.icon(
              onPressed: loading || _syncing ? null : _sync,
              icon: const Icon(Icons.cloud_sync_outlined, size: 17),
              label: Text(_syncing ? '正在同步…' : '同步设备'),
            ),
            IconButton(
                tooltip: '刷新账号设备',
                onPressed:
                    loading || _syncing ? null : () => setState(_refresh),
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
                          onPressed: _syncing
                              ? null
                              : () {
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
