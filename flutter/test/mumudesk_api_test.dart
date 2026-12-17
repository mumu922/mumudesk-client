import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_hbb/utils/mumudesk_api.dart';

void main() {
  test('Only expired or disabled account responses invalidate the login', () {
    String? message(int status, String body) =>
        muMuSessionError(status, utf8.encode(body));

    expect(message(401, ''), contains('重新登录'));
    expect(message(400, '{"error":"Invalid token"}'), contains('重新登录'));
    expect(message(403, '{"error":"Account disabled"}'), contains('禁用'));
    expect(message(400, '{"error":"缺少设备 ID"}'), isNull);
    expect(message(403, '{"error":"没有管理员权限"}'), isNull);
    expect(message(403, '<html>Forbidden</html>'), isNull);
    expect(message(503, '{"error":"Account disabled"}'), isNull);
  });

  test('ID errors distinguish an accepted server change from uncertain status', () {
    expect(muMuDeskChangeIdError('id_not_saved'), contains('服务器已确认'));
    expect(muMuDeskChangeIdError('id_busy'), contains('处理中'));
    expect(muMuDeskChangeIdError('id_unconfirmed'), contains('核对'));
    expect(muMuDeskChangeIdError('id_service_unavailable'), contains('本机服务'));
  });
  test('book read-back compares only IDs and aliases and rejects duplicates',
      () {
    final first = muMuBookSnapshot({
      'peers': [
        {'id': 100001, 'alias': '办公室', 'password': 'not-synced'},
        {'id': 'desk02'},
      ]
    });
    final second = muMuBookSnapshot({
      'peers': [
        {'id': 'desk02', 'alias': ''},
        {'id': '100001', 'alias': '办公室'},
      ]
    });
    expect(first, second);
    expect(first, isNot(contains('not-synced')));
    expect(
        () => muMuBookSnapshot({
              'peers': [
                {'id': 123},
                {'id': '123'}
              ]
            }),
        throwsFormatException);
    expect(muMuBookTag({'ETag': '"revision"'}), '"revision"');
    expect(muMuBookTag({'etag': 'W/"weak"'}), isNull);
    expect(muMuBookTag({'etag': '*'}), isNull);
  });

  test('decodes the legacy address book JSON string and object payloads', () {
    const addressBook = '{"tags":["办公"],"peers":[{"id":"MuMu01"}]}';
    final decoded = decodeMuMuDeskAddressBookData(addressBook)!;
    expect(decoded['tags'], ['办公']);
    expect(decoded['peers'], [
      {'id': 'MuMu01'}
    ]);
    expect(decodeMuMuDeskAddressBookData(decoded), decoded);
    expect(decodeMuMuDeskAddressBookData('null'), isNull);
    expect(decodeMuMuDeskAddressBookData(null), isNull);
  });

  test('rejects an invalid address book payload without replacing data', () {
    expect(() => decodeMuMuDeskAddressBookData('[]'), throwsFormatException);
  });

  test('shows Chinese identity, collision and format errors from RegisterPk',
      () {
    expect(muMuDeskChangeIdError('UUID_MISMATCH'), contains('设备身份校验失败'));
    expect(muMuDeskChangeIdError('Not available'), contains('已被占用'));
    expect(muMuDeskChangeIdError('ID_EXISTS'), contains('已被占用'));
    expect(muMuDeskChangeIdError('Invalid format'), contains('6–16'));
    expect(muMuDeskChangeIdError('INVALID_ID_FORMAT'), contains('6–16'));
    expect(muMuDeskChangeIdError(''), isNull);
  });
}
