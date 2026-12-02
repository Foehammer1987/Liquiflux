// TV screens (1080p, as a remote sees them). Run with CONSOLE_TV=1 (tools/goldens.sh does).
import 'package:console_app/platform.dart';
import 'package:console_app/ui/nav.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../tv_harness.dart';
import 'golden_harness.dart';
import 'pause_scene.dart';

const _pages = <String, Dest>{'movies': LibraryDest('1'), 'movie': ItemDest('1'), 'show': ItemDest('201'), 'trending': TrendingDest(), 'settings': SettingsDest()};

void main() {
  goldenSetUp();
  final skip = !goldensHere || !isTv;

  testWidgets('home', (t) async {
    await tvApp(t);
    goldenScale(t, ratio: 1.5);
    await expectScreen(t, 'tv_home');
  }, skip: skip);

  testWidgets('home with the sidebar open', (t) async {
    await tvApp(t);
    goldenScale(t, ratio: 1.5);
    await press(t, LogicalKeyboardKey.arrowLeft);
    await expectScreen(t, 'tv_home_sidebar');
  }, skip: skip);

  for (final e in _pages.entries) {
    testWidgets(e.key, (t) async {
      await tvApp(t);
      goldenScale(t, ratio: 1.5);
      await goldenGo(t, e.value);
      await expectScreen(t, 'tv_${e.key}');
    }, skip: skip);
  }

  testWidgets('pause screen', (t) async {
    await tvApp(t);
    goldenScale(t, ratio: 1.5);
    await openPause(t, pauseItem());
    await expectScreen(t, 'tv_pause');
  }, skip: skip);
}
