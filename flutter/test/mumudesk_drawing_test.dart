import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/models/mumudesk_drawing.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('left monitor coordinates, multiple pointers, undo and clear', () {
    final drawing = MuMuDrawing(const Rect.fromLTWH(-100, 0, 100, 60));
    addTearDown(drawing.dispose);
    expect(drawing.begin(1, const Offset(2, 3), 0, 3), isTrue);
    expect(drawing.begin(2, const Offset(1, 1), 0, 3), isFalse);
    expect(drawing.move(2, const Offset(3, 4)), isFalse);
    expect(drawing.move(1, const Offset(12.3, 3)), isTrue);
    expect(drawing.end(1), isTrue);
    final first = drawing.snapshot();
    expect(first, '[[0,3,[[-98,3],[-88,3]]]]');
    drawing.begin(3, const Offset(6, 10), 3, 6);
    drawing.end(3);
    expect(drawing.snapshot(), '[[0,3,[[-98,3],[-88,3]]],[3,6,[[-94,10]]]]');
    drawing.undo();
    expect(drawing.snapshot(), first);
    drawing.clear();
    expect(drawing.snapshot(), '[]');
  });

  test('drag stays on screen and the point budget is released on undo', () {
    final drawing = MuMuDrawing(const Rect.fromLTWH(10, 20, 8000, 60));
    addTearDown(drawing.dispose);
    expect(drawing.begin(1, const Offset(-1, 0), 0, 3), isFalse);
    expect(drawing.begin(1, Offset.zero, 3, 10), isTrue);
    drawing.move(1, const Offset(9999, -100));
    expect(drawing.shareInterval, lessThan(const Duration(milliseconds: 17)));
    expect(drawing.snapshot(), '[[3,10,[[10,20],[8009,20]]]]');
    for (var x = 1; x <= 5000; x++) {
      drawing.move(1, Offset(x.toDouble(), 1));
    }
    drawing.end(1);
    expect(drawing.isFull, isTrue);
    expect(drawing.shareInterval, const Duration(milliseconds: 160));
    expect(jsonDecode(drawing.snapshot())[0][2], hasLength(4096));
    drawing.undo();
    expect(drawing.begin(2, Offset.zero, 3, 6), isTrue);
  });
}
