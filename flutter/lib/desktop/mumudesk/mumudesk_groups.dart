import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart' show gFFI, showToast;
import 'package:flutter_hbb/models/ab_model.dart' show LegacyAb;
import 'package:flutter_hbb/models/mumudesk_group_sync.dart';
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
  }) : super(
            key: ValueKey((
          account,
          account == null ? null : MuMuDeskCredential.currentLogin
        )));

  @override
  State<MuMuDeviceGrid> createState() => _MuMuDeviceGridState();
}

class _MuMuDeviceGridState extends State<MuMuDeviceGrid> {
  String _selected = MuMuGroups.all;
  MuMuGroups? _groups;
  bool _saving = false;
  late final MuMuGroupSync _sync;
  bool _cloud = false;
  int? _revision;

  String get _key => MuMuGroups.storageKey(widget.account!);
  String get _cloudKey => '$_key-cloud';
  bool get _hasDraft => _cloud && _revision == null && _groups != null;
  bool get _editable => !_saving && (!_cloud || _revision != null);

  @override
  void initState() {
    super.initState();
    if (widget.account != null) {
      _sync = MuMuGroupSync(widget.account!);
      _load();
      if (bind.getLocalFlutterOption(k: _cloudKey) == 'Y') {
        _cloud = true;
        _groups = null;
        _refresh();
      }
    }
  }

  @override
  void didUpdateWidget(MuMuDeviceGrid oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_cloud &&
        !_hasDraft &&
        !_saving &&
        !setEquals(oldWidget.peers.map((p) => p.id).toSet(),
            widget.peers.map((p) => p.id).toSet())) {
      _refresh();
    }
  }

  void _apply(MuMuGroupSnapshot snapshot) {
    _groups = snapshot.groups;
    _revision = snapshot.revision;
    if (_selected != MuMuGroups.unassigned &&
        !_groups!.names.contains(_selected)) {
      _selected = MuMuGroups.all;
    }
  }

  Future<void> _setCloud(bool enabled) async {
    final flag = enabled ? 'Y' : '';
    await bind.setLocalFlutterOption(k: _cloudKey, v: flag);
    if (bind.getLocalFlutterOption(k: _cloudKey) != flag) {
      throw const FormatException('本机未保存同步选项，请重新打开地址簿核对');
    }
  }

  Future<void> _refresh({bool local = false, bool refreshBook = false}) async {
    if (_saving || !_sync.current) return;
    if (_hasDraft) {
      final discard = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: Text(local ? '切回本机分组？' : '重新读取云端分组？'),
          content: const Text('当前草稿尚未确认保存。继续将丢弃草稿，不会覆盖其他设备的更改。'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialog), child: const Text('保留草稿')),
            FilledButton(onPressed: () => Navigator.pop(dialog, true), child: const Text('丢弃草稿并继续')),
          ],
        ),
      );
      if (!mounted || discard != true || _saving || !_sync.current) return;
    }
    setState(() => _saving = true);
    try {
      if (local) {
        await _setCloud(false);
        if (!mounted || !_sync.current) return;
        _cloud = false;
        _revision = null;
        _load();
        return;
      }
      if (refreshBook) {
        final loaded = await gFFI.abModel.refreshForLogin();
        if (!mounted || !_sync.current) return;
        if (!loaded) throw const FormatException('无法确认最新地址簿，请刷新账号信息后重试');
      }
      var remote = await _sync.read();
      if (!mounted || !_sync.current) return;
      if (!_cloud) {
        final first = remote.revision == 0;
        final confirm = await showDialog<bool>(
          context: context,
          builder: (dialog) => AlertDialog(
            title: const Text('开启分组同步'),
            content: Text(first
                ? '将本机分组名称和地址簿内的设备归属上传到当前账号。关闭同步后可返回原本机分组。'
                : '使用当前账号已有的云端分组。原本机分组单独保留，关闭同步后可返回。'),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(dialog),
                  child: const Text('取消')),
              FilledButton(
                  onPressed: () => Navigator.pop(dialog, true),
                  child: const Text('开启')),
            ],
          ),
        );
        if (!mounted || confirm != true || !_sync.current) return;
        if (first && _groups!.names.isNotEmpty) {
          final book = gFFI.abModel.current;
          if (book is! LegacyAb || !book.readyForCurrentLogin) {
            throw const FormatException('请先刷新地址簿再导入本机分组');
          }
          final ids = book.peers.map((p) => p.id).toSet();
          remote = await _sync.write(0, _groups!.forBook(ids));
        }
        if (!mounted || !_sync.current) return;
        await _setCloud(true);
        if (!mounted || !_sync.current) return;
        _cloud = true;
      }
      _apply(remote);
    } on MuMuGroupConflict {
      if (!mounted || !_sync.current) return;
      showToast('云端分组已有更新，本机分组已保留，请重新同步。');
    } catch (e) {
      if (!mounted || !_sync.current) return;
      _revision = null;
      if (_cloud) _groups = null;
      showToast(e is FormatException ? e.message : '分组同步失败，请检查网络后重试');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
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
    if (!mounted || !_editable || _groups == null || !_sync.current) return;
    setState(() => _saving = true);
    final next = MuMuGroups.decode(_groups!.encode());
    try {
      change(next);
      if (_cloud) {
        final saved = await _sync.write(_revision!, next);
        if (!mounted || !_sync.current) return;
        _apply(saved);
        if (select != null) _selected = select;
        return;
      }
      final encoded = next.encode();
      await bind.setLocalFlutterOption(k: _key, v: encoded);
      if (!mounted || !_sync.current) {
        return;
      }
      if (bind.getLocalFlutterOption(k: _key) != encoded) {
        _load();
        showToast('本机分组保存失败，请重试');
        return;
      }
      _groups = next;
      if (select != null) _selected = select;
    } catch (e) {
      if (!mounted || !_sync.current) return;
      if (_cloud) {
        _revision = null;
        _groups = next;
        if (select != null) _selected = select;
        if (_selected != MuMuGroups.unassigned && !next.names.contains(_selected)) {
          _selected = MuMuGroups.all;
        }
      }
      showToast(switch (e) {
        MuMuGroupConflict() => '云端分组已变化。当前修改保留为草稿，请核对后重新读取。',
        FormatException() => e.message,
        _ => '无法确认分组保存结果，请刷新后核对',
      });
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
          title: Text(current == null ? '新建分组' : '重命名分组'),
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
        title: Text(_cloud ? '删除云端分组' : '删除本机分组'),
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
        title: Text(_cloud ? '移至云端分组' : '移至本机分组'),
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
        tooltip: '新建分组',
        icon: const Icon(Icons.create_new_folder_outlined, size: 20),
        onPressed: _editable ? () => _edit() : null,
      ),
      if (groups.names.contains(_selected)) ...[
        IconButton(
          tooltip: '重命名分组',
          icon: const Icon(Icons.edit_outlined, size: 18),
          onPressed: _editable ? () => _edit(current: _selected) : null,
        ),
        IconButton(
          tooltip: '删除分组',
          icon: const Icon(Icons.delete_outline_rounded, size: 20),
          onPressed: _editable ? _delete : null,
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
        : widget.peers.where((p) => groups.groupOf(p.id) == _selected).toList();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (widget.account != null && (groups != null || _cloud))
        Wrap(crossAxisAlignment: WrapCrossAlignment.center, children: [
          if (_cloud && _revision != null)
            Text('云端 v$_revision  ',
                style: muMuText(color: MuMuPalette.teal, fontSize: 12)),
          if (_hasDraft)
            Text('未确认的草稿  ',
                style: muMuText(color: MuMuPalette.amber, fontSize: 12)),
          TextButton.icon(
            onPressed: _saving ? null : () => _refresh(refreshBook: true),
            icon: Icon(_cloud ? Icons.sync : Icons.cloud_outlined, size: 16),
            label: Text(_saving
                ? '正在处理分组…'
                : !_cloud
                    ? '开启分组同步'
                    : _revision == null
                        ? '云端分组未确认，点击重试'
                        : '刷新地址簿与分组'),
          ),
          if (_cloud)
            TextButton(
                onPressed: _saving ? null : () => _refresh(local: true),
                child: const Text('切回本机分组')),
        ]),
      if (groups != null)
        _filters(groups)
      else if (widget.account != null && !_cloud)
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
                groups == null || !_editable ? null : () => _move(peer));
          },
        );
      }),
    ]);
  }
}
