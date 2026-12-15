import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_hbb/utils/mumudesk_api.dart';

void main() {
  test('decodes the legacy address book JSON string and object payloads', () {
    const addressBook = '{"tags":["办公"],"peers":[{"id":"MuMu01"}]}';
    final decoded = decodeMuMuDeskAddressBookData(addressBook)!;
    expect(decoded['tags'], ['办公']);
    expect(decoded['peers'], [{'id': 'MuMu01'}]);
    expect(decodeMuMuDeskAddressBookData(decoded), decoded);
    expect(decodeMuMuDeskAddressBookData('null'), isNull);
    expect(decodeMuMuDeskAddressBookData(null), isNull);
  });

  test('rejects an invalid address book payload without replacing data', () {
    expect(() => decodeMuMuDeskAddressBookData('[]'), throwsFormatException);
  });

  test('shows Chinese identity, collision and format errors from RegisterPk', () {
    expect(muMuDeskChangeIdError('UUID_MISMATCH'), contains('设备身份校验失败'));
    expect(muMuDeskChangeIdError('Not available'), contains('已被占用'));
    expect(muMuDeskChangeIdError('ID_EXISTS'), contains('已被占用'));
    expect(muMuDeskChangeIdError('Invalid format'), contains('6–16'));
    expect(muMuDeskChangeIdError('INVALID_ID_FORMAT'), contains('6–16'));
    expect(muMuDeskChangeIdError(''), isNull);
  });
}
