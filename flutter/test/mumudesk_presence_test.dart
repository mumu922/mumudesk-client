import 'package:flutter_hbb/models/mumudesk_presence.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime.utc(2026, 12, 17);
  const ids = ['A', 'B'];

  test('a failed or stale query is distinct from a confirmed offline result',
      () {
    final table = MuMuPresenceTable()..begin(ids, now);
    expect(table.status('B'), MuMuPresence.pending);
    table.update(ids, {'onlines': 'A', 'offlines': 'B'}, now);
    expect(table.status('A'), MuMuPresence.online);
    expect(table.status('B'), MuMuPresence.offline);
    table.update(ids, {'unknown': 'B'}, now);
    expect(table.status('A'), MuMuPresence.online);
    expect(table.status('B'), MuMuPresence.unknown);
    expect(table.expire(now.add(MuMuPresenceTable.lifetime)), isTrue);
    expect(table.status('A'), MuMuPresence.unknown);
  });

  test('previous account and contradictory status reports cannot show online',
      () {
    final table = MuMuPresenceTable();
    table.update(ids, {'onlines': 'A,B', 'offlines': 'B'}, now);
    expect(table.status('B'), MuMuPresence.unknown);
    table.reset();
    expect(table.status('A'), MuMuPresence.pending);
    table.update(['B'], {'onlines': 'A'}, now);
    expect(table.status('A'), MuMuPresence.pending);
  });
}
