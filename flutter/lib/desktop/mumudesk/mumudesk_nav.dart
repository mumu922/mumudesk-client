import 'package:flutter/widgets.dart';
import 'package:get/get.dart';

enum MuMuSection { tabs, account }

final Rx<MuMuSection> mumuSection = MuMuSection.tabs.obs;

// One Windows main engine owns both layouts. Keep the same page controller,
// service watchers and account state when switching to the complete native UI.
final mumuNativeLayout = ValueNotifier(false);

class MuMuDesktopLayout extends InheritedWidget {
  final bool native;

  const MuMuDesktopLayout({
    super.key,
    required this.native,
    required super.child,
  });

  static bool isNative(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<MuMuDesktopLayout>()?.native ??
      false;

  @override
  bool updateShouldNotify(MuMuDesktopLayout oldWidget) =>
      native != oldWidget.native;
}
