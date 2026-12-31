import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart';
import 'package:window_size/window_size.dart' as window_size;

Future<void> setWindowsCmWindowBounds(Size size) async {
  window_size.PlatformWindow? window;
  try {
    window = await window_size.getWindowInfo();
  } catch (e) {
    debugPrint('Failed to get the CM window screen: $e');
  }
  final screen = window?.screen;
  if (window == null || screen == null) {
    await windowManager.setSizeAlignment(size, Alignment.topRight);
    return;
  }

  // Keep monitor coordinates and window dimensions in physical pixels.
  final scaledSize = size * window.scaleFactor;
  await windowManager.setBounds(
    Rect.fromLTWH(
      screen.visibleFrame.right - scaledSize.width,
      screen.visibleFrame.top,
      scaledSize.width,
      scaledSize.height,
    ),
    ignoreDevicePixelRatio: true,
  );
}

Future<void> resizeWindowsCmWindowKeepingPosition(Size size) async {
  try {
    final info = await window_size.getWindowInfo();
    final screen = info.screen;
    final current =
        await windowManager.getPosition(ignoreDevicePixelRatio: true);
    final currentSize =
        await windowManager.getSize(ignoreDevicePixelRatio: true);
    if (screen == null) {
      await windowManager.setSize(size);
      return;
    }
    final scaledSize = size * info.scaleFactor;
    final frame = screen.visibleFrame;
    // Keep a bar that sits on the right half of the screen anchored to the
    // right edge, so expanding / shrinking between the bar, the 44x44 icon
    // and the full panel never leaves the window stranded mid-screen.
    final onRight = current.dx + currentSize.width / 2 >=
        frame.left + frame.width / 2;
    final x = onRight
        ? frame.right - scaledSize.width
        : current.dx.clamp(frame.left, frame.right - scaledSize.width);
    final y = current.dy.clamp(frame.top, frame.bottom - scaledSize.height);
    await windowManager.setBounds(
      Rect.fromLTWH(x, y, scaledSize.width, scaledSize.height),
      ignoreDevicePixelRatio: true,
    );
  } catch (e) {
    debugPrint('Failed to resize connection manager in place: $e');
    await windowManager.setSize(size);
  }
}
