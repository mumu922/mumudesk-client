import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../common.dart' hide Dialog;
import '../../models/game_input.dart';
import '../../desktop/mumudesk/mumudesk_theme.dart';
import '../../models/model.dart';
import '../../native/win32.dart' if (dart.library.html) '../../web/win32.dart';
import '../../utils/game_keys.dart';


String _keyName(String key) => gameKeyNames[key] ?? key;

Future<void> showGameControls(FFI ffi, {required bool onScreen}) async {
  final game = ffi.inputModel.game;
  final session = ffi.sessionId;
  final peer = ffi.id;
  if (ffi.closed || !ffi.ffiModel.keyboard || ffi.ffiModel.viewOnly) return;
  game.pause();
  final draft = game.readLayout(peer);
  var controller = game.controller ?? 0;
  final supported = ffi.ffiModel.isPeerWindows &&
      ffi.ffiModel.pi.platformAdditions['mumudesk_gamepad'] == true;
  var passthrough = !onScreen && supported && (game.controller == null || game.native);
  var vibration = game.vibration;
  var device = onScreen ? null : gamepadName(controller);
  final initial = game.controller;
  final result = await ffi.dialogManager.show<bool>((update, close, context) {
    Widget slider(String label, double value, double min, double max,
        ValueChanged<double> change) {
      return Row(children: [
        Text(label),
        Expanded(
            child: Slider(
                value: value,
                min: min,
                max: max,
                divisions: ((max - min) * 20).round(),
                onChanged: (v) => update(() => change(v)))),
        Text('${(value * 100).round()}%'),
      ]);
    }

    return AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      title: isMuMuDeskWindows
          ? MuMuHeading(onScreen ? '触屏游戏键盘' : '手柄设置',
              caption: onScreen ? '自定义屏幕按键' : '游戏输入只在远程画面获得焦点时生效')
          : Text(onScreen ? '触屏游戏键盘' : '手柄设置'),
      scrollable: true,
      content: SizedBox(
        width: 430,
        child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (!onScreen) ...[
                Container(
                  decoration: BoxDecoration(color: MuMuPalette.surfaceMuted, borderRadius: BorderRadius.circular(18)),
                  padding: const EdgeInsets.all(12),
                  child: Row(children: [
                    const MuMuBadge(Icons.sports_esports_rounded,size:46),
                    const SizedBox(width:12),
                    Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start, children:[
                      Text(device ?? '等待连接手柄',maxLines:1,overflow:TextOverflow.ellipsis,
                          style:muMuText(fontWeight:FontWeight.w700)),
                      DropdownButtonHideUnderline(child:DropdownButton<int>(
                        isDense:true,value:controller,
                        items:[for(var i=0;i<4;i++) DropdownMenuItem(value:i,child:Text('手柄 ${i+1}'))],
                        onChanged:(v)=>update((){
                          if(controller!=initial) closeGamepad(controller);
                          controller=v??0;
                          device=gamepadName(controller);
                        }),
                      )),
                    ])),
                    IconButton(icon:const Icon(Icons.refresh_rounded),tooltip:'重新检测',
                      onPressed:()=>update(()=>device=gamepadName(controller))),
                  ]),
                ),
                const SizedBox(height:14),
                Text('支持 SDL 或 XInput 识别的 Xbox、PlayStation、Switch Pro 及兼容手柄。',
                    style:muMuText(fontSize:12,color:MuMuPalette.inkMuted)),
                const SizedBox(height:14),
                Row(children:[
                  Expanded(child:ChoiceChip(
                    label:const Text('原生手柄透传'),selected:passthrough,
                    onSelected:!supported?null:(_)=>update(()=>passthrough=true))),
                  const SizedBox(width:8),
                  Expanded(child:ChoiceChip(
                    label:const Text('按键映射'),selected:!passthrough,
                    onSelected:(_)=>update(()=>passthrough=false))),
                ]),
                if (!supported)
                  const Text('此被控端未声明手柄透传能力。请确认两端版本和 Windows 系统。'),
                if (passthrough) ...[
                  SwitchListTile.adaptive(
                    contentPadding:EdgeInsets.zero,
                    title:const Text('接收游戏震动'),
                    subtitle:const Text('需两端支持，手柄需配备震动马达'),
                    value:vibration,onChanged:(value)=>update(()=>vibration=value)),
                  Container(
                    padding:const EdgeInsets.all(14),
                    decoration:BoxDecoration(color:MuMuPalette.amberSoft,borderRadius:BorderRadius.circular(14)),
                    child:Text('被控电脑将识别为 Xbox 360 手柄，保留双摇杆和扳机。请在被控电脑「设置 → 显示 → 手柄透传」安装随包驱动。',
                      style:muMuText(fontSize:12,height:1.55))),
                ],
                if (!passthrough)
                  slider('摇杆死区', draft.deadZone, .1, .5,
                      (v) => draft.deadZone = v),
              ] else ...[
                slider('大小', draft.size, .7, 1.4, (v) => draft.size = v),
                slider('不透明度', draft.opacity, .3, 1, (v) => draft.opacity = v),
                SwitchListTile(
                    title: const Text('交换左右布局'),
                    contentPadding: EdgeInsets.zero,
                    value: draft.leftHanded,
                    onChanged: (value) =>
                        update(() => draft.leftHanded = value)),
              ],
              if (!passthrough) ...[
                Wrap(spacing: 8, children: [
                  OutlinedButton(
                      onPressed: () => update(() => draft.preset(false)),
                      child: const Text('WASD 预设')),
                  OutlinedButton(
                      onPressed: () => update(() => draft.preset(true)),
                      child: const Text('方向键预设')),
                ]),
                const SizedBox(height: 8),
                const Text('点击按键可更换映射。键位按设备保存在本机。'),
                const SizedBox(height: 8),
                Wrap(spacing: 6, runSpacing: 6, children: [
                  for (final b in GameButton.values)
                    if (!onScreen || b.index <= GameButton.back.index)
                      PopupMenuButton<String>(
                        initialValue: draft.keys[b],
                        tooltip: '映射 ${b.label}',
                        onSelected: (key) => update(() => draft.keys[b] = key),
                        itemBuilder: (_) => [
                          for (final k in gameKeys)
                            PopupMenuItem(
                                height: 36, value: k, child: Text(_keyName(k))),
                        ],
                        child: Chip(
                            label: Text(
                                '${b.label} → ${_keyName(draft.keys[b]!)}')),
                      ),
                ]),
              ],
            ]),
      ),
      actions: [
        TextButton(onPressed: () => close(), child: const Text('取消')),
        if (onScreen ? game.visible.value : game.controller != null)
          TextButton(onPressed: () => close(false), child: const Text('关闭')),
        FilledButton(onPressed: () => close(true), child: const Text('保存并开启')),
      ],
    );
  }, backDismiss: true);
  if (!onScreen && (result != true || ffi.closed || ffi.sessionId != session || ffi.id != peer) &&
      controller != initial) {
    closeGamepad(controller);
  }
  if (result == null ||
      ffi.closed ||
      ffi.sessionId != session ||
      ffi.id != peer) return;
  if (!result) {
    if (onScreen) {
      game.setOverlay(false);
    } else {
      game.setController(null);
    }
    return;
  }
  try {
    await game.saveLayout(peer, draft);
  } catch (_) {
    showToast('无法保存键位，请重试');
    return;
  }
  if (ffi.closed || ffi.sessionId != session || ffi.id != peer) return;
  if (!game.allowed()) {
    showToast('键位已保存，当前没有远控输入权限，请在画面恢复可控后重新开启');
    return;
  }
  if (onScreen) {
    game.setOverlay(true);
  } else {
    game.vibration = vibration;
    game.setController(controller, passthrough: passthrough);
    showToast(device != null ? '请点选远控画面并松开手柄按键与摇杆' : '尚未检测到本机手柄，正在等待连接');
  }
}

/// Placed alongside (outside) the remote gesture detector. Only the actual
/// buttons win a hit test, leaving the rest of the canvas interactive.
class ScreenGameKeys extends StatefulWidget {
  final FFI ffi;
  const ScreenGameKeys({super.key, required this.ffi});

  @override
  State<ScreenGameKeys> createState() => _ScreenGameKeysState();
}

class _ScreenGameKeysState extends State<ScreenGameKeys> {
  GameInput get game => widget.ffi.inputModel.game;
  final Map<int, Set<GameButton>> _touches = {};

  @override
  void dispose() {
    game.pause();
    super.dispose();
  }

  void _update(int pointer, Set<GameButton> buttons) {
    game.touch(pointer, buttons);
    setState(() {
      if (buttons.isEmpty) {
        _touches.remove(pointer);
      } else {
        _touches[pointer] = buttons;
      }
    });
  }

  void _release(PointerEvent e) => _update(e.pointer, {});

  Widget _pad(double size) {
    void move(PointerEvent e) {
      final delta = e.localPosition / (size / 2) - const Offset(1, 1);
      _update(
          e.pointer, gameDirections(delta.dx, -delta.dy, game.layout.deadZone));
    }

    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: move,
      onPointerMove: move,
      onPointerUp: _release,
      onPointerCancel: _release,
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
            color: const Color(0xb51a2529),
            shape: BoxShape.circle,
            border: Border.all(color: Colors.white54)),
        child: Stack(children: [
          for (final (button, alignment) in [
            (GameButton.up, const Alignment(0, -.9)),
            (GameButton.down, const Alignment(0, .9)),
            (GameButton.left, const Alignment(-.9, 0)),
            (GameButton.right, const Alignment(.9, 0)),
          ])
            Align(alignment: alignment, child: _face(button, size * .30)),
        ]),
      ),
    );
  }

  Widget _face(GameButton button, double size) {
    final active = _touches.values.any((s) => s.contains(button));
    final label = _keyName(game.layout.keys[button]!);
    return Container(
      height: size,
      width: size,
      padding: const EdgeInsets.all(6),
      alignment: Alignment.center,
      decoration: BoxDecoration(
          color: active ? const Color(0xff83eab9) : const Color(0xdf152f31),
          shape: BoxShape.circle,
          border: Border.all(color: Colors.white60)),
      child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(label,
              style: TextStyle(
                  color: active ? Colors.black : Colors.white,
                  fontWeight: FontWeight.bold,
                  fontSize: 16))),
    );
  }

  Widget _button(GameButton button, double size) => Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: (e) => _update(e.pointer, {button}),
        onPointerUp: _release,
        onPointerCancel: _release,
        child: _face(button, size),
      );

  @override
  Widget build(BuildContext context) {
    final layout = game.layout;
    return Material(
      type: MaterialType.transparency,
      child: LayoutBuilder(builder: (context, constraints) {
        final size = math.min(152.0 * layout.size,
            math.min(constraints.maxWidth * .43, constraints.maxHeight * .55));
        final side = size * .30;
        final left = layout.leftHanded;
        return Opacity(
            opacity: layout.opacity,
            child: Stack(children: [
              Positioned(
                  left: left ? null : 10,
                  right: left ? 10 : null,
                  bottom: 10,
                  child: _pad(size)),
              Positioned(
                  left: left ? 10 : null,
                  right: left ? null : 10,
                  bottom: 10,
                  child: SizedBox.square(
                      dimension: size,
                      child: Stack(children: [
                        for (final (button, alignment) in [
                          (GameButton.y, Alignment.topCenter),
                          (GameButton.a, Alignment.bottomCenter),
                          (GameButton.x, Alignment.centerLeft),
                          (GameButton.b, Alignment.centerRight)
                        ])
                          Align(
                              alignment: alignment,
                              child: _button(button, side * 1.12)),
                      ]))),
              Positioned(
                  top: 8,
                  left: 8,
                  child: Row(children: [
                    for (final button in [
                      GameButton.lb,
                      GameButton.lt,
                      GameButton.back
                    ])
                      _button(button, side),
                  ])),
              Positioned(
                  top: 8,
                  right: 8,
                  child: Row(children: [
                    for (final button in [
                      GameButton.start,
                      GameButton.rt,
                      GameButton.rb
                    ])
                      _button(button, side),
                  ])),
              Positioned(
                  bottom: 10,
                  left: math.max(0, constraints.maxWidth / 2 - 48),
                  child: Material(
                    color: const Color(0xd21a2529),
                    borderRadius: BorderRadius.circular(24),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      IconButton(
                          icon: const Icon(Icons.tune, color: Colors.white),
                          tooltip: '调整键位',
                          onPressed: () async {
                            _touches.clear();
                            await showGameControls(widget.ffi, onScreen: true);
                            if (mounted) setState(() {});
                          }),
                      IconButton(
                          icon: const Icon(Icons.close, color: Colors.white),
                          tooltip: '隐藏游戏键盘',
                          onPressed: () => game.setOverlay(false)),
                    ]),
                  )),
            ]));
      }),
    );
  }
}
