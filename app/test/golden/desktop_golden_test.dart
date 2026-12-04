// Desktop window screens (Windows, Mac). Run without CONSOLE_TV or CONSOLE_TOUCH.
import 'package:console_app/platform.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../tv_harness.dart';
import 'golden_harness.dart';
import 'pause_scene.dart';
import 'screens.dart';

/// The harness's window resized to [size] logical pixels, drawn at [ratio] (smaller pictures).
OpenApp _window(Size size, double ratio) => (t, {before}) async {
  // No TvCanvas: the desktop app lays out at the window's own size (main.dart).
  await tvApp(t, before: before, canvas: false);
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  goldenScale(t, ratio: ratio);
  await goldenSettle(t, rounds: 2);
};

void main() {
  final skip = !goldensHere || isTv || isTouch;
  screenTests([
    (name: 'desktop', open: _window(const Size(1920, 1080), 0.5)),
    // The smallest window the app allows (main.dart's minimumSize).
    (name: 'window', open: _window(const Size(960, 600), 0.75)),
  ], skip: skip);

  /// The harness's TV-sized window, as a desktop lays it out (1440x810 logical).
  Future<void> open(WidgetTester t) async {
    await tvApp(t);
    t.view.physicalSize = const Size(1440, 810);
    t.view.devicePixelRatio = 1;
    await goldenSettle(t, rounds: 2);
  }

  // #154: the smallest window, with a clear logo on the banner: the banner's text fits under
  // the search strip and Continue Watching shows below it.
  for (final look in looks.entries) {
    testWidgets('smallest window, a clear logo on the banner (${look.key})', (t) async {
      fakeClearLogos = true;
      addTearDown(() => fakeClearLogos = false);
      await _window(const Size(960, 600), 0.75)(t, before: (a) => a.settings = a.settings.copyWith(glass: look.value));
      await expectScreen(t, 'window_home_logo', picture: look.value);
    }, skip: skip);
  }

  testWidgets('pause screen', (t) async {
    await open(t);
    await openPause(t, pauseItem());
    await expectScreen(t, 'desktop_pause');
  }, skip: skip);
}
