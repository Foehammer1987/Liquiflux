import 'dart:ui' show Rect;

import 'package:console_app/services/window_bounds.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const main = Rect.fromLTWH(0, 0, 1920, 1040);
  const left = Rect.fromLTWH(-2560, 0, 2560, 1400);

  test('a saved place on a screen that is still there is kept', () {
    expect(WindowBounds.onScreen(const Rect.fromLTWH(200, 100, 1440, 900), [main]), isTrue);
    expect(WindowBounds.onScreen(const Rect.fromLTWH(-2000, 50, 1440, 900), [main, left]), isTrue);
  });

  test('a saved place on an unplugged monitor, or with its title bar out of reach, is dropped', () {
    expect(WindowBounds.onScreen(const Rect.fromLTWH(-2000, 50, 1440, 900), [main]), isFalse);
    expect(WindowBounds.onScreen(const Rect.fromLTWH(1880, 100, 1440, 900), [main]), isFalse);
    expect(WindowBounds.onScreen(const Rect.fromLTWH(200, -300, 1440, 900), [main]), isFalse);
  });

  test('bounds survive a save and load; bad files read as nothing', () {
    final back = WindowBounds.decode(WindowBounds.encode(const Rect.fromLTWH(-1900, 40, 1600, 950), true));
    expect(back?.rect, const Rect.fromLTWH(-1900, 40, 1600, 950));
    expect(back?.maximized, isTrue);
    expect(WindowBounds.decode('[]'), isNull);
    expect(WindowBounds.decode('{"x":1,"y":2,"w":"big","h":3}'), isNull);
    expect(WindowBounds.decode('{"x":1,"y":2,"w":10,"h":10}'), isNull);
  });
}
