import 'dart:async';
import 'dart:convert';
import 'dart:ffi' hide Size;
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';

import 'package:win32/win32.dart' as win32;

import '../utils/game_keys.dart';
import 'sdl_gamepad.dart';
import '../utils/mumudesk_services.dart';

final _sdlPads = SdlGamepads.load();

String? gamepadName(int index) => _sdlPads == null
    ? (readGamepad(index) != null ? 'XInput' : null)
    : _sdlPads!.name(index);

void closeGamepad(int index) => _sdlPads?.close(index);

bool rumbleGamepad(int index, int motors) {
  if (!Platform.isWindows || index < 0 || index > 3 || motors < 0 || motors > 65535) return false;
  if (_sdlPads != null) return _sdlPads!.rumble(index, motors);
  try {
    return using((arena) {
      final v = arena<win32.XINPUT_VIBRATION>();
      v.ref.wLeftMotorSpeed = (motors >> 8) * 257;
      v.ref.wRightMotorSpeed = (motors & 255) * 257;
      return win32.XInputSetState(index, v) == 0;
    });
  } catch (_) {
    return false;
  }
}

PadSample? readGamepad(int index) {
  if (!Platform.isWindows || index < 0 || index > 3) return null;
  if (_sdlPads != null) return _sdlPads!.read(index);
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
    final system = dir.toDartString() + r'\OpenSSH\ssh.exe';
    final ssh = File(system).existsSync()
        ? system
        : File(Platform.resolvedExecutable).parent.path + r'\OpenSSH\ssh.exe';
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

String _usbProgramFiles() => using((arena) {
      final folder = arena<win32.GUID>();
      folder.ref.setGUID(win32.FOLDERID_ProgramFilesX64);
      final output = arena<Pointer<Utf16>>();
      final hr = win32.SHGetKnownFolderPath(folder, 0, 0, output);
      try {
        if (hr < 0 || output.value == nullptr) {
          throw UnsupportedError('Windows Program Files');
        }
        return output.value.toDartString();
      } finally {
        if (output.value != nullptr) win32.CoTaskMemFree(output.value);
      }
    });

/// A user-confirmed host sharing change requires Windows administration.
/// Elevate only the installed program, with a fixed verb and a numeric bus ID.
/// Neither a remote path nor the executable search path is used.
void _changeUsbSharing(String action, String busId) {
  if (!const {'bind', 'unbind'}.contains(action) || !UsbDevice.valid(busId)) {
    throw const FormatException();
  }
  final hr =
      win32.CoInitializeEx(nullptr, win32.COINIT.COINIT_APARTMENTTHREADED);
  if (hr < 0) throw StateError('Windows COM');
  try {
    using((arena) {
      final path = _usbProgramFiles() + r'\usbipd-win\usbipd.exe';
      if (!File(path).existsSync()) throw UnsupportedError('usbipd-win');
      final info = arena<win32.SHELLEXECUTEINFO>();
      const keepProcess = 0x40; // SEE_MASK_NOCLOSEPROCESS
      const synchronousStart = 0x100; // SEE_MASK_NOASYNC
      info.ref
        ..cbSize = sizeOf<win32.SHELLEXECUTEINFO>()
        ..fMask = keepProcess | synchronousStart
        ..lpVerb = 'runas'.toNativeUtf16(allocator: arena)
        ..lpFile = path.toNativeUtf16(allocator: arena)
        ..lpDirectory = File(path).parent.path.toNativeUtf16(allocator: arena)
        ..lpParameters =
            '$action --busid=$busId'.toNativeUtf16(allocator: arena)
        ..nShow = win32.SHOW_WINDOW_CMD.SW_SHOWNORMAL;
      if (win32.ShellExecuteEx(info) == 0 || info.ref.hProcess == 0) {
        throw ProcessException(path, const [], 'USB/IP', win32.GetLastError());
      }
      final handle = info.ref.hProcess;
      try {
        final result = win32.WaitForSingleObject(handle, 90000);
        if (result == 258) throw TimeoutException('USB/IP');
        final code = arena<Uint32>();
        if (result != 0 ||
            win32.GetExitCodeProcess(handle, code) == 0 ||
            code.value != 0) {
          throw ProcessException(path, const [], 'USB/IP', code.value);
        }
      } finally {
        win32.CloseHandle(handle);
      }
    });
  } finally {
    win32.CoUninitialize();
  }
}

/// Listing, client attach and detach run without elevation. No driver
/// installation, firewall changes, shell or persistent client attachment.
Future<String> runUsbTool(String action,
    {int? localPort, String? busId, int? hubPort}) async {
  if (!Platform.isWindows) throw UnsupportedError('Windows');
  if (action == 'bind' || action == 'unbind') {
    if (busId == null) throw const FormatException();
    await Isolate.run(() => _changeUsbSharing(action, busId));
    return '';
  }
  final host = action == 'state';
  final root = _usbProgramFiles();
  final path = host ? r'\usbipd-win\usbipd.exe' : r'\USBip\usbip.exe';
  if (!File(root + path).existsSync()) {
    throw UnsupportedError(host ? 'usbipd-win' : 'usbip-win2');
  }
  if (busId != null && !UsbDevice.valid(busId)) throw const FormatException();
  final args = switch (action) {
    'state' || 'port' => [action],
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
