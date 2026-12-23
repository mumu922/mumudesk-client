import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/desktop/mumudesk/mumudesk_theme.dart';
import 'package:flutter_hbb/desktop/mumudesk/mumudesk_update.dart';
import 'package:flutter_hbb/generated_bridge.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_test/flutter_test.dart';

class _UpdateBinding extends Fake implements RustdeskImpl {
  final calls = <String, Completer<String>>{};
  final cancellations = <String>[];
  String channel = '';
  String progress = 'check';
  bool failCancel = false;
  String fallback = 'requested';

  @override
  String mainGetLocalOption({required String key, dynamic hint}) => channel;

  @override
  Future<void> mainSetLocalOption(
      {required String key, required String value, dynamic hint}) async {
    expect(key, 'mumudesk-update-channel');
    channel = value;
  }

  @override
  String mainGetCommonSync({required String key, dynamic hint}) {
    if (key == 'mumudesk-update-begin') return '${calls.length + 1}';
    if (key.startsWith('mumudesk-update-cancel/')) {
      if (fallback == 'error') throw StateError('取消接口异常');
      cancellations.add(key.split('/').last);
      return fallback;
    }
    if (key == 'mumudesk-update-progress/${calls.length}') {
      if (progress == 'error') throw StateError('进度不可用');
      return jsonEncode({'phase': progress, 'bytes': 524288});
    }
    throw StateError('Unexpected key $key');
  }

  @override
  Future<void> mainSetCommon(
      {required String key, required String value, dynamic hint}) async {
    expect(key, 'mumudesk-update-cancel');
    if (failCancel) throw StateError('取消接口异常');
    cancellations.add(value);
  }

  @override
  Future<String> mainGetCommon({required String key, dynamic hint}) {
    return (calls[key] = Completer<String>()).future;
  }

  void finish(String key, Map<String, dynamic> reply) =>
      calls['mumudesk-update/$key']!.complete(jsonEncode(reply));
}

Future<void> _render(WidgetTester tester) async {
  await tester.pumpWidget(const MaterialApp(
    home: Scaffold(body: MuMuUpdateCard()),
  ));
}

Future<void> _tap(WidgetTester tester, String label) async {
  await tester.tap(find.text(label).last);
  await tester.pump();
}

void main() {
  late _UpdateBinding binding;
  const available = {
    'state': 'available',
    'version': 'v2.0.0',
    'size': 1048576,
    'hash': 'abc',
  };

  setUp(() {
    binding = _UpdateBinding();
    platformFFI.setBindingForTesting(binding);
  });

  testWidgets(
      'checking is visible and only the final receipt confirms cancellation',
      (tester) async {
    await _render(tester);
    expect(find.text('当前版本 $kMuMuAppVersionLabel'), findsOneWidget);
    await _tap(tester, '检查更新');
    expect(find.text('正在检查正式版更新…'), findsOneWidget);
    expect(find.text('检查中…'), findsOneWidget);
    await _tap(tester, '取消当前任务');
    await tester.pump(const Duration(milliseconds: 500));
    expect(binding.cancellations, ['1']);
    expect(find.text('正在取消…'), findsOneWidget);
    expect(find.textContaining('已取消'), findsNothing);
    binding.finish('1/stable/check', {'state': 'cancelled'});
    await tester.pumpAndSettle();
    expect(find.textContaining('已取消'), findsOneWidget);
  });

  for (final download in [false, true]) {
    testWidgets(
        'channel change waits for ${download ? 'download' : 'check'} to exit',
        (tester) async {
      await _render(tester);
      await _tap(tester, '检查更新');
      if (download) {
        binding.finish('1/stable/check', available);
        await tester.pump();
        await _tap(tester, '下载并校验');
        binding.progress = 'download';
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.text('0.50 MiB / 1.00 MiB'), findsOneWidget);
      }
      await tester.tap(find.byType(DropdownButton<String>));
      await tester.pump();
      await _tap(tester, 'RC 测试版');
      await tester.pump(const Duration(milliseconds: 500));
      expect(binding.cancellations, [download ? '2' : '1']);
      expect(binding.channel, isEmpty);
      expect(find.text('正在取消…'), findsOneWidget);
      expect(
          tester.widget<OutlinedButton>(find.byType(OutlinedButton)).onPressed,
          isNull);
      binding.finish(download ? '2/stable/stage/abc' : '1/stable/check',
          download ? {'state': 'cancelled'} : available);
      await tester.pumpAndSettle();
      expect(binding.channel, 'rc');
      expect(find.textContaining('v2.0.0'), findsNothing);
      await _tap(tester, '检查更新');
      binding.finish('${download ? 3 : 2}/rc/check', {'state': 'current'});
      await tester.pumpAndSettle();
      expect(find.text('RC 测试版通道暂无更高版本。'), findsOneWidget);
    });
  }

  testWidgets(
      'cancellation failure unlocks the UI and stale replies cannot overwrite a retry',
      (tester) async {
    binding.failCancel = true;
    binding.fallback = 'error';
    await _render(tester);
    await _tap(tester, '检查更新');
    await _tap(tester, '取消当前任务');
    await tester.pumpAndSettle();
    expect(find.textContaining('取消失败'), findsOneWidget);
    await _tap(tester, '检查更新');
    binding.finish('1/stable/check', available);
    await tester.pump();
    expect(find.text('正在检查正式版更新…'), findsOneWidget);
    binding.finish('2/stable/check', {'state': 'current'});
    await tester.pumpAndSettle();
    expect(find.textContaining('已取消'), findsNothing);
    expect(find.textContaining('暂无更高版本'), findsOneWidget);
  });

  testWidgets('a failed sync cancellation falls back to the same task id',
      (tester) async {
    binding.fallback = 'error';
    await _render(tester);
    await _tap(tester, '检查更新');
    await _tap(tester, '取消当前任务');
    expect(binding.cancellations, ['1']);
    expect(find.text('正在取消…'), findsOneWidget);
    binding.finish('1/stable/check', {'state': 'cancelled'});
    await tester.pumpAndSettle();
    expect(find.textContaining('已取消'), findsOneWidget);
  });

  testWidgets('an update error is not replaced by queued channel feedback',
      (tester) async {
    await _render(tester);
    await _tap(tester, '检查更新');
    await tester.tap(find.byType(DropdownButton<String>));
    await tester.pump();
    await _tap(tester, 'RC 测试版');
    await tester.pump(const Duration(milliseconds: 100));
    binding.finish('1/stable/check', {
      'state': 'error',
      'phase': 'check',
      'message': '网络连接失败',
    });
    await tester.pumpAndSettle();
    expect(find.text('检查阶段：网络连接失败'), findsOneWidget);
    expect(find.textContaining('已切换到RC'), findsNothing);
    expect(binding.channel, isEmpty);
  });

  testWidgets('checks, downloads and verification errors name the stage once',
      (tester) async {
    binding.channel = 'beta';
    await _render(tester);
    await _tap(tester, '检查更新');
    binding.finish(
        '1/beta/check', {'state': 'error', 'phase': 'beta', 'message': '查询失败'});
    await tester.pumpAndSettle();
    expect(find.text('检查阶段：查询失败'), findsOneWidget);
    for (final (index, phase, label) in [
      (2, 'download', '下载阶段'),
      (4, 'verify', '校验阶段')
    ]) {
      await _tap(tester, '检查更新');
      binding.finish('$index/beta/check', available);
      await tester.pump();
      await _tap(tester, '下载并校验');
      binding.finish('${index + 1}/beta/stage/abc',
          {'state': 'error', 'phase': phase, 'message': '$label：文件异常'});
      await tester.pumpAndSettle();
      expect(find.text('$label：文件异常'), findsOneWidget);
      expect(find.textContaining('文件异常'), findsOneWidget);
    }
  });

  testWidgets('installation disables cancellation and channel selection',
      (tester) async {
    await _render(tester);
    await _tap(tester, '检查更新');
    binding.finish(
        '1/stable/check', {...available, 'state': 'ready', 'installed': true});
    await tester.pump();
    await _tap(tester, '安装并重启');
    expect(find.text('正在检查安装条件…'), findsOneWidget);
    binding.progress = 'verify';
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('正在校验更新包的 SHA-256…'), findsOneWidget);
    binding.progress = 'apply';
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('正在安装，不可取消'), findsOneWidget);
    expect(
        tester
            .widget<DropdownButton<String>>(find.byType(DropdownButton<String>))
            .onChanged,
        isNull);
    await _tap(tester, '取消当前任务');
    expect(binding.cancellations, isEmpty);
    binding.finish('2/stable/apply/abc',
        {'state': 'error', 'phase': 'apply', 'message': '请先断开会话'});
    await tester.pumpAndSettle();
    expect(find.text('安装阶段：请先断开会话'), findsOneWidget);
  });

  testWidgets('install wins a cancel arriving between two progress samples',
      (tester) async {
    await _render(tester);
    await _tap(tester, '检查更新');
    binding.finish(
        '1/stable/check', {...available, 'state': 'ready', 'installed': true});
    await tester.pump();
    await _tap(tester, '安装并重启');
    binding.progress = 'error';
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('进度暂时不可用'), findsOneWidget);
    binding.progress = 'verify';
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('正在校验更新包的 SHA-256…'), findsOneWidget);
    binding.fallback = 'installing';
    await _tap(tester, '取消当前任务');
    expect(find.text('正在安装，不可取消'), findsOneWidget);
    expect(find.textContaining('已取消'), findsNothing);
    binding.finish('2/stable/apply/abc', {'state': 'launched'});
    await tester.pumpAndSettle();
    expect(find.textContaining('已交给 Windows 安装'), findsOneWidget);
  });

  testWidgets('closing the card cancels a pending check', (tester) async {
    await _render(tester);
    await _tap(tester, '检查更新');
    await tester.pumpWidget(const SizedBox());
    expect(binding.cancellations, ['1']);
    binding.finish('1/stable/check', {'state': 'cancelled'});
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
