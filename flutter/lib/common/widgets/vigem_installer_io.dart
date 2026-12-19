import 'dart:io';

import '../../common.dart';

Future<void> installBundledViGEmBus() async {
  final executable = File(Platform.resolvedExecutable);
  final installer =
      File('${executable.parent.path}${Platform.pathSeparator}drivers'
          '${Platform.pathSeparator}ViGEmBus_1.22.0_x64_x86_arm64.exe');
  if (!await installer.exists()) {
    showToast('安装包未包含 ViGEmBus 驱动文件，请重新下载完整安装包');
    return;
  }
  try {
    await Process.start(installer.path, const [],
        mode: ProcessStartMode.detached);
    showToast('已打开 ViGEmBus 安装程序，请按 Windows 提示完成安装');
  } catch (_) {
    showToast('无法启动 ViGEmBus 安装程序，请以管理员身份重试');
  }
}
