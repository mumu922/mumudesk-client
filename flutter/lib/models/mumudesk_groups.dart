import 'dart:convert';

import 'package:uuid/uuid.dart';

/// Keep personal folders separate from the legacy ID and alias payload.
class MuMuGroups {
  static const all = '全部设备';
  static const unassigned = '未分组';

  final Map<String, String> _devices = {};
  final List<String> _names = [];

  static String storageKey(String account) =>
      'mumudesk-groups-v1-${const Uuid().v5(Uuid.NAMESPACE_URL, account)}';

  MuMuGroups.decode(String raw) {
    if (raw.isEmpty) return;
    final entries = jsonDecode(raw);
    if (entries is! Map<String, dynamic>) throw const FormatException();
    for (final entry in entries.entries) {
      if (entry.value is! List ||
          entry.key.trim() != entry.key ||
          validate(entry.key) != null) {
        throw const FormatException();
      }
      _names.add(entry.key);
      for (final id in entry.value) {
        if (id is! String || id.isEmpty || _devices.containsKey(id)) {
          throw const FormatException();
        }
        _devices[id] = entry.key;
      }
    }
  }

  Iterable<String> get names => _names;

  String? validate(String name, {String? replacing}) {
    name = name.trim();
    if (name.trim().isEmpty || name.runes.length > 32) {
      return '请输入 1–32 个字符的分组名';
    }
    if (name == all || name == unassigned) return '请使用其他分组名';
    if (_names.any((existing) =>
        existing != replacing &&
        existing.toLowerCase() == name.toLowerCase())) {
      return '已存在同名分组';
    }
    return null;
  }

  String groupOf(String id) => _devices[id] ?? unassigned;

  MuMuGroups forBook(Set<String> ids) {
    final copy = MuMuGroups.decode(encode());
    copy._devices.removeWhere((id, _) => !ids.contains(id));
    return copy;
  }

  void rename(String? current, String name) {
    name = name.trim();
    final error = validate(name, replacing: current);
    if (error != null) throw FormatException(error);
    if (current == null) {
      _names.add(name);
      return;
    }
    final index = _names.indexOf(current);
    if (index < 0) throw const FormatException('分组已移除');
    if (current == name) return;
    _names[index] = name;
    _devices.updateAll((_, value) => value == current ? name : value);
  }

  void remove(String name) {
    _names.remove(name);
    _devices.removeWhere((_, group) => group == name);
  }

  void move(String id, String name) {
    if (id.isEmpty) throw const FormatException('缺少设备 ID');
    if (name == unassigned) {
      _devices.remove(id);
    } else if (_names.contains(name)) {
      if (_devices[id] == name) return;
      _devices.remove(id);
      _devices[id] = name;
    } else {
      throw const FormatException('分组已移除');
    }
  }

  String encode() {
    final entries = {for (final name in _names) name: <String>[]};
    _devices.forEach((id, name) => entries[name]!.add(id));
    return jsonEncode(entries);
  }
}

class MuMuGroupSnapshot {
  final int revision;
  final MuMuGroups groups;

  MuMuGroupSnapshot._(this.revision, this.groups);

  factory MuMuGroupSnapshot.decode(String raw) {
    final data = jsonDecode(raw);
    if (data is! Map || data['revision'] is! int || data['groups'] is! Map) {
      throw const FormatException('无法确认分组版本');
    }
    final int revision = data['revision'];
    final groups = MuMuGroups.decode(jsonEncode(data['groups']));
    if (revision < 0 || (revision == 0 && groups.names.isNotEmpty)) {
      throw const FormatException('分组版本无效');
    }
    return MuMuGroupSnapshot._(revision, groups);
  }

  bool confirms(int previous, MuMuGroups expected) =>
      revision == previous + 1 && groups.encode() == expected.encode();
}
