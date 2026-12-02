// Phone and tablet screens. Run with CONSOLE_TOUCH=1 (tools/goldens.sh does).
import 'package:console_app/platform.dart';
import 'package:console_app/ui/nav.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../tv_harness.dart';
import 'golden_harness.dart';
import 'pause_scene.dart';

/// An iPad (11-inch) upright and on its side.
const _tablet = Size(834, 1194);
const _tabletWide = Size(1194, 834);
const _tabletInsets = EdgeInsets.only(top: 24, bottom: 20);

const _pages = <String, Dest>{
  'movies': LibraryDest('1'),
  'movie': ItemDest('1'),
  'show': ItemDest('201'),
  'search': SearchDest('Film'),
  'settings': SettingsDest(),
};

void main() {
  goldenSetUp();
  final skip = !goldensHere || !isTouch;

  group('phone', () {
    testWidgets('home', (t) async {
      await touchApp(t);
      goldenScale(t, ratio: 2);
      await expectScreen(t, 'phone_home');
    }, skip: skip);

    for (final e in _pages.entries) {
      testWidgets(e.key, (t) async {
        await touchApp(t);
        goldenScale(t, ratio: 2);
        await goldenGo(t, e.value);
        await expectScreen(t, 'phone_${e.key}');
      }, skip: skip);
    }

    testWidgets('home on its side', (t) async {
      await touchApp(t, size: const Size(874, 402), padding: const EdgeInsets.only(left: 62, right: 62, bottom: 21));
      goldenScale(t, ratio: 2);
      await expectScreen(t, 'phone_wide_home');
    }, skip: skip);

    testWidgets('pause screen', (t) async {
      await touchApp(t);
      goldenScale(t, ratio: 2);
      await openPause(t, pauseItem(episode: true));
      await expectScreen(t, 'phone_pause');
    }, skip: skip);

    testWidgets('pause screen on its side', (t) async {
      await touchApp(t, size: const Size(874, 402), padding: const EdgeInsets.only(left: 62, right: 62, bottom: 21));
      goldenScale(t, ratio: 2);
      await openPause(t, pauseItem());
      await expectScreen(t, 'phone_wide_pause');
    }, skip: skip);

    // The camera on the left: tints and the pause screen reach the screen's edges, controls keep clear.
    testWidgets('player on its side, camera on the left', (t) async {
      await touchApp(t, size: const Size(874, 402), padding: const EdgeInsets.only(left: 62, right: 24, bottom: 21));
      goldenScale(t, ratio: 2);
      await openPlayer(t, pauseItem());
      await expectScreen(t, 'phone_wide_player');
    }, skip: skip);

    testWidgets('player paused on its side, camera on the left', (t) async {
      await touchApp(t, size: const Size(874, 402), padding: const EdgeInsets.only(left: 62, right: 24, bottom: 21));
      goldenScale(t, ratio: 2);
      await openPlayer(t, pauseItem(), paused: true);
      await expectScreen(t, 'phone_wide_player_paused');
    }, skip: skip);

    testWidgets('a tap in the camera strip resumes from the pause screen', (t) async {
      await touchApp(t, size: const Size(874, 402), padding: const EdgeInsets.only(left: 62, right: 24, bottom: 21));
      await openPlayer(t, pauseItem(), paused: true);
      expect(NoMpv.last!.state.playing, isFalse);
      await t.tapAt(const Offset(20, 200));
      await t.pump(const Duration(milliseconds: 400)); // past the double-tap wait
      expect(NoMpv.last!.state.playing, isTrue);
      debugNetworkImageHttpClientProvider = null;
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(minutes: 1));
    }, skip: skip);
  });

  group('tablet', () {
    testWidgets('home', (t) async {
      await touchApp(t, size: _tablet, padding: _tabletInsets);
      goldenScale(t);
      await expectScreen(t, 'tablet_home');
    }, skip: skip);

    for (final name in ['movies', 'movie']) {
      testWidgets(name, (t) async {
        await touchApp(t, size: _tablet, padding: _tabletInsets);
        goldenScale(t);
        await goldenGo(t, _pages[name]!);
        await expectScreen(t, 'tablet_$name');
      }, skip: skip);
    }

    testWidgets('home on its side', (t) async {
      await touchApp(t, size: _tabletWide, padding: _tabletInsets);
      goldenScale(t);
      await expectScreen(t, 'tablet_wide_home');
    }, skip: skip);

    testWidgets('pause screen', (t) async {
      await touchApp(t, size: _tablet, padding: _tabletInsets);
      goldenScale(t);
      await openPause(t, pauseItem());
      await expectScreen(t, 'tablet_pause');
    }, skip: skip);

    testWidgets('pause screen on its side', (t) async {
      await touchApp(t, size: _tabletWide, padding: _tabletInsets);
      goldenScale(t);
      await openPause(t, pauseItem());
      await expectScreen(t, 'tablet_wide_pause');
    }, skip: skip);
  });
}
