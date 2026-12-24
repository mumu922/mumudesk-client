import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart' hide Dialog;
import 'package:flutter_hbb/common/widgets/toolbar.dart'
    show getVirtualDisplayMenuChildren, showVirtualDisplayMenu;
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/models/model.dart' show FFI;
import 'package:flutter_hbb/models/platform_model.dart' show bind;

import 'mumudesk_game_feedback.dart';
import 'mumudesk_theme.dart';
import 'mumudesk_relay_switch.dart';

class MuMuGameModePanel extends StatefulWidget {
  final String id;
  final FFI ffi;

  const MuMuGameModePanel({super.key, required this.id, required this.ffi});

  @override
  State<MuMuGameModePanel> createState() => _MuMuGameModePanelState();
}

class _MuMuGameModePanelState extends State<MuMuGameModePanel> {
  MuMuGameFeedback? _capabilities;
  int _profile = 0;
  String _quality = 'balanced';
  String _viewStyle = kRemoteViewStyleAdaptive;
  double _bitrate = kDefaultQuality;
  int _fps = kDefaultFps.toInt();
  bool _lockFps = false;
  bool? _showDesktopBackground;
  bool _waiting = false;
  bool _canRestore = false;
  int? _grayscaleDisplay;
  bool _grayscaleEncoded = false;
  bool _hdrSupported = false;
  String _hdrState = 'off';
  Timer? _hdrTimer;
  int _hdrRequest = 0;

  bool get _hdrRunning =>
      const {'opening', 'waiting', 'live', 'hidden'}.contains(_hdrState);

  @override
  void dispose() {
    _hdrTimer?.cancel();
    super.dispose();
  }

  Future<void> _hdr([String argument = '']) async {
    _hdrTimer?.cancel();
    final request = ++_hdrRequest;
    String state;
    try {
      state = await bind.sessionGetCommon(sessionId: sessionId,
          key: 'mumudesk-game-hdr', param: argument)
          .timeout(const Duration(seconds: 3)) ?? 'lost';
    } catch (_) {
      state = 'lost';
    }
    if (!mounted || request != _hdrRequest) return;
    if (_hdrState != state) setState(() => _hdrState = state);
    if (_hdrRunning || (state == 'busy' && argument.isNotEmpty)) {
      _hdrTimer = Timer(const Duration(seconds: 1), () => _hdr());
    }
  }

  String get _hdrText => switch (_hdrState) {
    'opening' => '正在检查主控端的 Windows HDR 输出',
    'waiting' => '正在获取远端 HDR 首帧，静止桌面会自动请求刷新',
    'live' => '独立窗口正在预览 scRGB 画面，操作仍在主窗口进行',
    'hidden' => '预览窗口被遮挡或最小化',
    'busy' => '请先关闭灰度或已有预览后重试',
    'local' => '请在支持 10 位输出的主控屏幕启用 Windows HDR',
    'remote' => '未取得 HDR 画面，请检查远端 HDR、横屏、DXGI 采集和屏幕订阅',
    'timeout' => '远端未及时返回 HDR 画面，预览已结束',
    'invalid' => 'HDR 数据无效，预览已结束',
    'lost' => '会话已变化，请重新打开游戏模式',
    _ when !_hdrSupported => '对端未报告 HDR 预览能力',
    _ when (_grayscaleDisplay ?? -1) >= 0 => '请先关闭黑白极速',
    _ when ffi.ffiModel.pi.currentDisplay < 0 => '请先选择单个远程屏幕',
    _ => '独立只读窗口，最高 1280 × 720、10 帧/秒。两端需开启 HDR，建议高速局域网。',
  };
  int? _encoderTarget;
  String _feedback = '';
  bool _failed = false;
  bool _loading = true;
  Object? _loadError;

  FFI get ffi => widget.ffi;
  SessionID get sessionId => ffi.sessionId;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<MuMuGameFeedback> _request(Map<String, Object> edit) async {
    Future<String?> call(String key, String param) async {
      if (ffi.closed) {
        throw StateError('会话已关闭或正在重连');
      }
      try {
        return await bind
            .sessionGetCommon(sessionId: sessionId, key: key, param: param)
            .timeout(const Duration(seconds: 10));
      } on StateError catch (error) {
        // Rust's Option bridge can report a closed session as `Bad state`.
        // Keep the panel actionable and avoid exposing that implementation
        // detail as the user-facing error.
        if (error.toString().contains('Bad state')) {
          throw StateError('会话已关闭或正在重连');
        }
        rethrow;
      }
    }
    var reply = MuMuGameFeedback.parse(
        await call('mumudesk-game-request', jsonEncode(edit)));
    final timer = Stopwatch()..start();
    while (reply.status == 'pending') {
      if (timer.elapsed.inSeconds >= 10) {
        throw StateError('远端未及时确认，请刷新');
      }
      await Future<void>.delayed(const Duration(milliseconds: 120));
      if (!mounted) throw StateError('面板已关闭');
      reply = MuMuGameFeedback.parse(
          await call('mumudesk-game-result', '${reply.requestId}'));
    }
    return reply;
  }

  Future<void> _load() => _change('query');

  Future<void> _change(String action,
      [Map<String, Object> args = const {}]) async {
    if (_waiting || !mounted) return;
    setState(() {
      _waiting = true;
      _loadError = null;
    });
    try {
      var reply = await _request({'action': action, ...args});
      if (action == 'grayscale' && args['display'] != -1) {
        for (var i = 0; i < 5 && mounted && reply.status == 'applied' &&
            reply.grayscaleDisplay == args['display'] && !reply.grayscaleEncoded; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 350));
          if (!mounted) return;
          reply = await _request({'action': 'query'});
        }
      }
      if (!mounted) return;
      if (!reply.hasSettings) {
        if (action == 'query') throw StateError(reply.description);
        setState(() {
          _feedback = reply.description;
          _failed = true;
          if (reply.status == 'changed' || reply.status == 'unavailable') {
            _canRestore = reply.canRestore ?? _canRestore;
          }
          if (reply.status == 'timeout') _encoderTarget = null;
        });
        return;
      }
      final quality = await bind.sessionGetImageQuality(sessionId: sessionId);
      final bitrate =
          await bind.sessionGetCustomImageQuality(sessionId: sessionId);
      final viewStyle = await bind.sessionGetViewStyle(sessionId: sessionId);
      if (quality == null || bitrate == null || viewStyle == null) {
        throw StateError('会话已关闭，无法读取本机偏好');
      }
      if (!mounted) return;
      setState(() {
        _capabilities = reply;
        _profile = reply.profile!;
        _quality = switch (_profile) {
          1 => 'low',
          2 => 'balanced',
          3 || 4 => 'best',
          60 || 90 || 120 || 144 => 'custom',
          _ => quality,
        };
        _fps = reply.fps!;
        _lockFps = reply.locked!;
        _encoderTarget = reply.encoderTarget;
        _showDesktopBackground = reply.background;
        _grayscaleDisplay = reply.grayscaleDisplay;
        _grayscaleEncoded = reply.grayscaleEncoded;
        _hdrSupported = reply.hdrPreview;
        _canRestore = reply.canRestore!;
        _bitrate = _profile >= 60 || bitrate.isEmpty
            ? kDefaultQuality
            : bitrate.first.clamp(kMinQuality, kMaxQuality).toDouble();
        _viewStyle = viewStyle;
        _failed = reply.status.endsWith('save_failed');
        _feedback = action == 'query' && reply.status == 'applied'
            ? '已读取远端状态'
            : reply.description;
      });
      if (action == 'query' && reply.hdrPreview) await _hdr();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        if (action == 'query') _loadError = error;
        _failed = true;
        _feedback = '未能核实设置，${muMuGameErrorText(error)}';
      });
    } finally {
      if (mounted) {
        setState(() {
          _loading = false;
          _waiting = false;
          _draftBitrate = null;
        });
      }
    }
  }

  double? _draftBitrate;

  void _reportError(String action, Object error) {
    if (!mounted) return;
    setState(() {
      _failed = true;
      _feedback = '$action失败，$error';
    });
  }

  Future<void> _setProfile(int value) async {
    await _change('preset', {'value': value});
    if (mounted && value == 0 && !_failed && _canRestore) {
      await _change('restore');
    }
  }

  Future<void> _setQuality(String value) =>
      _change('quality', {'value': value});

  Future<void> _setFps(int value) => _change('fps', {'value': value});

  Future<void> _setBitrate(double value) =>
      _change('custom', {'value': value.round()});

  Future<void> _setLockFps(bool value) => _change('lock', {'enabled': value});

  Future<void> _setShowDesktopBackground(bool value) =>
      _change('background', {'enabled': value});

  Future<void> _setRenderer(String mode) async {
    final hardwareAvailable = bind.mainHasHwcodec() || bind.mainHasVram();
    final textureAvailable = bind.mainHasGpuTextureRender();
    final useD3d = mode == 'd3d';
    final useSoftware = mode == 'software';
    final enableHardware = !useSoftware && hardwareAvailable;
    final enableTexture = !useSoftware && textureAvailable;
    try {
      if (isOptionFixed(kOptionD3DRender) ||
          isOptionFixed(kOptionEnableHwcodec) ||
          isOptionFixed(kOptionTextureRender)) {
        showToast('渲染选项受本机策略限制');
        return;
      }
      if (useD3d && (!bind.mainHasVram() || !enableTexture)) {
        showToast('此版本未启用 D3D 纹理解码');
        return;
      }
      await mainSetLocalBoolOption(kOptionD3DRender, useD3d);
      await mainSetBoolOption(kOptionEnableHwcodec, enableHardware);
      await bind.mainSetLocalOption(
          key: kOptionTextureRender, value: enableTexture ? 'Y' : 'N');
      if (enableHardware) await bind.mainCheckHwcodec();
      if (mainGetLocalBoolOptionSync(kOptionD3DRender) != useD3d ||
          mainGetBoolOptionSync(kOptionEnableHwcodec) != enableHardware ||
          bind.mainGetUseTextureRender() != enableTexture) {
        throw StateError('部分偏好未保存，请检查本机设置');
      }
      if (mounted) setState(() {});
      showToast('已保存本机渲染偏好，解码器以新会话协商结果为准');
    } catch (error) {
      _reportError('保存渲染设置', error);
    }
  }

  Future<void> _setHardwareCodec(bool enabled) async {
    try {
      if (isOptionFixed(kOptionEnableHwcodec)) {
        showToast('硬件解码受本机策略限制');
        return;
      }
      await mainSetBoolOption(kOptionEnableHwcodec, enabled);
      if (mainGetBoolOptionSync(kOptionEnableHwcodec) != enabled) {
        throw StateError('硬件解码设置未保存');
      }
      if (enabled) await bind.mainCheckHwcodec();
      if (mounted) setState(() {});
      showToast('硬件解码设置已保存，新会话生效');
    } catch (error) {
      _reportError('保存硬件解码设置', error);
    }
  }

  Future<void> _setResolution(int width, int height) async {
    final display = ffi.ffiModel.pi.currentDisplay;
    if (display == kAllDisplayValue ||
        !ffi.ffiModel.keyboard ||
        ffi.ffiModel.viewOnly) {
      showToast('需要可控的单个远端显示器');
      return;
    }
    await _change('resolution', {
      'display': display,
      'width': width,
      'height': height,
    });
  }

  Future<void> _setViewStyle(String value) async {
    try {
      if (isOptionFixed(kOptionViewStyle)) throw StateError('本机策略限制');
      await bind.sessionSetViewStyle(sessionId: sessionId, value: value);
      if (await bind.sessionGetViewStyle(sessionId: sessionId) != value) {
        throw StateError('缩放设置未保存');
      }
      await ffi.canvasModel.updateViewStyle();
      if (mounted) setState(() => _viewStyle = value);
    } catch (error) {
      _reportError('设置屏幕比例', error);
    }
  }

  Future<void> _setTrueColor(bool enabled) async {
    try {
      final current =
          bind.sessionGetToggleOptionSync(sessionId: sessionId, arg: 'i444');
      if (current == enabled) return;
      if (isOptionFixed(kOptionI444)) throw StateError('本机策略限制');
      await bind.sessionToggleOption(sessionId: sessionId, value: kOptionI444);
      if (bind.sessionGetToggleOptionSync(
              sessionId: sessionId, arg: kOptionI444) !=
          enabled) {
        throw StateError('真彩偏好未保存');
      }
      await bind.sessionChangePreferCodec(sessionId: sessionId);
      if (mounted) {
        setState(() {
          _feedback = '已请求重新协商编码，请查看实际色度采样';
          _failed = false;
        });
      }
    } catch (error) {
      _reportError('切换真彩模式', error);
    }
  }

  Widget _section(String title, List<Widget> children) => Padding(
    padding: const EdgeInsets.fromLTRB(14, 4, 14, 10),
    child: Material(
      color: MuMuPalette.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18),
          side: const BorderSide(color: MuMuPalette.border)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
            child: Text(title, style: muMuText(fontWeight: FontWeight.w700))),
        ...children,
        const SizedBox(height: 8),
      ]),
    ),
  );

  Widget _profiles(int limit) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: LayoutBuilder(builder: (context, constraints) {
        final columns = constraints.maxWidth >= 400 ? 2 : 1;
        return Wrap(spacing: 8, runSpacing: 8, children: [
          for (final (value, icon, label, description) in [
            (1, Icons.air_rounded, '流畅', '低画质 · 保留帧率偏好'),
            (2, Icons.balance_rounded, '均衡', '均衡画质 · 保留帧率偏好'),
            (3, Icons.landscape_rounded, '画质', '高画质 · 保留帧率偏好'),
            (4, Icons.bolt_rounded, '高性能', limit < 144 ? '远端上限 $limit FPS' : '高画质 · 144 FPS 上限'),
            for (final fps in [60, 90, 120])
              (fps, Icons.sports_esports_rounded, '临时 $fps FPS',
                limit < fps ? '远端上限 $limit FPS' : '游戏画质 100%'),
            (0, Icons.restore_rounded, '退出预设', '恢复画质与帧率偏好'),
          ])
            SizedBox(
              width: (constraints.maxWidth - (columns - 1) * 8) / columns,
              child: _profileTile(value, icon, label, description,
                  enabled: value == 4 ? limit >= 144 : value < 60 || value <= limit),
            ),
        ]);
      }),
    );
  }

  Widget _profileTile(int value, IconData icon, String title, String detail,
      {required bool enabled}) {
    final selected = value == _profile;
    final color = !enabled ? MuMuPalette.inkFaint
        : selected ? MuMuPalette.tealDark : MuMuPalette.ink;
    return Semantics(
      selected: selected,
      button: true,
      enabled: enabled,
      child: Material(
        borderRadius: BorderRadius.circular(14),
        color: selected ? MuMuPalette.mint : MuMuPalette.surfaceMuted,
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: enabled ? () => _setProfile(value) : null,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(children: [
              Icon(icon, size: 22, color: enabled ? MuMuPalette.teal : MuMuPalette.inkFaint),
              const SizedBox(width: 10),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: muMuText(fontSize: 14, fontWeight: FontWeight.w700, color: color)),
                Text(detail, style: muMuText(fontSize: 11, color: MuMuPalette.inkMuted)),
              ])),
              if (selected) const Icon(Icons.check_circle, size: 18, color: MuMuPalette.teal)
              else if (!enabled) const Icon(Icons.lock_outline, size: 16, color: MuMuPalette.inkMuted),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _unavailable(String title, String reason) => ListTile(
        dense: true,
        enabled: false,
        title: Text(title),
        subtitle: Text(reason),
      );

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Dialog(
        child: SizedBox(
          width: 440,
          height: 180,
          child: Center(child: CircularProgressIndicator()),
        ),
      );
    }
    if (_loadError != null) {
      return Dialog(
        child: SizedBox(
          width: 440,
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('读取游戏设置失败，${muMuGameErrorText(_loadError!)}'),
                TextButton(
                    onPressed: _waiting ? null : _load,
                    child: const Text('重试')),
                TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('关闭')),
              ],
            ),
          ),
        ),
      );
    }

    return AnimatedBuilder(
      animation: Listenable.merge([ffi.ffiModel, ffi.qualityMonitorModel]),
      builder: (context, _) => _panel(context),
    );
  }

  Widget _panel(BuildContext context) {
    final pi = ffi.ffiModel.pi;
    final input = ffi.inputModel;
    final codec = ffi.qualityMonitorModel.data.codecFormat;
    final display = pi.tryGetDisplayIfNotAllDisplay();
    final hz = display?.refreshHz ?? 0;
    final fpsLimit = hz > 1 && hz < pi.features.maxFps ? hz : pi.features.maxFps;
    final chroma = ffi.qualityMonitorModel.data.chroma;
    final actualChroma = codec == 'H264' || codec == 'H265'
        ? '按 4:2:0 路径解码，码流配置未探测'
        : chroma == '4:2:0' || chroma == '4:4:4'
            ? '当前采样 $chroma'
            : '等待解码回报';
    final trueColorReason = _capabilities == null
        ? '等待双方能力回执'
        : _capabilities!.chromaRestriction(codec);
    final trueColorSupported = trueColorReason == null;
    final trueColor =
        bind.sessionGetToggleOptionSync(sessionId: sessionId, arg: 'i444');
    final hardwareCodecAvailable = bind.mainHasHwcodec() || bind.mainHasVram();
    final hardwareCodecEnabled = mainGetBoolOptionSync(kOptionEnableHwcodec);
    final useD3d = mainGetLocalBoolOptionSync(kOptionD3DRender);
    final useTextureRender = bind.mainGetUseTextureRender();
    final renderMode = useD3d && hardwareCodecAvailable && hardwareCodecEnabled
        ? 'd3d'
        : !hardwareCodecEnabled && !useTextureRender
            ? 'software'
            : 'smart';
    final hasFeedback = pi.features.gameFeedback;
    final canControl = ffi.ffiModel.keyboard && !ffi.ffiModel.viewOnly;
    final canLock = hasFeedback && pi.features.lockFps;
    final canSetBackground = hasFeedback &&
        canControl &&
        pi.features.showDesktopBackground &&
        _showDesktopBackground != null;
    final activeBitrate = _draftBitrate ?? _bitrate;
    final canChangeResolution =
        canControl && hasFeedback && pi.features.customResolution;
    final supportedResolutions = const <(String, int, int)>[
      ('1080P', 1920, 1080),
      ('2K', 2560, 1440),
      ('4K', 3840, 2160),
      ('8K', 7680, 4320),
    ];
    final resolutionItems = supportedResolutions.map((entry) {
      final canRequest = canChangeResolution && pi.currentDisplay >= 0;
      return ListTile(
        dense: true,
        enabled: canRequest &&
            pi.currentDisplay != kAllDisplayValue &&
            canChangeResolution,
        title: Text(entry.$1),
        subtitle: Text('${entry.$2} × ${entry.$3}'
            '${!canControl ? ' · 需要控制权限' : !canChangeResolution ? ' · 旧端请使用原生分辨率菜单' : ' · 不支持时尝试最接近的可用模式'}'),
        onTap: canRequest &&
                pi.currentDisplay != kAllDisplayValue &&
                canChangeResolution
            ? () => _setResolution(entry.$2, entry.$3)
            : null,
      );
    }).toList();

    return Dialog(
      backgroundColor: MuMuPalette.cream,
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 620, maxHeight: 760),
        child: Column(
          children: [
            ListTile(
              contentPadding:const EdgeInsets.fromLTRB(18,8,12,4),
              leading:const MuMuCat(size:48,paws:true),
              tileColor:MuMuPalette.surfaceMuted,
              title: Text('游戏模式',style:muMuText(fontSize:19,fontWeight:FontWeight.w700)),
              subtitle: const Text('性能预设只在本次会话生效，实际表现取决于两端设备和网络。'),
              trailing: IconButton(
                tooltip: '关闭',
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.close),
              ),
            ),
            Row(children: [
              const SizedBox(width: 16),
              Expanded(
                  child: Text(_waiting ? '正在等待远端回执…' : _feedback,
                      style: TextStyle(
                          color: _failed
                              ? Theme.of(context).colorScheme.error
                              : null))),
              IconButton(
                  tooltip: '刷新远端状态',
                  onPressed: _waiting ? null : _load,
                  icon: const Icon(Icons.refresh)),
            ]),
            if (_waiting)
              const LinearProgressIndicator()
            else
              const Divider(height: 1),
            Expanded(
              child: AbsorbPointer(
                absorbing: _waiting,
                child: ListView(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  children: [
                    _section('性能模式（仅影响本次会话）', [
                      _profiles(fpsLimit),
                      const Padding(
                        padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
                        child: Text(
                          '手动改画质或帧率将结束临时预设并保存为本设备偏好。锁帧仅本次有效。',
                        ),
                      ),
                    ]),
                    _section('画质与分辨率', [
                      ...resolutionItems,
                      if (_canRestore)
                        ListTile(
                          leading: const Icon(Icons.restore),
                          title: const Text('恢复本次游戏调整前的分辨率'),
                          onTap: canControl ? () => _change('restore') : null,
                        ),
                      if (pi.currentDisplay == kAllDisplayValue)
                        const Padding(
                          padding: EdgeInsets.symmetric(horizontal: 16),
                          child: Text('先在工具栏选择一个远端显示器。'),
                        ),
                    ]),
                    _section('帧率', [
                      ListTile(
                        dense: true,
                        title: Text(display == null
                            ? '请选择单个被控显示器'
                            : '被控显示器 ${display.width} × ${display.height} · '
                                '${hz > 1 ? "$hz Hz" : "未报告刷新率"}'),
                        subtitle: Text(hz > 1 && hz < 144
                            ? '当前模式不支持 144 FPS，采集上限 $fpsLimit FPS'
                            : '采集受显示模式和编码能力限制，实际帧率请看解码数据'),
                      ),
                      for (final value in const [15, 30, 60, 90, 120, 144])
                        RadioListTile<int>(
                          dense: true,
                          value: value,
                          groupValue: _fps,
                          title: Text('$value FPS'),
                          subtitle: value > fpsLimit
                              ? Text('远端上限为 $fpsLimit FPS')
                              : null,
                          onChanged: value > fpsLimit
                              ? null
                              : (next) {
                                  if (next != null) _setFps(next);
                                },
                        ),
                      SwitchListTile(
                        dense: true,
                        value: _lockFps,
                        title: const Text('锁定帧率'),
                        subtitle: Text(canLock
                            ? '本次会话停用自动降帧。共用编码器、硬件或网络仍会限制实际帧率'
                            : '远端版本不支持锁定帧率'),
                        onChanged: canLock ? _setLockFps : null,
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        child: Text(
                            '请求上限 $_fps FPS · 全局目标 ${_encoderTarget ?? '未知'}'
                            ' · 解码 ${ffi.qualityMonitorModel.currentDecodedFps ?? '暂无'} FPS'),
                      ),
                    ]),
                    _section('桌面算法', [
                      for (final (value, title) in const [
                        ('balanced', '智能动态'),
                        ('low', '游戏优化'),
                        ('best', '画质优化'),
                      ])
                        RadioListTile<String>(
                          dense: true,
                          value: value,
                          groupValue: _quality == 'custom' ? '' : _quality,
                          title: Text(title),
                          subtitle: Text(value == 'balanced'
                              ? '映射到协议的均衡画质档位'
                              : value == 'low'
                                  ? '映射到协议的低延迟画质档位'
                                  : '映射到协议的高画质档位'),
                          onChanged: (next) {
                            if (next != null) _setQuality(next);
                          },
                        ),
                      SwitchListTile(
                        dense: true,
                        title: const Text('黑白极速'),
                        value: (_grayscaleDisplay ?? -1) >= 0,
                        subtitle: Text(_grayscaleDisplay == null
                            ? '对端未报告灰度编码能力'
                            : _grayscaleDisplay! >= 0
                                ? '屏幕 ${_grayscaleDisplay! + 1} · ${_grayscaleEncoded ? "已发送灰度帧" : "等待编码，请刷新核对"}'
                                : pi.currentDisplay < 0
                                    ? '请先选择单个远程屏幕'
                                    : '远端编码前去除色度。其他观看者加入后恢复彩色。'),
                        onChanged: _hdrRunning || _grayscaleDisplay == null ||
                            (_grayscaleDisplay! < 0 && pi.currentDisplay < 0)
                            ? null
                            : (on) => _change('grayscale',
                                {'display': on ? pi.currentDisplay : -1}),
                      ),
                      SwitchListTile(
                        dense: true,
                        value: trueColor,
                        title: const Text('真彩 4:4:4'),
                        subtitle: Text(trueColorSupported
                            ? '双方支持，需所有观看端均选择真彩 · $actualChroma'
                            : '4:4:4 不可用，$trueColorReason · $actualChroma'),
                        onChanged: trueColorSupported
                            ? (value) => _setTrueColor(value)
                            : null,
                      ),
                    ]),
                    _section('渲染与解码', [
                      RadioListTile<String>(
                        dense: true,
                        value: 'smart',
                        groupValue: renderMode,
                        title: const Text('智能匹配 / 默认'),
                        onChanged: (value) {
                          if (value != null) _setRenderer(value);
                        },
                      ),
                      RadioListTile<String>(
                        dense: true,
                        value: 'd3d',
                        groupValue: renderMode,
                        title: const Text('D3D'),
                        subtitle: const Text('优先使用 D3D 硬件解码，需显卡和驱动支持'),
                        onChanged:
                            bind.mainHasVram() && bind.mainHasGpuTextureRender()
                                ? (value) {
                                    if (value != null) _setRenderer(value);
                                  }
                                : null,
                      ),
                      RadioListTile<String>(
                        dense: true,
                        value: 'software',
                        groupValue: renderMode,
                        title: const Text('软件解码'),
                        subtitle: const Text('关闭硬件解码与 GPU 纹理，使用软件解码和像素缓冲视频渲染'),
                        onChanged: (value) {
                          if (value != null) _setRenderer(value);
                        },
                      ),
                      SwitchListTile(
                        dense: true,
                        value: hardwareCodecEnabled,
                        title: const Text('优先使用硬件解码'),
                        subtitle: Text(hardwareCodecAvailable
                            ? '设置会保存，并在新会话中生效'
                            : '未检测到硬件解码器或可用显存'),
                        onChanged: hardwareCodecAvailable
                            ? (value) => _setHardwareCodec(value)
                            : null,
                      ),
                      ListTile(
                        dense: true,
                        title: const Text('HDR 预览'),
                        subtitle: Text(_hdrText),
                        trailing: OutlinedButton(
                          onPressed: _hdrRunning
                              ? () => _hdr('stop')
                              : !_hdrSupported || pi.currentDisplay < 0 ||
                                      (_grayscaleDisplay ?? -1) >= 0
                                  ? null
                                  : () => _hdr('${pi.currentDisplay}'),
                          child: Text(_hdrRunning ? '关闭' : '打开'),
                        ),
                      ),
                    ]),
                    _section('码率', [
                      ListTile(
                        title: const Text('自定义画质比例'),
                        subtitle: Text(_quality == 'custom'
                            ? '当前 ${activeBitrate.round()}% · 协议质量比例（不是 Mbps）'
                            : '已保存 ${activeBitrate.round()}% · 调整后将切换到自定义画质'),
                      ),
                      Slider(
                        value: activeBitrate
                            .clamp(kMinQuality, kMaxQuality)
                            .toDouble(),
                        min: kMinQuality,
                        max: kMaxQuality,
                        divisions: (kMaxQuality - kMinQuality).round(),
                        label: '${activeBitrate.round()}%',
                        onChanged: (value) =>
                            setState(() => _draftBitrate = value),
                        onChangeEnd: _setBitrate,
                      ),
                    ]),
                    _section('桌面与连接', [
                      SwitchListTile(
                        dense: true,
                        value: _showDesktopBackground == true,
                        title: const Text('显示桌面背景'),
                        subtitle: Text(canSetBackground
                            ? '仅本次会话，其他控制者隐藏背景时无法恢复'
                            : '需要控制权限和可读取壁纸状态的新版对端'),
                        onChanged:
                            canSetBackground ? _setShowDesktopBackground : null,
                      ),
                      if (RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(widget.id))
                        MuMuRelaySwitch(widget.id, session: ffi),
                      const Divider(),
                      const Padding(
                        padding: EdgeInsets.fromLTRB(16, 8, 16, 4),
                        child: Text('虚拟屏（需已安装并可用的 Windows 虚拟显示驱动）'),
                      ),
                      if (canControl && showVirtualDisplayMenu(ffi))
                        ...getVirtualDisplayMenuChildren(ffi, widget.id, null)
                      else
                        _unavailable('虚拟显示器', '需要远端安装支持的显示驱动并授予控制权限'),
                    ]),
                    if (ffi.ffiModel.keyboard &&
                        !ffi.ffiModel.viewOnly &&
                        input.isRelativeMouseModeSupported &&
                        !input.pen.enabled)
                      _section('输入', [
                        SwitchListTile(
                          dense: true,
                          value: input.relativeMouseMode.value,
                          title: const Text('相对鼠标 · Ctrl+Alt 退出'),
                          onChanged: (enabled) async {
                            if (input.setRelativeMouseMode(enabled)) {
                              if (context.mounted) Navigator.of(context).pop();
                            } else {
                              showToast('相对鼠标切换失败，请检查当前会话');
                            }
                          },
                        ),
                      ]),
                    _section('屏幕比例 / 缩放', [
                      for (final (value, title) in const [
                        (kRemoteViewStyleAdaptive, '自适应'),
                        (kRemoteViewStyleOriginal, '原始比例'),
                        (kRemoteViewStyleCustom, '自定义缩放'),
                      ])
                        RadioListTile<String>(
                          dense: true,
                          value: value,
                          groupValue: _viewStyle,
                          title: Text(title),
                          onChanged: (next) {
                            if (next != null) _setViewStyle(next);
                          },
                        ),
                      const Padding(
                        padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
                        child: Text('远端画面始终保持源宽高比；此处控制本地显示缩放，不提供裁切或强制拉伸。'),
                      ),
                    ]),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
