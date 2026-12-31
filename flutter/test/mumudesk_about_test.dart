import 'package:flutter_hbb/desktop/mumudesk/mumudesk_theme.dart';
import 'package:flutter_hbb/generated_bridge.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_test/flutter_test.dart';

const _metadata = '{"version":"2.7.0-rc12","channel":"beta",'
    '"commit":"A7B56E90DA11","build_date":"2026-12-22 20:24"}';
const _expected = String.fromEnvironment('MUMUDESK_PRODUCT_VERSION',
    defaultValue: '2.7.0-rc12');

class _BuildBinding extends Fake implements RustdeskImpl {
  @override
  String mainGetCommonSync({required String key, dynamic hint}) {
    expect(key, 'mumudesk-build-metadata');
    return _metadata.replaceFirst('2.7.0-rc12', _expected);
  }
}

void main() {
  test('the installed version comes from the build, never the subscription',
      () {
    platformFFI.setBindingForTesting(_BuildBinding());
    expect(kMuMuAppVersion, _expected);
    expect(kMuMuAppVersionLabel, 'v$_expected');
    expect(muMuBuildInfo.buildDate, '2026-12-22 20:24');
    expect(muMuBuildInfo.commit, 'a7b56e9');
  });

  test('a missing or invalid build version falls back to the native version',
      () {
    for (final value in ['', 'dev', '1.0.0-rc0']) {
      expect(
          resolveMuMuBuildInfo(value, _metadata).versionLabel, 'v2.7.0-rc12');
    }
    expect(
        resolveMuMuBuildInfo('2.8.0-beta1', null).versionLabel, 'v2.8.0-beta1');
    final mismatched = resolveMuMuBuildInfo('2.8.0', _metadata);
    expect(mismatched.versionLabel, 'v2.8.0');
    expect(mismatched.commit, '未知（界面与核心版本不一致）');
    expect(mismatched.buildDate, '未知（界面与核心版本不一致）');
  });

  test('unavailable or invalid build fields show a reason', () {
    expect(resolveMuMuBuildInfo('', null).versionLabel, '未知（无法读取构建信息）');
    expect(resolveMuMuBuildInfo('dev', '{').versionLabel, '未知（构建信息格式错误）');
    final info = resolveMuMuBuildInfo('',
        '{"version":"dev","build_date":"2026-02-31 12:00","commit":"unknown"}');
    expect(info.versionLabel, '未知（缺少有效版本号）');
    expect(info.buildDate, '未知（缺少有效构建时间）');
    expect(info.commit, '未知（缺少有效提交哈希）');
  });
}
