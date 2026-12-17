enum MuMuPresence {
  pending('查询中'),
  online('在线'),
  offline('离线'),
  unknown('未知');

  final String label;
  const MuMuPresence(this.label);
}

/// Volatile, per-address-book presence. Nothing from this table is synced.
class MuMuPresenceTable {
  static const lifetime = Duration(seconds: 45);
  final _results = <String, (MuMuPresence, DateTime)>{};

  void reset() => _results.clear();

  void retain(Set<String> ids) {
    _results.removeWhere((id, _) => !ids.contains(id));
  }

  MuMuPresence status(String id) => _results[id]?.$1 ?? MuMuPresence.pending;

  bool expire(DateTime now) {
    var changed = false;
    _results.updateAll((id, sample) {
      if (sample.$1 != MuMuPresence.unknown &&
          (now.isBefore(sample.$2) || now.difference(sample.$2) >= lifetime)) {
        changed = true;
        return (MuMuPresence.unknown, now);
      }
      return sample;
    });
    return changed;
  }

  bool update(Iterable<String> ids, Map<String, dynamic> event, DateTime now) {
    Set<String> read(String key) => (event[key] as String? ?? '')
        .split(',')
        .where((id) => id.isNotEmpty)
        .toSet();
    final online = read('onlines');
    final offline = read('offlines');
    final unknown = read('unknown');
    var changed = false;
    for (final id in ids) {
      final up = online.contains(id);
      final down = offline.contains(id);
      if (!up && !down && !unknown.contains(id)) continue;
      final next = up == down || unknown.contains(id)
          ? MuMuPresence.unknown
          : up
              ? MuMuPresence.online
              : MuMuPresence.offline;
      if (next != status(id)) changed = true;
      _results[id] = (next, now);
    }
    return changed;
  }

  void begin(Iterable<String> ids, DateTime now) {
    for (final id in ids) {
      _results.putIfAbsent(id, () => (MuMuPresence.pending, now));
    }
  }
}
