import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/models/platform_model.dart' show bind;
import 'package:get/get.dart';
import 'package:window_manager/window_manager.dart';

import 'mumudesk_cat.dart';
export 'mumudesk_cat.dart';

const Size kMuMuMainWindowSize = Size(1040, 716);
const Size kMuMuMainWindowMinSize = Size(720, 500);
const double _kMuMuMainWindowMaxWidth = 1220;
const double _kMuMuMainWindowMaxHeight = 860;

Future<void> ensureMuMuMainWindowSize() async {
  if (await windowManager.isMaximized() || await windowManager.isFullScreen()) {
    return;
  }
  final size = await windowManager.getSize();
  final fits = size.width >= kMuMuMainWindowMinSize.width &&
      size.height >= kMuMuMainWindowMinSize.height &&
      size.width <= _kMuMuMainWindowMaxWidth &&
      size.height <= _kMuMuMainWindowMaxHeight;
  if (!fits) {
    await windowManager.setSize(kMuMuMainWindowSize);
  }
}

class MuMuPalette {
  MuMuPalette._();

  static const Color forest = Color(0xFF6153B5);
  static const Color forestDeep = Color(0xFF443B85);
  static const Color forestSoft = Color(0xFF7767CB);
  static const Color teal = Color(0xFF6A56CE);
  static const Color tealDark = Color(0xFF5440AF);
  static const Color mint = Color(0xFFE9E2FF);
  static const Color cream = Color(0xFFF6F5FE);
  static const Color creamDeep = Color(0xFFEAE6FA);
  static const Color surface = Color(0xFFFFFFFF);
  static const Color surfaceMuted = Color(0xFFF9F8FF);
  static const Color border = Color(0xFFE7E3F4);
  static const Color borderStrong = Color(0xFFCBC2EC);
  static const Color ink = Color(0xFF342E50);
  static const Color inkMuted = Color(0xFF6D6788);
  static const Color inkFaint = Color(0xFF736D8D);
  static const Color amber = Color(0xFFAF5B24);
  static const Color amberSoft = Color(0xFFFFE9D4);
  static const Color coral = Color(0xFFD65C73);
  static const Color coralSoft = Color(0xFFFFE6ED);
  static const Color online = Color(0xFF16966E);
  static const Color offline = Color(0xFF9D98B1);
  static const Color shadow = Color(0x14534583);
}

const String kMuMuMonoFontFamily = 'Cascadia Mono';
final muMuBuildInfo = resolveMuMuBuildInfo(
  const String.fromEnvironment('MUMUDESK_PRODUCT_VERSION'),
  _readMuMuBuildMetadata(),
);
String get kMuMuAppVersion => muMuBuildInfo.version;
String get kMuMuAppVersionLabel => muMuBuildInfo.versionLabel;
const String kMuMuAppDisplayName = 'MuMuDesk';
const String kMuMuTextScaleKey = 'mumudesk-text-scale';
const double kMuMuMinTextScale = 0.85;
const double kMuMuMaxTextScale = 1.30;

final RxDouble mumuTextScale = 1.0.obs;

String? _readMuMuBuildMetadata() {
  try {
    return bind.mainGetCommonSync(key: 'mumudesk-build-metadata');
  } catch (_) {
    return null;
  }
}

({String version, String versionLabel, String buildDate, String commit})
    resolveMuMuBuildInfo(String compiledVersion, String? metadata) {
  Map<String, dynamic> fields = const {};
  String? error;
  if (metadata == null || metadata.trim().isEmpty) {
    error = '无法读取构建信息';
  } else {
    try {
      final decoded = jsonDecode(metadata);
      if (decoded is Map<String, dynamic>) {
        fields = decoded;
      } else {
        error = '构建信息格式错误';
      }
    } on FormatException {
      error = '构建信息格式错误';
    }
  }
  String field(String key) => fields[key] is String ? fields[key].trim() : '';
  String unknown(String reason) => '未知（${error ?? reason}）';
  final pattern = RegExp(r'^\d+\.\d+\.\d+(?:-(?:rc|beta)[1-9]\d*)?$');
  final nativeVersion = field('version');
  final version = [compiledVersion.trim(), nativeVersion]
      .firstWhere(pattern.hasMatch, orElse: () => '');
  if (pattern.hasMatch(nativeVersion) && version != nativeVersion) {
    error = '界面与核心版本不一致';
    fields = const {};
  }
  final date = field('build_date');
  final validDate = RegExp(r'^\d{4}-\d{2}-\d{2} \d{2}:\d{2}$').hasMatch(date) &&
      DateTime.tryParse('${date}Z')?.toString().startsWith(date) == true;
  final commit = field('commit');
  return (
    version: version.isEmpty ? 'unknown' : version,
    versionLabel: version.isEmpty ? unknown('缺少有效版本号') : 'v$version',
    buildDate: validDate ? date : unknown('缺少有效构建时间'),
    commit: RegExp(r'^[0-9a-fA-F]{7,64}$').hasMatch(commit)
        ? commit.substring(0, 7).toLowerCase()
        : unknown('缺少有效提交哈希'),
  );
}

double clampMuMuTextScale(double value) =>
    value.clamp(kMuMuMinTextScale, kMuMuMaxTextScale).toDouble();

double parseMuMuTextScale(String raw) =>
    clampMuMuTextScale(double.tryParse(raw.trim()) ?? 1.0);

TextStyle muMuText({
  double fontSize = 14,
  FontWeight fontWeight = FontWeight.w400,
  Color color = MuMuPalette.ink,
  double? height,
  double? letterSpacing,
  bool mono = false,
}) {
  final normalizedSize = fontSize.roundToDouble();
  final normalizedWeight = fontWeight == FontWeight.w400 ? null : fontWeight;
  final normalizedSpacing = letterSpacing == null
      ? null
      : (mono ? letterSpacing : letterSpacing.roundToDouble());
  return TextStyle(
    fontFamily: mono ? kMuMuMonoFontFamily : 'Microsoft YaHei',
    fontFamilyFallback: mono ? const ['Consolas', 'Microsoft YaHei', 'monospace'] : null,
    fontSize: normalizedSize,
    fontWeight: normalizedWeight,
    color: color,
    height: height,
    letterSpacing: normalizedSpacing,
  );
}

ThemeData mumuThemeData() {
  final base = ThemeData(
    useMaterial3: false,
    brightness: Brightness.light,
    fontFamily: 'Microsoft YaHei',
    scaffoldBackgroundColor: MuMuPalette.cream,
    canvasColor: MuMuPalette.cream,
    cardColor: MuMuPalette.surface,
    dividerColor: MuMuPalette.border,
    hintColor: MuMuPalette.inkFaint,
    primaryColor: MuMuPalette.teal,
    splashFactory: NoSplash.splashFactory,
    highlightColor: Colors.transparent,
    hoverColor: MuMuPalette.surfaceMuted,
    visualDensity: VisualDensity.standard,
    colorScheme: const ColorScheme.light(
      primary: MuMuPalette.teal,
      onPrimary: Colors.white,
      secondary: MuMuPalette.amber,
      onSecondary: MuMuPalette.forestDeep,
      surface: MuMuPalette.surface,
      onSurface: MuMuPalette.ink,
      background: MuMuPalette.cream,
      onBackground: MuMuPalette.ink,
      error: MuMuPalette.coral,
      onError: Colors.white,
    ),
  );
  return base.copyWith(
    textTheme: base.textTheme.apply(
      fontFamily: 'Microsoft YaHei',
      bodyColor: MuMuPalette.ink,
      displayColor: MuMuPalette.ink,
    ),
    dialogTheme: DialogTheme(
      backgroundColor: MuMuPalette.surface,
      elevation: 20,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24),
        side: const BorderSide(color: MuMuPalette.border),
      ),
      titleTextStyle: muMuText(fontSize: 18, fontWeight: FontWeight.w700),
    ),
    cardTheme: CardTheme(
      color: MuMuPalette.surface,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(22),
        side: const BorderSide(color: MuMuPalette.border),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: MuMuPalette.surfaceMuted,
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      hintStyle: muMuText(fontSize: 13, color: MuMuPalette.inkFaint),
      labelStyle: muMuText(fontSize: 13, color: MuMuPalette.inkMuted),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: MuMuPalette.border),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: MuMuPalette.border),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: MuMuPalette.teal, width: 1.6),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: MuMuPalette.coral),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: MuMuPalette.coral, width: 1.6),
      ),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        backgroundColor: MuMuPalette.teal,
        foregroundColor: Colors.white,
        disabledBackgroundColor: MuMuPalette.border,
        disabledForegroundColor: MuMuPalette.inkFaint,
        elevation: 0,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        textStyle: muMuText(fontSize: 14, fontWeight: FontWeight.w700),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
        ),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: MuMuPalette.forest,
        backgroundColor: MuMuPalette.surface,
        side: const BorderSide(color: MuMuPalette.borderStrong),
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 6),
        textStyle: muMuText(fontSize: 13.5, fontWeight: FontWeight.w600),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
        ),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: MuMuPalette.teal,
        textStyle: muMuText(fontSize: 13, fontWeight: FontWeight.w600),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
        ),
      ),
    ),
    checkboxTheme: CheckboxThemeData(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(5)),
      side: const BorderSide(color: MuMuPalette.borderStrong, width: 1.5),
      fillColor: MaterialStateProperty.resolveWith(
        (states) => states.contains(MaterialState.selected)
            ? MuMuPalette.teal
            : Colors.transparent,
      ),
      checkColor: MaterialStateProperty.all(Colors.white),
    ),
    radioTheme: RadioThemeData(
      fillColor: MaterialStateProperty.resolveWith(
        (states) => states.contains(MaterialState.selected)
            ? MuMuPalette.teal
            : MuMuPalette.borderStrong,
      ),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected)
            ? Colors.white
            : MuMuPalette.inkMuted,
      ),
      thumbIcon: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected)
            ? const Icon(Icons.check_rounded,
                color: MuMuPalette.tealDark, size: 16)
            : const Icon(Icons.remove_rounded, color: Colors.white, size: 16),
      ),
      trackColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected)
            ? states.contains(WidgetState.disabled)
                ? MuMuPalette.inkMuted
                : MuMuPalette.teal
            : MuMuPalette.creamDeep,
      ),
      trackOutlineColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected)
            ? Colors.transparent
            : MuMuPalette.inkFaint,
      ),
      trackOutlineWidth: const WidgetStatePropertyAll(1.2),
      overlayColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.pressed)) return const Color(0x336A56CE);
        if (states.contains(WidgetState.focused)) return const Color(0x296A56CE);
        if (states.contains(WidgetState.hovered)) return const Color(0x1F6A56CE);
        return null;
      }),
    ),
    sliderTheme: const SliderThemeData(
      activeTrackColor: MuMuPalette.teal,
      inactiveTrackColor: MuMuPalette.creamDeep,
      thumbColor: MuMuPalette.teal,
      overlayColor: Color(0x1F6A56CE),
      trackHeight: 4,
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(
      color: MuMuPalette.teal,
      linearTrackColor: MuMuPalette.creamDeep,
    ),
    menuBarTheme: MenuBarThemeData(
      style: MenuStyle(
        backgroundColor: MaterialStateProperty.all(MuMuPalette.surface),
        elevation: MaterialStateProperty.all(4),
        shape: MaterialStateProperty.all(
          RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: const BorderSide(color: MuMuPalette.border),
          ),
        ),
      ),
    ),
    menuTheme: MenuThemeData(
      style: MenuStyle(
        backgroundColor: MaterialStateProperty.all(MuMuPalette.surface),
        elevation: MaterialStateProperty.all(6),
        shape: MaterialStateProperty.all(
          RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: const BorderSide(color: MuMuPalette.border),
          ),
        ),
      ),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: MuMuPalette.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: MuMuPalette.border),
      ),
      textStyle: muMuText(fontSize: 13.5),
    ),
    tooltipTheme: TooltipThemeData(
      waitDuration: const Duration(milliseconds: 450),
      decoration: BoxDecoration(
        color: MuMuPalette.forestDeep,
        borderRadius: BorderRadius.circular(8),
      ),
      textStyle: muMuText(fontSize: 12, color: Colors.white),
    ),
    scrollbarTheme: ScrollbarThemeData(
      thickness: MaterialStateProperty.all(6),
      radius: const Radius.circular(99),
      thumbColor: MaterialStateProperty.all(MuMuPalette.borderStrong),
    ),
  );
}

class MuMuBrandMark extends StatelessWidget {
  final double size;
  final double padding;
  final Color background;
  final double radius;

  const MuMuBrandMark({
    Key? key,
    this.size = 44,
    this.padding = 4,
    this.background = MuMuPalette.surface,
    this.radius = 14,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      padding: EdgeInsets.all(padding),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(radius),
      ),
      child: MuMuCat(size: size - padding * 2, paws: true),
    );
  }
}

class MuMuCard extends StatelessWidget {
  final String title;
  final String? subtitle;
  final IconData? icon;
  final List<Widget> children;
  final Widget? trailing;
  final EdgeInsetsGeometry padding;

  const MuMuCard({
    Key? key,
    required this.title,
    this.subtitle,
    this.icon,
    required this.children,
    this.trailing,
    this.padding = const EdgeInsets.fromLTRB(22, 20, 22, 22),
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: MuMuPalette.surface,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: MuMuPalette.border),
        boxShadow: const [
          BoxShadow(
            color: Color(0x121F322C),
            blurRadius: 20,
            offset: Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (icon != null) ...[
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: MuMuPalette.amberSoft.withOpacity(0.8),
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: Icon(icon, size: 19, color: MuMuPalette.amber),
                ),
                const SizedBox(width: 12),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: muMuText(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: MuMuPalette.ink,
                      ),
                    ),
                    if (subtitle != null && subtitle!.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Text(
                        subtitle!,
                        style: muMuText(
                          fontSize: 12,
                          color: MuMuPalette.inkMuted,
                          height: 1.45,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (trailing != null) trailing!,
            ],
          ),
          if (children.isNotEmpty) ...[
            const SizedBox(height: 16),
            ...children,
          ],
        ],
      ),
    );
  }
}

class MuMuSelectOption<T> {
  final T value;
  final String label;

  const MuMuSelectOption({required this.value, required this.label});
}

class MuMuSelect<T> extends StatelessWidget {
  final T value;
  final List<MuMuSelectOption<T>> options;
  final ValueChanged<T>? onChanged;
  final double? width;

  const MuMuSelect({
    Key? key,
    required this.value,
    required this.options,
    required this.onChanged,
    this.width,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final hasValue = options.any((option) => option.value == value);
    final selected = hasValue ? value : options.first.value;
    final dropdown = Container(
      height: 42,
      padding: const EdgeInsets.symmetric(horizontal: 13),
      decoration: BoxDecoration(
        color: MuMuPalette.surfaceMuted,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: MuMuPalette.border),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<T>(
          value: selected,
          isExpanded: true,
          isDense: true,
          icon: const Icon(
            Icons.expand_more_rounded,
            color: MuMuPalette.inkMuted,
            size: 20,
          ),
          dropdownColor: MuMuPalette.surface,
          borderRadius: BorderRadius.circular(14),
          style: muMuText(fontSize: 13.5, color: MuMuPalette.ink),
          onChanged: onChanged == null
              ? null
              : (next) {
                  if (next != null) onChanged!(next);
                },
          items: options
              .map(
                (option) => DropdownMenuItem<T>(
                  value: option.value,
                  child: Text(
                    option.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              )
              .toList(),
        ),
      ),
    );
    if (width == null) return dropdown;
    return SizedBox(width: width, child: dropdown);
  }
}

class MuMuConnectingView extends StatefulWidget {
  final String title;
  final String subtitle;
  final VoidCallback? onCancel;

  const MuMuConnectingView({
    Key? key,
    this.title = '正在连接',
    this.subtitle = '正在与对方设备建立加密连接，请稍候…',
    this.onCancel,
  }) : super(key: key);

  @override
  State<MuMuConnectingView> createState() => _MuMuConnectingViewState();
}

class _MuMuConnectingViewState extends State<MuMuConnectingView>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1800),
    )..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 322,
      padding: const EdgeInsets.fromLTRB(28, 30, 28, 24),
      decoration: BoxDecoration(
        color: MuMuPalette.surface,
        borderRadius: BorderRadius.circular(28),
        border: Border.all(color: MuMuPalette.border),
        boxShadow: const [
          BoxShadow(
            color: Color(0x3322352F),
            blurRadius: 36,
            offset: Offset(0, 16),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 120,
            height: 120,
            child: AnimatedBuilder(
              animation: _controller,
              builder: (context, child) {
                final t = _controller.value;
                return Stack(
                  alignment: Alignment.center,
                  children: [
                    for (var i = 0; i < 3; i++) _pulseRing((t + i / 3) % 1.0),
                    child!,
                  ],
                );
              },
              child: Container(
                width: 68,
                height: 68,
                padding: const EdgeInsets.all(7),
                decoration: BoxDecoration(
                  color: MuMuPalette.forest,
                  borderRadius: BorderRadius.circular(22),
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x336A56CE),
                      blurRadius: 20,
                      offset: Offset(0, 8),
                    ),
                  ],
                ),
                child: const MuMuCat(size: 52, paws: true),
              ),
            ),
          ),
          const SizedBox(height: 16),
          Text(
            widget.title,
            textAlign: TextAlign.center,
            style: muMuText(
              fontSize: 19,
              fontWeight: FontWeight.w800,
              color: MuMuPalette.ink,
            ),
          ),
          const SizedBox(height: 7),
          Text(
            widget.subtitle,
            textAlign: TextAlign.center,
            style: muMuText(
              fontSize: 12.5,
              color: MuMuPalette.inkMuted,
              height: 1.55,
            ),
          ),
          const SizedBox(height: 14),
          AnimatedBuilder(
            animation: _controller,
            builder: (context, _) {
              final t = _controller.value;
              return Row(
                mainAxisSize: MainAxisSize.min,
                children: List.generate(3, (index) {
                  final phase = (t + index * 0.18) % 1.0;
                  final glow = (1 - (phase - 0.5).abs() * 2).clamp(0.25, 1.0);
                  return Container(
                    width: 6,
                    height: 6,
                    margin: const EdgeInsets.symmetric(horizontal: 3.5),
                    decoration: BoxDecoration(
                      color: MuMuPalette.teal.withOpacity(glow.toDouble()),
                      shape: BoxShape.circle,
                    ),
                  );
                }),
              );
            },
          ),
          if (widget.onCancel != null) ...[
            const SizedBox(height: 20),
            SizedBox(
              width: double.infinity,
              height: 40,
              child: OutlinedButton(
                onPressed: widget.onCancel,
                child: Text(
                  '取消连接',
                  style: muMuText(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: MuMuPalette.ink,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _pulseRing(double t) {
    final size = 68.0 + 50.0 * t;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(
          color: MuMuPalette.teal.withOpacity((1 - t) * 0.32),
          width: 1.5,
        ),
        color: MuMuPalette.teal.withOpacity((1 - t) * 0.035),
      ),
    );
  }
}

class MuMuSettingSwitch extends StatelessWidget {
  static final _base = ThemeData.light(useMaterial3: true);
  final bool value;
  final ValueChanged<bool>? onChanged;

  const MuMuSettingSwitch({super.key, required this.value, this.onChanged});

  @override
  Widget build(BuildContext context) {
    final enabled = onChanged != null;
    return Row(mainAxisSize: MainAxisSize.min, children: [
      ExcludeSemantics(
        child: AnimatedDefaultTextStyle(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          style: muMuText(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: value && enabled ? MuMuPalette.tealDark : MuMuPalette.inkMuted,
          ),
          child: Text(value ? '开' : '关'),
        ),
      ),
      const SizedBox(width: 5),
      Theme(
        data: _base.copyWith(switchTheme: SwitchTheme.of(context)),
        child: Switch(value: value, onChanged: onChanged),
      ),
    ]);
  }
}

class MuMuSettingsCard extends StatelessWidget {
  final String title;
  final String? subtitle;
  final IconData? icon;
  final List<Widget> children;
  final Widget? trailing;
  final EdgeInsetsGeometry padding;

  const MuMuSettingsCard({
    Key? key,
    required this.title,
    this.subtitle,
    this.icon,
    required this.children,
    this.trailing,
    this.padding = const EdgeInsets.fromLTRB(20, 18, 20, 18),
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Container(
        width: double.infinity,
        padding: padding,
        decoration: BoxDecoration(
          color: MuMuPalette.surface,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: MuMuPalette.border),
          boxShadow: const [
            BoxShadow(
              color: Color(0x121F322C),
              blurRadius: 18,
              offset: Offset(0, 7),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (icon != null) ...[
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: MuMuPalette.amberSoft.withOpacity(0.8),
                      borderRadius: BorderRadius.circular(11),
                    ),
                    child: Icon(icon, size: 18, color: MuMuPalette.amber),
                  ),
                  const SizedBox(width: 11),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: muMuText(
                          fontSize: 15.5,
                          fontWeight: FontWeight.w800,
                          color: MuMuPalette.ink,
                        ),
                      ),
                      if (subtitle != null && subtitle!.isNotEmpty) ...[
                        const SizedBox(height: 3),
                        Text(
                          subtitle!,
                          style: muMuText(
                            fontSize: 12,
                            color: MuMuPalette.inkMuted,
                            height: 1.45,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (trailing != null) trailing!,
              ],
            ),
            if (children.isNotEmpty) ...[
              const SizedBox(height: 12),
              ...children,
            ],
          ],
        ),
      ),
    );
  }
}

/// Shared page chrome for MuMuDesk surfaces that still use the upstream
/// session model underneath. It keeps the interaction and protocol paths
/// intact while giving every window the same rounded, friendly visual frame.
class MuMuPageSurface extends StatelessWidget {
  final String title;
  final String subtitle;
  final IconData icon;
  final Widget child;
  final Widget? trailing;
  final bool scroll;

  const MuMuPageSurface({
    Key? key,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.child,
    this.trailing,
    this.scroll = false,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final body = scroll
        ? SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
            child: child,
          )
        : Padding(
            padding: const EdgeInsets.fromLTRB(18, 0, 18, 18),
            child: child,
          );
    return DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [MuMuPalette.cream, Color(0xFFF6F3FF), Color(0xFFFFEFF4)],
        ),
      ),
      child: Stack(
        children: [
          const Positioned.fill(
            child: IgnorePointer(
                child: CustomPaint(painter: _MuMuCatPatternPainter())),
          ),
          Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 12, 18, 10),
                child: Row(
                  children: [
                    Container(
                      width: 42,
                      height: 42,
                      decoration: BoxDecoration(
                        color: MuMuPalette.forest,
                        borderRadius: BorderRadius.circular(15),
                      ),
                      padding: const EdgeInsets.all(7),
                      child: Icon(icon, color: Colors.white, size: 22),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(title,
                              style: muMuText(
                                  fontSize: 19, fontWeight: FontWeight.w800)),
                          const SizedBox(height: 3),
                          Text(subtitle,
                              style: muMuText(
                                  fontSize: 12, color: MuMuPalette.inkMuted)),
                        ],
                      ),
                    ),
                    if (trailing != null) trailing!,
                  ],
                ),
              ),
              Expanded(child: body),
            ],
          ),
        ],
      ),
    );
  }
}

/// A non-blocking ribbon used above an active remote session or transfer
/// surface. The child remains the owner of input and protocol events.
class MuMuSessionChrome extends StatelessWidget {
  final String title;
  final String subtitle;
  final Widget child;
  final Widget? trailing;

  const MuMuSessionChrome({
    Key? key,
    required this.title,
    required this.subtitle,
    required this.child,
    this.trailing,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        Positioned.fill(child: child),
        Positioned(
          top: 12,
          left: 14,
          right: 14,
          child: IgnorePointer(
            ignoring: trailing == null,
            child: Align(
              alignment: Alignment.topCenter,
              child: Container(
                constraints: const BoxConstraints(maxWidth: 760),
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                decoration: BoxDecoration(
                  color: MuMuPalette.forestDeep.withOpacity(0.92),
                  borderRadius: BorderRadius.circular(18),
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x33000000),
                      blurRadius: 16,
                      offset: Offset(0, 6),
                    ),
                  ],
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.pets_rounded,
                        size: 17, color: MuMuPalette.mint),
                    const SizedBox(width: 8),
                    Text(title,
                        style: muMuText(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w800,
                            color: Colors.white)),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(subtitle,
                          overflow: TextOverflow.ellipsis,
                          style:
                              muMuText(fontSize: 11, color: MuMuPalette.mint)),
                    ),
                    if (trailing != null) ...[
                      const SizedBox(width: 8),
                      trailing!,
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class MuMuAuthorizationDialog extends StatelessWidget {
  final String title;
  final String message;
  final VoidCallback onCancel;

  const MuMuAuthorizationDialog({
    Key? key,
    required this.title,
    required this.message,
    required this.onCancel,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 420),
        padding: const EdgeInsets.fromLTRB(24, 24, 24, 18),
        decoration: BoxDecoration(
          color: MuMuPalette.surface,
          borderRadius: BorderRadius.circular(26),
          border: Border.all(color: MuMuPalette.border),
          boxShadow: const [
            BoxShadow(
              color: Color(0x3322352F),
              blurRadius: 32,
              offset: Offset(0, 14),
            ),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 64,
              height: 64,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: MuMuPalette.amberSoft,
                borderRadius: BorderRadius.circular(22),
              ),
              child: const MuMuCat(paws: true),
            ),
            const SizedBox(height: 14),
            Text(title,
                textAlign: TextAlign.center,
                style: muMuText(fontSize: 19, fontWeight: FontWeight.w800)),
            const SizedBox(height: 8),
            Text(message,
                textAlign: TextAlign.center,
                style: muMuText(
                    fontSize: 13, color: MuMuPalette.inkMuted, height: 1.55)),
            const SizedBox(height: 18),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                icon: const Icon(Icons.close_rounded, size: 17),
                label: const Text('取消连接'),
                onPressed: onCancel,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MuMuCatPatternPainter extends CustomPainter {
  const _MuMuCatPatternPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = MuMuPalette.amber.withOpacity(0.08)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4;
    for (var i = 0; i < 6; i++) {
      final x = size.width - 100.0 - i * 36;
      final y = 42.0 + i * 28;
      canvas.drawCircle(Offset(x, y), 18 + i * 5.0, paint);
    }
    canvas.drawArc(
      Rect.fromLTWH(size.width - 210, size.height - 150, 150, 100),
      3.2,
      2.2,
      false,
      paint,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
