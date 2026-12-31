import 'package:flutter_hbb/desktop/mumudesk/mumudesk_game_feedback.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('chroma capability distinguishes each side and decoded sampling', () {
    final reply = MuMuGameFeedback.parse(
        '{"status":"denied","host444":{"VP9":true,"AV1":false},'
        '"viewer444":{"VP9":false,"AV1":true}}');
    expect(reply.chromaRestriction('VP9'), contains('主控端'));
    expect(reply.chromaRestriction('AV1'), contains('被控端'));
    expect(reply.chromaRestriction('H265'), contains('4:2:0'));
    expect(reply.chromaRestriction(null), contains('等待'));
    final ready = MuMuGameFeedback.parse(
        '{"status":"denied","host444":{"VP9":true},"viewer444":{"VP9":true}}');
    expect(ready.chromaRestriction('VP9'), isNull);
    expect(ready.chromaRestriction('AV1'), contains('未报告'));
  });

  test('closed bridge errors do not expose the generic Bad state text', () {
    expect(muMuGameErrorText(StateError('Bad state: No element')),
        contains('正在重连'));
    expect(muMuGameErrorText(StateError('本机策略限制')), '本机策略限制');
    expect(muMuGameErrorText(FormatException('回执无效')), '回执无效');
  });

  test('a queued request or a denied edit is not an applied preset', () {
    final pending = MuMuGameFeedback.parse('{"status":"pending","id":3}');
    expect(pending.hasSettings, isFalse);
    expect(pending.requestId, 3);
    final denied = MuMuGameFeedback.parse('{"status":"denied"}');
    expect(denied.hasSettings, isFalse);
    expect(denied.description, contains('权限'));
    expect(() => MuMuGameFeedback.parse('{"status":"applied"}'),
        throwsFormatException);
    expect(() => MuMuGameFeedback.parse(null), throwsStateError);
  });

  test('the panel shows the actual fallback mode and the shared encoder target',
      () {
    final result = MuMuGameFeedback.parse(
        '{"status":"fallback","fps":144,"target":30,"profile":4,"locked":true,'
        '"background":false,"canRestore":true,"resolution":[1920,1080]}');
    expect(result.fps, 144);
    expect(result.encoderTarget, 30);
    expect(result.description, contains('1920 × 1080'));
    expect(result.canRestore, isTrue);
  });

  test('legacy peers do not imply measured settings or wallpaper state', () {
    final legacy = MuMuGameFeedback.parse(
        '{"status":"legacy","fps":90,"profile":90,"locked":false,"canRestore":false}');
    expect(legacy.encoderTarget, isNull);
    expect(legacy.background, isNull);
    expect(legacy.description, contains('不提供回执'));
  });

  test('closed sessions use an explicit unavailable game reply', () {
    final unavailable =
        MuMuGameFeedback.parse('{"status":"unavailable"}');
    expect(unavailable.hasSettings, isFalse);
    expect(unavailable.description, contains('无法应用'));
  });

  test('not-ready replies expose the handshake reason', () {
    final reply = MuMuGameFeedback.parse(
        '{"status":"not_ready","reason":"远端能力尚未完成握手，请连接稳定后重试"}');
    expect(reply.hasSettings, isFalse);
    expect(reply.description, contains('握手'));
  });
}
