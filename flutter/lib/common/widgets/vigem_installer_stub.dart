import '../../common.dart';

Future<void> installBundledViGEmBus() async {
  showToast('ViGEmBus 仅支持 Windows，请在 Windows MuMuDesk中安装');
}

Future<void> installUsbServer() async => showToast('仅支持 Windows');
Future<void> installUsbClient() async => showToast('仅支持 Windows');
