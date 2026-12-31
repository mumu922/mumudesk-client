import 'dart:io';
import 'dart:isolate';

import 'package:cryptography/cryptography.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../common.dart' show showToast;

Future<void> installBundledViGEmBus() => _launchDriver(
    'ViGEmBus_1.22.0_x64_x86_arm64.exe',
    '89220a7865076b342892f98865f3499fb7c4cfd673159e89d352c360fd014c6a');

Future<void> installUsbServer() => _launchDriver(
    'usbipd-win_5.3.0_x64.msi',
    '1c984914aec944de19b64eff232421439629699f8138e3ddc29301175bc6d938');

Future<void> installUsbClient() => _launchDriver(
    'USBip-0.9.8.1-x64.exe',
    '38cad6d4432b52d5bb9409d9ad03b72fdffc4ada4cd3a48fbeca1a2752a8518a');

Future<void> _launchDriver(String name, String expected) async {
  final uri = File(Platform.resolvedExecutable).parent.uri.resolve('drivers/$name');
  try {
    final actual = await Isolate.run(() async {
      final hash = await Sha256().hash(await File.fromUri(uri).readAsBytes());
      return hash.bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    });
    if (actual != expected) {
      showToast('随包组件校验失败，请重新下载正式包');
      return;
    }
    if (!await launchUrl(uri, mode: LaunchMode.externalApplication)) {
      showToast('系统未打开安装程序，请检查本机权限');
    }
  } on FileSystemException {
    showToast('找不到随包组件，请检查安装目录中的 drivers 文件夹');
  } catch (_) {
    showToast('无法打开安装程序，请检查系统提示');
  }
}
