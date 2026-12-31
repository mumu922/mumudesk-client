import 'dart:ffi' as ffi;
import 'dart:ui' show Offset;

import 'package:ffi/ffi.dart';

final class _MuMuPoint extends ffi.Struct {
  @ffi.Int32()
  external int x;

  @ffi.Int32()
  external int y;
}

final _getCursorPos = ffi.DynamicLibrary.open('user32.dll').lookupFunction<
    ffi.Int32 Function(ffi.Pointer<_MuMuPoint>),
    int Function(ffi.Pointer<_MuMuPoint>)>('GetCursorPos');

/// Returns the global mouse cursor position in physical screen pixels on
/// Windows, or null when unavailable. Used by the controlled-side hidden edge
/// handle: the native window has an empty region (no white sliver), so hover
/// restore is detected by polling the cursor against the stored hot zone.
Offset? muMuGlobalCursor() {
  final point = calloc<_MuMuPoint>();
  try {
    if (_getCursorPos(point) == 0) return null;
    return Offset(point.ref.x.toDouble(), point.ref.y.toDouble());
  } catch (_) {
    return null;
  } finally {
    calloc.free(point);
  }
}
