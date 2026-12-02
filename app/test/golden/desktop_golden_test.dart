// Desktop window screens (Windows, Mac). Run without CONSOLE_TV or CONSOLE_TOUCH.
import 'package:console_app/platform.dart';
import 'package:console_app/ui/nav.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../tv_harness.dart';
import 'golden_harness.dart';
import 'pause_scene.dart';

const _pages = <String, Dest>{
  'movies': LibraryDest('1'),
  'movie': ItemDest('1'),
  'settings': SettingsDest(),
};

void main() {
  goldenSetUp();
  final skip = !goldensHere || isTv || isTouch;

  /// The harness's TV-sized window, as a desktop lays it out (1440x810 logical).
  Future<void> open(WidgetTester t) async {
    await tvApp(t);
    t.view.physicalSize = const Size(1440, 810);
    t.view.devicePixelRatio = 1;
    await goldenSettle(t, rounds: 2);
  }

  testWidgets('home', (t) async {
    await open(t);
    await expectScreen(t, 'desktop_home');
  }, skip: skip);

  for (final e in _pages.entries) {
    testWidgets(e.key, (t) async {
      await open(t);
      await goldenGo(t, e.value);
      await expectScreen(t, 'desktop_${e.key}');
    }, skip: skip);
  }

  testWidgets('pause screen', (t) async {
    await open(t);
    await openPause(t, pauseItem());
    await expectScreen(t, 'desktop_pause');
  }, skip: skip);
}
