import 'dart:convert';

import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/models/mumudesk_host.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  MuMuHostStatus read(
      {String password = 'local',
      String startup = 'auto',
      bool twoFactor = false,
      Map<String, String> changes = const {}}) {
    return MuMuHostStatus.parse(jsonEncode({
      'service': 'running',
      'startup': startup,
      'server': {
        'password': password,
        'twoFactor': twoFactor,
        'options': {
          kOptionStopService: '',
          kOptionApproveMode: 'password',
          kOptionVerificationMethod: 'use-permanent-password',
          'allow-only-conn-window-open': '',
          ...changes,
        },
      },
    }));
  }

  String unattended(MuMuHostStatus host) =>
      host.unattended(installed: true, online: true);

  test('Confirmed device policy overrides a positive heartbeat', () {
    for (final policy in ['frozen', 'banned', 'frozen-pending', 'banned-pending', 'unconfirmed', 'active', null]) {
      final host = MuMuHostStatus.parse(jsonEncode({
        'service': 'running',
        'startup': 'auto',
        'server': {'devicePolicy': policy, 'options': {kOptionStopService: ''}},
      }));
      final issue = host.connectionIssue(1, installed: true);
      expect(issue?.label, {
        'frozen': '本机已被冻结',
        'banned': '本机已被封禁',
        'frozen-pending': '本机已被冻结',
        'banned-pending': '本机已被封禁',
        'unconfirmed': '设备状态未知',
      }[policy]);
      if (policy?.endsWith('-pending') == true) {
        expect(issue?.hint, contains('尚未强制执行'));
      }
    }
  });

  test('Service manager state never substitutes for host response', () {
    for (final raw in [
      '',
      '{}',
      '{"service":"running","startup":"auto","server":null}'
    ]) {
      final host = MuMuHostStatus.parse(raw);
      expect(host.responding, isFalse);
      expect(host.passwordLabel, contains('未确认'));
      expect(unattended(host), isNot(contains('已配置')));
    }
  });

  test('Authentication policy, availability and startup are independent', () {
    expect(read(password: 'preset').passwordLabel, contains('预设'));
    expect(unattended(read(password: 'unset')), contains('请在安全设置'));
    expect(unattended(read(startup: 'manual')), contains('自动运行未确认'));
    expect(unattended(read(twoFactor: true)), contains('二次验证'));
    expect(unattended(read()), contains('另一台电脑确认'));
    expect(read().unattended(installed: false, online: true), contains('便携'));
    expect(
        read().unattended(installed: true, online: false), contains('未确认在线'));
    for (final change in [
      {kOptionApproveMode: 'click'},
      {kOptionVerificationMethod: 'use-temporary-password'},
      {kOptionStopService: 'Y'},
      {'allow-only-conn-window-open': 'Y'},
    ]) {
      expect(unattended(read(changes: change)), isNot(contains('已配置')));
    }
  });

  test('An unconfirmed registration or stopped host cannot appear online', () {
    expect(read().connectionIssue(1, installed: true), isNull);
    expect(read().connectionIssue(-2, installed: true)?.label, '设备注册未确认');
    expect(read().connectionIssue(-3, installed: true)?.label, '状态读取失败');
    expect(read().connectionIssue(-1, installed: true)?.label, '未收到服务响应');
    expect(const MuMuHostStatus().connectionIssue(1, installed: false)?.label,
        '被控进程未响应');
    final host = MuMuHostStatus.parse(jsonEncode({
      'service': 'stopped',
      'startup': 'manual',
      'server': {
        'needsDeployment': true,
        'options': {kOptionStopService: ''},
      },
    }));
    expect(host.connectionIssue(1, installed: true)?.label, '本机服务已停止');
    expect(host.connectionIssue(-2, installed: false)?.label, '设备尚未部署');
  });
}
