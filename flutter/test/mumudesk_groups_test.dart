import 'package:flutter_hbb/models/mumudesk_groups.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('personal groups retain empty folders and move devices on rename', () {
    final groups = MuMuGroups.decode('')
      ..rename(null, ' 工作室 ')
      ..rename(null, '家')
      ..move('deviceA', '工作室')
      ..move('deviceB', '工作室')
      ..rename('工作室', '办公');
    final saved = MuMuGroups.decode(groups.encode());
    expect(saved.names, unorderedEquals(['办公', '家']));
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
  });

  test('a different signed-in account uses separate local storage', () {
    final key = MuMuGroups.storageKey('name/first');
    expect(key, isNot(contains('first')));
    expect(key, MuMuGroups.storageKey('name/first'));
    expect(key, isNot(MuMuGroups.storageKey('name/second')));
  });
}
