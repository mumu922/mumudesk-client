import '../utils/game_keys.dart';

PadSample? readGamepad(int index) => null;
String? gamepadName(int index) => null;
void closeGamepad(int index) {}
bool rumbleGamepad(int index, int motors) => false;

/// No use, for compilation only.
int getWindowsTargetBuildNumber_() {
  return 0;
}

String? readWindowsCredential(String target) => null;
bool saveWindowsCredential(String target, String password) => false;
bool deleteWindowsCredential(String target) => false;

bool launchSystemSsh(
        String peerId, int localPort, int remotePort, String username) =>
    false;
Future<String> runUsbTool(String action,
        {int? localPort, String? busId, int? hubPort}) =>
    throw UnsupportedError('Windows');
