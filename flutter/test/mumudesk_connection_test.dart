import 'package:flutter_hbb/desktop/mumudesk/mumudesk_relay_switch.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('actual transport is shown independently from device preference', () {
    expect(muMuRouteSummary(direct: false, transport: 'Relay', forced: false),
        '当前中转 · 偏好优先直连');
    expect(muMuRouteSummary(direct: true, transport: 'UDP', forced: true),
        '当前直连 · UDP · 偏好强制中转');
    expect(muMuRouteSummary(direct: null, transport: 'TCP', forced: false),
        '等待连接结果');
  });
}
