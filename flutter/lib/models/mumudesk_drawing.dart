import 'dart:convert';

import 'package:flutter/material.dart';

class _Line {
  final int color;
  final int width;
  final List<Offset> points;

  _Line(this.color, this.width, Offset start) : points = [start];
}

/// Coordinates are local to the full-size frame until encoded for the
/// Windows virtual desktop. The frame may be left of the primary screen.
class MuMuDrawing extends ChangeNotifier {
  static const colors = [
    Color(0xfff44747),
    Color(0xffffbf00),
    Color(0xff13bf8c),
    Color(0xff239bff),
    Color(0xffffffff),
  ];
  static const sizes = [3, 6, 10];

  final Rect frame;
  final _lines = <_Line>[];
  int _pointCount = 0;
  int? _pointer;

  MuMuDrawing(this.frame);

  bool get isEmpty => _lines.isEmpty;
  // Each update resends all points. Keep the full-board traffic budget while
  // allowing a short stroke to track the display refresh.
  Duration get shareInterval => Duration(
      microseconds: (_pointCount * 160000 ~/ 4096).clamp(16667, 160000).toInt());

  bool get isFull =>
      _pointCount >= 4096 || (_pointer == null && _lines.length >= 64);

  Offset _point(Offset local) => Offset(
        local.dx.roundToDouble().clamp(0.0, frame.width - 1).toDouble(),
        local.dy.roundToDouble().clamp(0.0, frame.height - 1).toDouble(),
      );

  bool begin(int pointer, Offset local, int color, int width) {
    if (_pointer != null ||
        isFull ||
        !local.isFinite ||
        !(Offset.zero & frame.size).contains(local) ||
        color < 0 ||
        color >= colors.length ||
        !sizes.contains(width)) {
      return false;
    }
    _lines.add(_Line(color, width, _point(local)));
    _pointer = pointer;
    _pointCount++;
    notifyListeners();
    return true;
  }

  bool move(int pointer, Offset local) {
    if (_pointer != pointer || isFull || !local.isFinite) return false;
    final point = _point(local);
    if (_lines.last.points.last == point) return false;
    _lines.last.points.add(point);
    _pointCount++;
    notifyListeners();
    return true;
  }

  bool end(int pointer) {
    if (_pointer != pointer) return false;
    _pointer = null;
    return true;
  }

  void undo() {
    if (isEmpty) return;
    _pointer = null;
    _pointCount -= _lines.removeLast().points.length;
    notifyListeners();
  }

  void clear() {
    _pointer = null;
    _lines.clear();
    _pointCount = 0;
    notifyListeners();
  }

  String snapshot() => jsonEncode([
        for (final line in _lines)
          [
            line.color,
            line.width,
            [
              for (final p in line.points)
                [(frame.left + p.dx).round(), (frame.top + p.dy).round()],
            ]
          ],
      ]);
}

class MuMuDrawingPainter extends CustomPainter {
  final MuMuDrawing drawing;
  MuMuDrawingPainter(this.drawing) : super(repaint: drawing);

  @override
  void paint(Canvas canvas, Size size) {
    final brush = Paint()
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    for (final line in drawing._lines) {
      brush.color = MuMuDrawing.colors[line.color];
      brush.strokeWidth = line.width.toDouble();
      if (line.points.length == 1) {
        brush.style = PaintingStyle.fill;
        canvas.drawCircle(line.points.first, line.width / 2, brush);
      } else {
        brush.style = PaintingStyle.stroke;
        canvas.drawPath(Path()..addPolygon(line.points, false), brush);
      }
    }
  }

  @override
  bool shouldRepaint(MuMuDrawingPainter oldDelegate) =>
      oldDelegate.drawing != drawing;
}
