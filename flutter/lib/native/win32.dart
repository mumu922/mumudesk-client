import 'dart:ffi' hide Size;

import 'package:ffi/ffi.dart';

import 'package:win32/win32.dart' as win32;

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
