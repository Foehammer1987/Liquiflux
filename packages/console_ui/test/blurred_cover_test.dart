import 'dart:ui' as ui;

import 'package:console_ui/console_ui.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';

/// A [w]x[h] picture, red on the left half and blue on the right.
ui.Image halves(int w, int h) {
  final rec = ui.PictureRecorder();
  Canvas(rec)
    ..drawRect(Rect.fromLTWH(0, 0, w / 2, h.toDouble()), Paint()..color = const Color(0xFFFF0000))
    ..drawRect(Rect.fromLTWH(w / 2, 0, w / 2, h.toDouble()), Paint()..color = const Color(0xFF0000FF));
  return rec.endRecording().toImageSync(w, h);
}

void main() {
  test('the window art is blurred into a small copy, edges clamped rather than faded', () async {
    final img = blurredCover(halves(400, 200), const Size(1440, 810), sigma: 48);
    // 6 / 48 of the window.
    expect((img.width, img.height), (180, 102));
    final px = (await img.toByteData())!;
    (int, int, int, int) at(int x, int y) {
      final i = (y * img.width + x) * 4;
      return (px.getUint8(i), px.getUint8(i + 1), px.getUint8(i + 2), px.getUint8(i + 3));
    }

    // Corners stay opaque and keep their side's colour; the middle mixes the two.
    final (r0, _, b0, a0) = at(0, 0);
    final (r1, _, b1, a1) = at(img.width - 1, img.height - 1);
    final (rm, _, bm, _) = at(img.width ~/ 2, img.height ~/ 2);
    expect((a0, a1), (255, 255));
    expect(r0, greaterThan(200));
    expect(b0, lessThan(55));
    expect(b1, greaterThan(200));
    expect(r1, lessThan(55));
    expect((rm - bm).abs(), lessThan(40));
  });
}
