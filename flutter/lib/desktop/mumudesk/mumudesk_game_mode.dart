import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/common/widgets/toolbar.dart'
    show getVirtualDisplayMenuChildren;
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/models/model.dart' show FFI;

import 'mumudesk_relay_switch.dart';

class MuMuGameModePanel extends StatefulWidget {
  final String id;
  final FFI ffi;

  const MuMuGameModePanel({super.key, required this.id, required this.ffi});

  @override
  State<MuMuGameModePanel> createState() => _MuMuGameModePanelState();
}

class _MuMuGameModePanelState extends State<MuMuGameModePanel> {
  int _profile = 0;
  String _quality = 'balanced';
  String _viewStyle = kRemoteViewStyleAdaptive;
  double _bitrate = kDefaultQuality;
  int _fps = kDefaultFps.toInt();
  bool _loading = true;
  Object? _loadError;

  FFI get ffi => widget.ffi;
  int get sessionId => ffi.sessionId;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final profile = int.tryParse(bind.sessionGetCommonSync(
                  sessionId: sessionId,
                  key: 'mumudesk-game-fps',
                  param: '') ??
              '') ??
          0;
      final quality =
          await bind.sessionGetImageQuality(sessionId: sessionId) ??
              'balanced';
      final fps =
          await bind.sessionGetOption(sessionId: sessionId, arg: 'custom-fps');
      final presetQuality = switch (profile) {
        1 || 4 => 'low',
        2 => 'balanced',
        3 => 'best',
        _ => quality,
      };
      final presetFps = switch (profile) {
        1 || 2 || 3 => 30,
        4 => 120,
        _ => int.tryParse(fps ?? '') ?? kDefaultFps.toInt(),
      };
      final bitrate =
          await bind.sessionGetCustomImageQuality(sessionId: sessionId);
      final viewStyle =
          await bind.sessionGetViewStyle(sessionId: sessionId) ??
              kRemoteViewStyleAdaptive;
      if (!mounted) return;
      setState(() {
        _profile = profile;
        _quality = presetQuality;
        _fps = presetFps;
        _bitrate = bitrate?.isNotEmpty == true
            ? bitrate!.first
                .toDouble()
                .clamp(kMinQuality, kMaxQuality)
                .toDouble()
            : kDefaultQuality;
        _viewStyle = viewStyle;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loadError = error;
        _loading = false;
      });
    }
  }

  void _reportError(String action, Object error) {
    showToast('$action失败：$error');
  }

  void _setProfile(int value) {
    try {
      final result = bind.sessionGetCommonSync(
          sessionId: sessionId, key: 'mumudesk-game-fps', param: '$value');
      if (result == null) {
        showToast('当前会话不支持游戏预设');
        return;
      }
      if (mounted) {
        setState(() {
          _profile = value;
          _quality = switch (value) {
            1 || 4 => 'low',
            2 => 'balanced',
            3 => 'best',
            _ => _quality,
          };
          _fps = switch (value) {
            1 || 2 || 3 => 30,
            4 => 120,
            _ => _fps,
          };
        });
      }
      if (value == 0) _load();
    } catch (error) {
      _reportError('应用游戏预设', error);
    }
  }

  void _resetProfile() {
    try {
      final result = bind.sessionGetCommonSync(
          sessionId: sessionId, key: 'mumudesk-game-fps', param: '0');
      if (result == null) {
        showToast('无法恢复会话画质设置');
        return;
      }
      if (mounted) setState(() => _profile = 0);
      _load();
    } catch (error) {
      _reportError('恢复用户画质设置', error);
    }
  }

  Future<void> _setQuality(String value) async {
    try {
      await bind.sessionSetImageQuality(sessionId: sessionId, value: value);
      if (mounted) {
        setState(() {
          _quality = value;
          if (value != 'custom') _fps = 30;
          _profile = 0;
        });
      }
    } catch (error) {
      _reportError('设置画质', error);
    }
  }

  Future<void> _setFps(int value) async {
    try {
      await bind.sessionSetCustomFps(sessionId: sessionId, fps: value);
      if (mounted) {
        setState(() {
          _fps = value;
          _profile = 0;
        });
      }
    } catch (error) {
      _reportError('设置帧率', error);
    }
  }

  Future<void> _setBitrate(double value) async {
    try {
      await bind.sessionSetCustomImageQuality(
          sessionId: sessionId, value: value.round());
      if (mounted) {
        setState(() {
          _bitrate = value;
          _quality = 'custom';
          _profile = 0;
        });
      }
    } catch (error) {
      _reportError('设置码率', error);
    }
  }

  Future<void> _setRenderer(bool useD3d) async {
    try {
      await bind.mainSetUserDefaultOption(
          key: kOptionD3DRender, value: useD3d ? 'Y' : 'N');
      _resetProfile();
      if (mounted) setState(() {});
      showToast('渲染设置已保存，新会话生效');
    } catch (error) {
      _reportError('保存渲染设置', error);
    }
  }

  Future<void> _setHardwareCodec(bool enabled) async {
    try {
      await bind.mainSetUserDefaultOption(
          key: kOptionEnableHwcodec, value: enabled ? 'Y' : 'N');
      if (enabled) await bind.mainCheckHwcodec();
      _resetProfile();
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
    try {
      await bind.sessionChangeResolution(
        sessionId: sessionId,
        display: display,
        width: width,
        height: height,
      );
      _resetProfile();
    } catch (error) {
      _reportError('切换远端分辨率', error);
    }
  }

  Future<void> _setViewStyle(String value) async {
    try {
      await bind.sessionSetViewStyle(sessionId: sessionId, value: value);
      ffi.canvasModel.updateViewStyle();
      _resetProfile();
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
      await bind.sessionToggleOption(sessionId: sessionId, value: 'i444');
      await bind.sessionChangePreferCodec(sessionId: sessionId);
      _resetProfile();
    } catch (error) {
      _reportError('切换真彩模式', error);
    }
  }

  Widget _section(String title, List<Widget> children) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
              child: Text(title,
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      )),
            ),
            ...children,
          ],
        ),
      );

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
                Text('读取游戏设置失败：$_loadError'),
                TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('关闭')),
              ],
            ),
          ),
        ),
      );
    }

    final pi = ffi.ffiModel.pi;
    final input = ffi.inputModel;
    final codec = ffi.qualityMonitorModel.data.codecFormat;
    final trueColorSupported = versionCmp(pi.version, '1.2.4') >= 0 &&
        (codec == 'AV1' || codec == 'VP9');
    final trueColor =
        bind.sessionGetToggleOptionSync(sessionId: sessionId, arg: 'i444');
    final hardwareCodecAvailable =
        bind.mainHasHwcodec() || bind.mainHasVram();
    final hardwareCodecEnabled =
        mainGetBoolOptionSync(kOptionEnableHwcodec);
    final useD3d = mainGetBoolOptionSync(kOptionD3DRender);
    final canChangeResolution =
        ffi.ffiModel.keyboard && !ffi.ffiModel.viewOnly;
    final supportedResolutions = const <(String, int, int)>[
      ('1080P', 1920, 1080),
      ('2K', 2560, 1440),
      ('4K', 3840, 2160),
      ('8K', 7680, 4320),
    ];
    final resolutionItems = supportedResolutions.map((entry) {
      final available = pi.resolutions
          .any((r) => r.width == entry.$2 && r.height == entry.$3);
      return ListTile(
        dense: true,
        enabled: available &&
            pi.currentDisplay != kAllDisplayValue &&
            canChangeResolution,
        title: Text(entry.$1),
        subtitle: Text('${entry.$2} × ${entry.$3}'
            '${!available ? ' · 远端未公布此分辨率' : canChangeResolution ? '' : ' · 需要控制权限'}'),
        onTap: available &&
                pi.currentDisplay != kAllDisplayValue &&
                canChangeResolution
            ? () => _setResolution(entry.$2, entry.$3)
            : null,
      );
    }).toList();

    return Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 620, maxHeight: 760),
        child: Column(
          children: [
            ListTile(
              title: const Text('游戏模式'),
              subtitle: const Text('所有可用选项免费开放；不包含付费或权益判断。'),
              trailing: IconButton(
                tooltip: '关闭',
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.close),
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.symmetric(vertical: 8),
                children: [
                  _section('性能模式（仅影响本次会话）', [
                    for (final (value, title, summary) in const [
                      (1, '流畅', '低画质 · 30 FPS'),
                      (2, '均衡', '均衡画质 · 30 FPS'),
                      (3, '画质', '高画质 · 30 FPS'),
                      (4, '高性能', '低画质 · 120 FPS（当前协议上限）'),
                      (0, '自定义', '恢复并沿用当前用户保存的画质与帧率'),
                    ])
                      RadioListTile<int>(
                        dense: true,
                        value: value,
                        groupValue: _profile,
                        title: Text(title),
                        subtitle: Text(summary),
                        onChanged: (next) {
                          if (next != null) _setProfile(next);
                        },
                      ),
                    const Padding(
                      padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
                      child: Text(
                        '预设只改写协议支持的画质档位与帧率上限；渲染器、硬解码、HDR 和远端桌面选项不会被预设伪造或覆盖。',
                      ),
                    ),
                  ]),
                  _section('画质与分辨率', [
                    ...resolutionItems,
                    if (pi.currentDisplay == kAllDisplayValue)
                      const Padding(
                        padding: EdgeInsets.symmetric(horizontal: 16),
                        child: Text('先在工具栏选择一个远端显示器。'),
                      ),
                  ]),
                  _section('帧率', [
                    for (final value in const [15, 30, 60, 90, 120])
                      RadioListTile<int>(
                        dense: true,
                        value: value,
                        groupValue: _fps,
                        title: Text('$value FPS'),
                        onChanged: (next) {
                          if (next != null) _setFps(next);
                        },
                      ),
                    _unavailable(
                      '144 FPS',
                      '当前后端上限为 120 FPS；不会把 144 静默改成其他值。',
                    ),
                    _unavailable(
                      '锁定帧率',
                      '当前编码端会根据解码速度和队列自适应，协议没有固定帧率开关。',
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
                    _unavailable(
                      '黑白极速',
                      '当前协议没有灰度编码算法选项。',
                    ),
                    SwitchListTile(
                      dense: true,
                      value: trueColor,
                      title: const Text('真彩 4:4:4'),
                      subtitle: Text(trueColorSupported
                          ? '仅在当前 VP9/AV1 编码与对端版本支持时可用'
                          : '当前编码或对端版本不支持 4:4:4'),
                      onChanged: trueColorSupported
                          ? (value) => _setTrueColor(value)
                          : null,
                    ),
                  ]),
                  _section('渲染与解码', [
                    RadioListTile<bool>(
                      dense: true,
                      value: false,
                      groupValue: useD3d,
                      title: const Text('智能匹配 / 默认'),
                      onChanged: (value) {
                        if (value != null) _setRenderer(value);
                      },
                    ),
                    RadioListTile<bool>(
                      dense: true,
                      value: true,
                      groupValue: useD3d,
                      title: const Text('D3D'),
                      onChanged: (value) {
                        if (value != null) _setRenderer(value);
                      },
                    ),
                    _unavailable(
                      '软件加速',
                      'Windows 当前没有独立的软件渲染会话开关。',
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
                    _unavailable(
                      'HDR',
                      '当前客户端与会话协议没有 HDR 协商或传输支持。',
                    ),
                  ]),
                  _section('码率', [
                    ListTile(
                      title: const Text('自定义画质比例'),
                      subtitle: Text(_quality == 'custom'
                          ? '当前 ${_bitrate.round()}% · 协议质量比例（不是 Mbps）'
                          : '已保存 ${_bitrate.round()}% · 调整后将切换到自定义画质'),
                    ),
                    Slider(
                      value:
                          _bitrate.clamp(kMinQuality, kMaxQuality).toDouble(),
                      min: kMinQuality,
                      max: kMaxQuality,
                      divisions: (kMaxQuality - kMinQuality).round(),
                      label: '${_bitrate.round()}%',
                      onChanged: (value) => setState(() => _bitrate = value),
                      onChangeEnd: _setBitrate,
                    ),
                  ]),
                  _section('桌面与连接', [
                    _unavailable(
                      '显示桌面背景',
                      '桌面壁纸由被控端本地策略管理，没有主控端会话选项。',
                    ),
                    MuMuRelaySwitch(widget.id, session: ffi),
                    const Divider(),
                    const Padding(
                      padding: EdgeInsets.fromLTRB(16, 8, 16, 4),
                      child: Text('虚拟屏（需已安装并可用的 Windows 虚拟显示驱动）'),
                    ),
                    ...getVirtualDisplayMenuChildren(
                      ffi,
                      widget.id,
                      _resetProfile,
                    ),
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
                        onChanged: (enabled) {
                          if (input.setRelativeMouseMode(enabled)) {
                            _resetProfile();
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
          ],
        ),
      ),
    );
  }
}
