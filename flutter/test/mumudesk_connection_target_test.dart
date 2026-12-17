import 'package:flutter_hbb/common.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('MuMuDesk detects deployment overrides in IDs and deep links', () {
    for (final id in [
      '123@public',
      '123/r@other.example?key=other',
      '123?key=other',
      '123%3fkey=other',
      urlLinkToCmdArgs(Uri.parse('rustdesk://connect/123%40public'))![1],
      urlLinkToCmdArgs(Uri.parse('rustdesk://file-transfer/123?KEY='))![1],
    ]) {
      expect(mumuHasServerOverride(id), isTrue, reason: id);
    }
  });

  test('MuMuDesk retains direct addresses, relay and approval options', () {
    final args = urlLinkToCmdArgs(
        Uri.parse('rustdesk://123/r?request-approval=true&relay=1'));
    expect(args, ['--connect', '123/r', '--request-approval', '--relay']);
    for (final id in ['123', args![1], r'123\r', '127.0.0.1:21118', '[::1]']) {
      expect(mumuHasServerOverride(id), isFalse, reason: id);
    }
  });
}
