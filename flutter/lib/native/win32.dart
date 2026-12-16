import 'dart:async';
import 'dart:convert';
import 'dart:ffi' hide Size;
import 'dart:io';

import 'package:ffi/ffi.dart';

import 'package:win32/win32.dart' as win32;

import '../utils/game_keys.dart';
import '../utils/mumudesk_services.dart';

PadSample? readGamepad(int index) {
  if (!Platform.isWindows || index < 0 || index > 3) return null;
  try {
    return using((arena) {
      final state = arena<win32.XINPUT_STATE>();
      if (win32.XInputGetState(index, state) != 0) return null;
      final pad = state.ref.Gamepad;
      return (
        buttons: pad.wButtons,
        leftX: pad.sThumbLX,
        leftY: pad.sThumbLY,
        rightX: pad.sThumbRX,
        rightY: pad.sThumbRY,
        leftTrigger: pad.bLeftTrigger,
        rightTrigger: pad.bRightTrigger
      );
    });
  } catch (_) {
    return null;
  }
}

/// Get windows target build number.
///
/// [Note]
/// Please use this function wrapped with `Platform.isWindows`.
int getWindowsTargetBuildNumber_() {
  final rtlGetVersion = DynamicLibrary.open('ntdll.dll').lookupFunction<
      Void Function(Pointer<win32.OSVERSIONINFOEX>),
      void Function(Pointer<win32.OSVERSIONINFOEX>)>('RtlGetVersion');
  final osVersionInfo = _getOSVERSIONINFOEXPointer();
  rtlGetVersion(osVersionInfo);
  int buildNumber = osVersionInfo.ref.dwBuildNumber;
  calloc.free(osVersionInfo);
  return buildNumber;
}

/// Get Windows OS version pointer
///
/// [Note]
/// Please use this function wrapped with `Platform.isWindows`.
Pointer<win32.OSVERSIONINFOEX> _getOSVERSIONINFOEXPointer() {
  final pointer = calloc<win32.OSVERSIONINFOEX>();
  pointer.ref
    ..dwOSVersionInfoSize = sizeOf<win32.OSVERSIONINFOEX>()
    ..dwBuildNumber = 0
    ..dwMajorVersion = 0
    ..dwMinorVersion = 0
    ..dwPlatformId = 0
    ..szCSDVersion = ''
    ..wServicePackMajor = 0
    ..wServicePackMinor = 0
    ..wSuiteMask = 0
    ..wProductType = 0
    ..wReserved = 0;
  return pointer;
}

const _generic = win32.CRED_TYPE.CRED_TYPE_GENERIC;
const _maxBlobBytes = 2560; // CRED_MAX_CREDENTIAL_BLOB_SIZE

String? readWindowsCredential(String target) {
  return using((arena) {
    final result = arena<Pointer<win32.CREDENTIAL>>();
    if (win32.CredRead(
            target.toNativeUtf16(allocator: arena), _generic, 0, result) ==
        0) {
      return null;
    }
    final entry = result.value;
    final bytes = entry.ref.CredentialBlobSize;
    final blob = entry.ref.CredentialBlob;
    try {
      if (blob == nullptr ||
          bytes == 0 ||
          bytes.isOdd ||
          bytes > _maxBlobBytes) {
        return null;
      }
      return blob.cast<Utf16>().toDartString(length: bytes ~/ 2);
    } finally {
      if (blob != nullptr) blob.asTypedList(bytes).fillRange(0, bytes, 0);
      win32.CredFree(entry);
    }
  });
}

bool saveWindowsCredential(String target, String password) {
  final bytes = password.length * 2;
  if (bytes == 0 || bytes > _maxBlobBytes) return false;
  return using((arena) {
    final entry = arena<win32.CREDENTIAL>();
    final blob = password.toNativeUtf16(allocator: arena).cast<Uint8>();
    try {
      entry.ref
        ..Type = _generic
        ..TargetName = target.toNativeUtf16(allocator: arena)
        ..CredentialBlob = blob
        ..CredentialBlobSize = bytes
        ..Persist = win32.CRED_PERSIST.CRED_PERSIST_LOCAL_MACHINE;
      return win32.CredWrite(entry, 0) != 0;
    } finally {
      blob.asTypedList(bytes).fillRange(0, bytes, 0);
    }
  });
}

bool deleteWindowsCredential(String target) {
  return using((arena) =>
      win32.CredDelete(target.toNativeUtf16(allocator: arena), _generic, 0) !=
          0 ||
      win32.GetLastError() == win32.WIN32_ERROR.ERROR_NOT_FOUND);
}

bool launchSystemSsh(
    String peerId, int localPort, int remotePort, String username) {
  if (!Platform.isWindows) return false;
  final args = sshArguments(peerId, localPort, remotePort, username);
  return using((arena) {
    final dir = arena<Uint16>(win32.MAX_PATH).cast<Utf16>();
    final length = win32.GetSystemDirectory(dir, win32.MAX_PATH);
    if (length == 0 || length >= win32.MAX_PATH) return false;
    final ssh = dir.toDartString() + r'\OpenSSH\ssh.exe';
    if (!File(ssh).existsSync()) return false;
    return win32.ShellExecute(
            0,
            'open'.toNativeUtf16(allocator: arena),
            ssh.toNativeUtf16(allocator: arena),
            args.join(' ').toNativeUtf16(allocator: arena),
            dir,
            win32.SHOW_WINDOW_CMD.SW_SHOWNORMAL) >
        32;
  });
}

/// Use installed tools only. No shell, elevation, driver installation or
/// firewall changes. Only fixed commands and numeric identifiers are accepted.
Future<String> runUsbTool(String action,
    {int? localPort, String? busId, int? hubPort}) async {
  if (!Platform.isWindows) throw UnsupportedError('Windows');
  final host = const {'state', 'bind', 'unbind'}.contains(action);
  final root = Platform.environment['ProgramW6432'] ??
      Platform.environment['ProgramFiles'];
  final path = host ? r'\usbipd-win\usbipd.exe' : r'\USBip\usbip.exe';
  if (root == null || !File(root + path).existsSync()) {
    throw UnsupportedError(host ? 'usbipd-win' : 'usbip-win2');
  }
  if (busId != null && !UsbDevice.valid(busId)) throw const FormatException();
  final args = switch (action) {
    'state' || 'port' => [action],
    'bind' || 'unbind' when busId != null => [action, '--busid=$busId'],
    'list' ||
    'attach'
        when parseServicePort('$localPort') != null &&
            (action == 'list' || busId != null) =>
      [
        '--tcp-port',
        '$localPort',
        action,
        '-r',
        '127.0.0.1',
        if (action == 'attach') ...['-b', busId!, '--terse']
      ],
    'detach' when hubPort != null && hubPort > 0 && hubPort <= 255 => [
        'detach',
        '-p',
        '$hubPort'
      ],
    _ => throw const FormatException(),
  };
  final process = await Process.start(root + path, args, runInShell: false);
  try {
    final (output, _, code) = await (
      process.stdout.transform(const Utf8Decoder(allowMalformed: true)).join(),
      process.stderr.drain<void>(),
      process.exitCode,
    ).wait.timeout(const Duration(seconds: 90));
    if (code != 0) {
      throw ProcessException(path, const [], 'USB/IP', code);
    }
    return output;
  } on TimeoutException {
    process.kill();
    rethrow;
  }
}
