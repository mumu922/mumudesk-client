import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart' show showToast;
import 'package:flutter_hbb/models/mumudesk_groups.dart';
import 'package:flutter_hbb/models/peer_model.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/utils/mumudesk_credentials.dart';

import 'mumudesk_theme.dart';

class MuMuDeviceGrid extends StatefulWidget {
  final String? account;
  final List<Peer> peers;
  final Widget Function() localCard;
  final Widget Function(Peer, String?, VoidCallback?) peerCard;

  MuMuDeviceGrid({
    required this.account,
    required this.peers,
    required this.localCard,
    required this.peerCard,
  }) : super(key: ValueKey(account));

  @override
  State<MuMuDeviceGrid> createState() => _MuMuDeviceGridState();
}

class _MuMuDeviceGridState extends State<MuMuDeviceGrid> {
  String _selected = MuMuGroups.all;
  MuMuGroups? _groups;
  bool _saving = false;

  String get _key => MuMuGroups.storageKey(widget.account!);

  @override
  void initState() {
    super.initState();
    if (widget.account != null) _load();
  }

  void _load() {
    try {
      _groups = MuMuGroups.decode(bind.getLocalFlutterOption(k: _key));
      if (_selected != MuMuGroups.unassigned &&
          !_groups!.names.contains(_selected)) {
        _selected = MuMuGroups.all;
      }
    } catch (_) {
      _groups = null;
    }
  }

  Future<void> _save(void Function(MuMuGroups) change, {String? select}) async {
    if (!mounted ||
        _saving ||
        _groups == null ||
        widget.account != MuMuDeskCredential.currentAccount) return;
    setState(() => _saving = true);
    try {
      final next = MuMuGroups.decode(_groups!.encode());
      change(next);
      final encoded = next.encode();
      await bind.setLocalFlutterOption(k: _key, v: encoded);
      if (!mounted || widget.account != MuMuDeskCredential.currentAccount) {
        return;
      }
      if (bind.getLocalFlutterOption(k: _key) != encoded) {
        _load();
        showToast('本机分组保存失败，请重试');
        return;
      }
      _groups = next;
      if (select != null) _selected = select;
    } on FormatException catch (e) {
      showToast(e.message);
    } catch (_) {
      showToast('无法保存本机分组，请重试');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _edit({String? current, String? moveId}) async {
    final groups = _groups!;
    final form = GlobalKey<FormState>();
    var name = current ?? '';
    final result = await showDialog<String>(
      context: context,
      builder: (dialog) {
        void submit() {
          if (form.currentState!.validate()) Navigator.pop(dialog, name.trim());
        }

        return AlertDialog(
          scrollable: true,
          title: Text(current == null ? '新建本机分组' : '重命名分组'),
          content: Form(
            key: form,
            child: TextFormField(
              initialValue: name,
              autofocus: true,
              maxLength: 32,
              decoration: const InputDecoration(labelText: '分组名称'),
              validator: (value) =>
                  groups.validate(value!.trim(), replacing: current),
              onChanged: (value) => name = value,
              onFieldSubmitted: (_) => submit(),
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(dialog),
                child: const Text('取消')),
            FilledButton(onPressed: submit, child: const Text('保存')),
          ],
        );
      },
    );
    if (!mounted || result == null) return;
    await _save((next) {
      next.rename(current, result);
      if (moveId != null && widget.peers.any((p) => p.id == moveId)) {
        next.move(moveId, result);
      }
    }, select: result);
  }

  Future<void> _delete() async {
    final name = _selected;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        scrollable: true,
        title: const Text('删除本机分组'),
        content: Text('删除「$name」后，组内设备回到未分组。设备和连接密码会保留。'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dialog), child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: const Text('删除分组')),
        ],
      ),
    );
    if (confirmed == true) {
      await _save((next) => next.remove(name), select: MuMuGroups.all);
    }
  }

  Future<void> _move(Peer peer) async {
    final groups = _groups!;
    final current = groups.groupOf(peer.id);
    final selected = await showDialog<String>(
      context: context,
      builder: (dialog) => SimpleDialog(
        title: const Text('移至本机分组'),
        children: [
          for (final name in [MuMuGroups.unassigned, ...groups.names])
            ListTile(
              title: Text(name),
              trailing:
                  name == current ? const Icon(Icons.check_rounded) : null,
              onTap: () => Navigator.pop(dialog, name),
            ),
          ListTile(
            leading: const Icon(Icons.create_new_folder_outlined),
            title: const Text('新建分组并移入'),
            onTap: () => Navigator.pop(dialog, ''),
          ),
        ],
      ),
    );
    if (!mounted ||
        selected == null ||
        selected == current ||
        !widget.peers.any((p) => p.id == peer.id)) return;
    if (selected.isEmpty) {
      await _edit(moveId: peer.id);
    } else {
      await _save((next) => next.move(peer.id, selected));
    }
  }

  Widget _filters(MuMuGroups groups) {
    final counts = <String, int>{};
    for (final peer in widget.peers) {
      counts.update(groups.groupOf(peer.id), (n) => n + 1, ifAbsent: () => 1);
    }
    counts[MuMuGroups.all] = widget.peers.length;
    return Row(children: [
      const Icon(Icons.folder_outlined, size: 18, color: MuMuPalette.teal),
      const SizedBox(width: 8),
      Expanded(
        child: DropdownButtonHideUnderline(
          child: DropdownButton<String>(
            value: _selected,
            isExpanded: true,
            style: muMuText(fontSize: 13),
            items: [
              for (final name in [
                MuMuGroups.all,
                MuMuGroups.unassigned,
                ...groups.names
              ])
                DropdownMenuItem(
                  value: name,
                  child: Text('$name  (${counts[name] ?? 0})',
                      overflow: TextOverflow.ellipsis),
                ),
            ],
            onChanged: _saving
                ? null
                : (v) {
                    if (v != null) setState(() => _selected = v);
                  },
          ),
        ),
      ),
      IconButton(
        tooltip: '新建本机分组',
        icon: const Icon(Icons.create_new_folder_outlined, size: 20),
        onPressed: _saving ? null : () => _edit(),
      ),
      if (groups.names.contains(_selected)) ...[
        IconButton(
          tooltip: '重命名分组',
          icon: const Icon(Icons.edit_outlined, size: 18),
          onPressed: _saving ? null : () => _edit(current: _selected),
        ),
        IconButton(
          tooltip: '删除分组',
          icon: const Icon(Icons.delete_outline_rounded, size: 20),
          onPressed: _saving ? null : _delete,
        ),
      ],
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final groups = _groups;
    final includeLocal = groups == null || _selected == MuMuGroups.all;
    final peers = includeLocal
        ? widget.peers
        : widget.peers
            .where((p) => groups.groupOf(p.id) == _selected)
            .toList();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (groups != null)
        _filters(groups)
      else if (widget.account != null)
        TextButton(
            onPressed: () => setState(_load),
            child: const Text('本机分组读取失败，点击重试')),
      if (peers.isEmpty && !includeLocal)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 14),
          child: Text('此分组暂无设备，可在全部设备的操作菜单中选择「移至分组」。',
              style: muMuText(color: MuMuPalette.inkMuted, fontSize: 13)),
        ),
      LayoutBuilder(builder: (context, constraints) {
        final columns = constraints.maxWidth >= 980
            ? 3
            : constraints.maxWidth >= 640
                ? 2
                : 1;
        return GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: peers.length + (includeLocal ? 1 : 0),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            mainAxisExtent: 176,
            crossAxisSpacing: 15,
            mainAxisSpacing: 15,
          ),
          itemBuilder: (context, index) {
            if (includeLocal && index == 0) return widget.localCard();
            final peer = peers[index - (includeLocal ? 1 : 0)];
            return widget.peerCard(peer, groups?.groupOf(peer.id),
                groups == null || _saving ? null : () => _move(peer));
          },
        );
      }),
    ]);
  }
}
