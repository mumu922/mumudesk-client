import 'dart:convert';

enum GameButton {
  up('上', 'W'),
  down('下', 'S'),
  left('左', 'A'),
  right('右', 'D'),
  a('A', 'SPACE'),
  b('B', 'K'),
  x('X', 'J'),
  y('Y', 'L'),
  lb('LB', 'Q'),
  rb('RB', 'E'),
  lt('LT', 'U'),
  rt('RT', 'I'),
  start('Start', 'RETURN'),
  back('Back', 'ESCAPE'),
  ls('LS', 'SHIFT'),
  rs('RS', 'R'),
  lookUp('右摇杆 ↑', 'UP'),
  lookDown('右摇杆 ↓', 'DOWN'),
  lookLeft('右摇杆 ←', 'LEFT'),
  lookRight('右摇杆 →', 'RIGHT');

  final String label;
  final String defaultKey;
  const GameButton(this.label, this.defaultKey);
}

typedef PadSample = ({
  int buttons,
  int leftX,
  int leftY,
  int rightX,
  int rightY,
  int leftTrigger,
  int rightTrigger
});

const PadSample neutralPad = (
  buttons: 0,
  leftX: 0,
  leftY: 0,
  rightX: 0,
  rightY: 0,
  leftTrigger: 0,
  rightTrigger: 0,
);

List<Object> padReport(PadSample? sample) {
  final state = sample ?? neutralPad;
  return [
    sample != null,
    state.buttons & 0xf3ff,
    state.leftTrigger,
    state.rightTrigger,
    state.leftX,
    state.leftY,
    state.rightX,
    state.rightY,
  ];
}

const gameKeyNames = {
  '': '关闭',
  'SPACE': '空格',
  'RETURN': '回车',
  'ESCAPE': 'Esc',
  'SHIFT': 'Shift',
  'CONTROL': 'Ctrl',
  'TAB': 'Tab',
  'UP': '↑',
  'DOWN': '↓',
  'LEFT': '←',
  'RIGHT': '→',
};

final gameKeys = [
  ...gameKeyNames.keys,
  ...'ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789'.split('')
];

class GameLayout {
  final Map<GameButton, String> keys;
  double deadZone;
  double size;
  double opacity;
  bool leftHanded;

  GameLayout()
      : keys = {for (final b in GameButton.values) b: b.defaultKey},
        deadZone = .25,
        size = 1,
        opacity = .8,
        leftHanded = false;

  void preset(bool arrows) {
    for (final b in GameButton.values) {
      keys[b] = b.defaultKey;
    }
    if (arrows) {
      keys.addAll({
        GameButton.up: 'UP',
        GameButton.left: 'LEFT',
        GameButton.down: 'DOWN',
        GameButton.right: 'RIGHT'
      });
    }
  }

  String encode() => jsonEncode({
        'keys': {for (final e in keys.entries) e.key.name: e.value},
        'deadZone': deadZone,
        'size': size,
        'opacity': opacity,
        'leftHanded': leftHanded,
      });

  factory GameLayout.decode(String raw) {
    final layout = GameLayout();
    if (raw.isEmpty) return layout;
    try {
      final map = jsonDecode(raw);
      if (map is! Map) return layout;
      final keys = map['keys'];
      if (keys is Map) {
        for (final button in GameButton.values) {
          final key = keys[button.name];
          if (key is String && gameKeys.contains(key)) {
            layout.keys[button] = key;
          }
        }
      }
      double bounded(String key, double min, double max, double fallback) {
        final n = map[key];
        return n is num && n.isFinite ? n.clamp(min, max).toDouble() : fallback;
      }

      layout.deadZone = bounded('deadZone', .1, .5, layout.deadZone);
      layout.size = bounded('size', .7, 1.4, layout.size);
      layout.opacity = bounded('opacity', .3, 1, layout.opacity);
      layout.leftHanded = map['leftHanded'] == true;
    } on FormatException {
      return GameLayout();
    }
    return layout;
  }
}

Set<GameButton> gameDirections(double x, double y, double threshold,
        {bool rightStick = false}) =>
    {
      if (x < -threshold) rightStick ? GameButton.lookLeft : GameButton.left,
      if (x > threshold) rightStick ? GameButton.lookRight : GameButton.right,
      if (y > threshold) rightStick ? GameButton.lookUp : GameButton.up,
      if (y < -threshold) rightStick ? GameButton.lookDown : GameButton.down,
    };

Set<GameButton> activePadButtons(PadSample pad, double threshold) {
  const masks = {
    0x1: GameButton.up,
    0x2: GameButton.down,
    0x4: GameButton.left,
    0x8: GameButton.right,
    0x10: GameButton.start,
    0x20: GameButton.back,
    0x40: GameButton.ls,
    0x80: GameButton.rs,
    0x100: GameButton.lb,
    0x200: GameButton.rb,
    0x1000: GameButton.a,
    0x2000: GameButton.b,
    0x4000: GameButton.x,
    0x8000: GameButton.y,
  };
  return {
    for (final e in masks.entries)
      if (pad.buttons & e.key != 0) e.value,
    if (pad.leftTrigger > 30) GameButton.lt,
    if (pad.rightTrigger > 30) GameButton.rt,
    ...gameDirections(pad.leftX / 32768, pad.leftY / 32768, threshold),
    ...gameDirections(pad.rightX / 32768, pad.rightY / 32768, threshold,
        rightStick: true),
  };
}

/// Multiple fingers and physical controls can resolve to one key. Only emit
/// edges of the union so releasing one source doesn't cancel another.
class GameKeys {
  final void Function(String key, bool down) emit;
  final Map<Object, Set<GameButton>> _sources = {};
  Set<String> _held = {};
  GameKeys(this.emit);

  void update(GameLayout layout, Object source, Set<GameButton> buttons) {
    if (buttons.isEmpty) {
      _sources.remove(source);
    } else {
      _sources[source] = buttons;
    }
    final next = <String>{
      for (final group in _sources.values)
        for (final b in group)
          if (layout.keys[b]?.isNotEmpty == true) 'VK_${layout.keys[b]}',
    };
    for (final name in _held.difference(next)) {
      emit(name, false);
    }
    for (final name in next.difference(_held)) {
      emit(name, true);
    }
    _held = next;
  }

  void release() {
    _sources.clear();
    for (final key in _held) {
      emit(key, false);
    }
    _held.clear();
  }
}
