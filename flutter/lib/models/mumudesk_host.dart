import 'dart:convert';

import '../consts.dart';

typedef LocalServiceIssue = ({String label, String hint});

/// A missing service response never implies a default permission or an empty password.
class MuMuHostStatus {
  final String service;
  final String startup;
  final String gamepadDriver;
  final String password;
  final Map<String, String> options;
  final bool? twoFactor;
  final bool? printerAdapter;
  final bool needsDeployment;
  final String? devicePolicy;

  const MuMuHostStatus({
    this.service = 'unknown',
    this.startup = 'unknown',
    this.gamepadDriver = 'unknown',
    this.password = 'unknown',
    this.options = const {},
    this.twoFactor,
    this.printerAdapter,
    this.needsDeployment = false,
    this.devicePolicy,
  });

  factory MuMuHostStatus.parse(String raw) {
    try {
      final data = jsonDecode(raw) as Map<String, dynamic>;
      final server = data['server'] as Map<String, dynamic>?;
      return MuMuHostStatus(
        service: data['service'] as String,
        startup: data['startup'] as String,
        gamepadDriver: data['gamepadDriver'] as String? ?? 'unknown',
        password: server?['password'] as String? ?? 'unknown',
        options: Map<String, String>.from(server?['options'] ?? const {}),
        twoFactor: server?['twoFactor'] as bool?,
        printerAdapter: server?['printerAdapter'] as bool?,
        needsDeployment: server?['needsDeployment'] == true,
        devicePolicy: server?['devicePolicy'] as String?,
      );
    } catch (_) {
      return const MuMuHostStatus();
    }
  }

  bool get responding => options.containsKey(kOptionStopService);
  bool get stopped => options[kOptionStopService] == 'Y';
  bool get needsStart =>
      stopped || service == 'stopped' || service == 'missing';
  bool get changing => service == 'starting' || service == 'stopping';

  LocalServiceIssue? connectionIssue(int status, {required bool installed}) {
    const check = '请检查本机服务是否运行，以及各组件版本是否一致。';
    if (stopped) return (label: '远程连接已停用', hint: '本机已停止接受远程连接请求。');
    if (installed && service != 'running') {
      return (
        label: service == 'unknown' ? '服务状态未确认' : '本机服务$serviceLabel',
        hint: check,
      );
    }
    if (!responding) return (label: '被控进程未响应', hint: check);
    if (devicePolicy == 'frozen-pending' || devicePolicy == 'banned-pending') {
      return (
        label: devicePolicy == 'frozen-pending' ? '本机已被冻结' : '本机已被封禁',
        hint: '账号服务已记录，ID 服务器尚未强制执行。请联系管理员核实。',
      );
    }
    // A transient status lookup failure is not a connection failure.  Keep
    // the last known policy and let the service/registration checks below
    // describe actionable problems.  Only explicit frozen/banned policies
    // are shown as restrictions.
    if (devicePolicy == 'frozen' || devicePolicy == 'banned') {
      return (
        label: devicePolicy == 'frozen' ? '本机已被冻结' : '本机已被封禁',
        hint: 'ID 服务器已限制本机远程连接，请联系管理员核实。',
      );
    }
    if (needsDeployment) {
      return (label: '设备尚未部署', hint: '注册服务要求先部署本机，请联系管理员。');
    }
    return switch (status) {
      -3 => (label: '状态读取失败', hint: check),
      -2 => (label: '设备注册未确认', hint: '已收到服务响应，设备注册尚未确认，请稍后再试。'),
      < 0 => (label: '未收到服务响应', hint: '请检查网络和注册服务，客户端会自动重试。'),
      _ => null,
    };
  }

  String get passwordLabel => switch (password) {
        'local' => '已设置本机固定密码',
        'preset' => '正在使用预设密码',
        'unset' => '未设置固定密码',
        _ => '固定密码状态未确认',
      };

  String get serviceLabel => switch (service) {
        'running' => '运行中',
        'stopped' => '已停止',
        'starting' => '正在启动',
        'stopping' => '正在停止',
        'paused' => '已暂停',
        'missing' => '未注册',
        _ => '未能读取',
      };

  String get startupLabel => switch (startup) {
        'auto' => '自动启动',
        'manual' => '手动启动',
        'disabled' => '已禁用',
        'missing' => '未注册',
        _ => '未能读取',
      };

  String unattended({required bool installed, required bool online}) {
    if (!installed) return '便携运行无法保证重启后可连接，请先安装 Windows 版。';
    if (service != 'running') return 'Windows 服务未确认运行，请先检查本机服务。';
    if (!responding) return '被控进程未返回配置，请检查服务和客户端版本。';
    if (stopped) return '本机已停用远程连接。';
    if (options['allow-only-conn-window-open'] == 'Y') {
      return '仅在主窗口打开时接受连接，无法保证无人值守。';
    }
    if (options[kOptionApproveMode] == 'click') return '当前需要本机点击确认。';
    if (options[kOptionVerificationMethod] == 'use-temporary-password') {
      return '当前只接受一次性密码，请在安全设置中允许固定密码。';
    }
    if (password == 'unset') return '请在安全设置中设置固定密码。';
    if (!{'local', 'preset'}.contains(password) ||
        !{'', 'password', 'password-click'}
            .contains(options[kOptionApproveMode]) ||
        !{'', 'use-permanent-password', 'use-both-passwords'}
            .contains(options[kOptionVerificationMethod]) ||
        !options.containsKey('allow-only-conn-window-open') ||
        twoFactor == null) {
      return '未能核实全部登录条件。';
    }
    if (startup != 'auto') return '当前允许固定密码，重启后自动运行未确认。';
    if (!online) return '已配置固定密码和自动启动，本机尚未确认在线。';
    return twoFactor!
        ? '已配置固定密码和自动启动，连接时还需二次验证。'
        : '已配置固定密码和自动启动，实际可达性需从另一台电脑确认。';
  }
}
