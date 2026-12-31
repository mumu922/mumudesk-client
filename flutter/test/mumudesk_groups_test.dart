import 'package:flutter_hbb/models/mumudesk_groups.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('first group sync keeps empty groups and the full local copy', () {
    final local = MuMuGroups.decode('{"工作":["abc123"],"家":["def456"]}');
    final imported = local.forBook({'def456'});
    expect(imported.encode(), '{"工作":[],"家":["def456"]}');
    expect(local.groupOf('abc123'), '工作');
  });

  test('group writes require the next revision and matching membership', () {
    final groups = MuMuGroups.decode('{"家":["deviceA"]}');
    final result = MuMuGroupSnapshot.decode(
        '{"revision":2,"groups":{"家":["deviceA"]}}');
    expect(result.confirms(1, groups), isTrue);
    expect(result.confirms(2, groups), isFalse);
    groups.move('deviceA', MuMuGroups.unassigned);
    expect(result.confirms(1, groups), isFalse);
    for (final invalid in ['{}', '{"revision":0,"groups":{"家":[]}}']) {
      expect(() => MuMuGroupSnapshot.decode(invalid), throwsFormatException);
    }
  });

  test('personal groups retain empty folders and move devices on rename', () {
    final groups = MuMuGroups.decode('')
      ..rename(null, ' 工作室 ')
      ..rename(null, '家')
      ..move('deviceA', '工作室')
      ..move('deviceB', '工作室')
      ..rename('工作室', '办公');
    final saved = MuMuGroups.decode(groups.encode());
    expect(saved.names, orderedEquals(['办公', '家']));
    expect(saved.groupOf('deviceA'), '办公');
    expect(saved.groupOf('deviceB'), '办公');
    saved.move('deviceB', '家');
    saved.remove('办公');
    expect(saved.groupOf('deviceA'), MuMuGroups.unassigned);
    expect(saved.groupOf('deviceB'), '家');
    saved.move('deviceB', MuMuGroups.unassigned);
    expect(MuMuGroups.decode(saved.encode()).groupOf('deviceB'),
        MuMuGroups.unassigned);
  });

  test('renaming and moving retain group order and append only the moved ID', () {
    final groups = MuMuGroups.decode('{"办公室":["A","B"],"家":["C"],"空组":[]}')
      ..rename('办公室', '办公')
      ..move('A', '家')
      ..move('C', '家');
    expect(groups.encode(), '{"办公":["B"],"家":["C","A"],"空组":[]}');
    expect(MuMuGroupSnapshot.decode('{"revision":0,"groups":{}}').groups.names,
        isEmpty);
  });

  test('invalid or conflicting groups leave saved membership intact', () {
    final groups = MuMuGroups.decode('{"Lab":["deviceA"]}');
    for (final name in [
      ' lab ',
      ' ',
      'a' * 33,
      MuMuGroups.all,
      MuMuGroups.unassigned
    ]) {
      expect(() => groups.rename(null, name), throwsFormatException);
    }
    expect(() => groups.move('deviceA', 'missing'), throwsFormatException);
    expect(groups.groupOf('deviceA'), 'Lab');
    expect(() => MuMuGroups.decode('{"A":["same"],"B":["same"]}'),
        throwsFormatException);
    expect(() => MuMuGroups.decode('{"Lab":{}}'), throwsFormatException);
    expect(() => MuMuGroups.decode('{"Lab":[],"lab":[]}'), throwsFormatException);
    expect(() => MuMuGroups.decode('{"未分组":[]}'), throwsFormatException);
  });

  test('a different signed-in account uses separate local storage', () {
    final key = MuMuGroups.storageKey('name/first');
    expect(key, isNot(contains('first')));
    expect(key, MuMuGroups.storageKey('name/first'));
    expect(key, isNot(MuMuGroups.storageKey('name/second')));
  });
}
