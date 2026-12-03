// Phone and tablet screens. Run with CONSOLE_TOUCH=1 (tools/goldens.sh does).
import 'package:console_app/platform.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../tv_harness.dart';
import 'golden_harness.dart';
import 'pause_scene.dart';
import 'screens.dart';

/// An iPad (11-inch) upright and on its side, for the pause screen.
const _tablet = Size(834, 1194);
const _tabletWide = Size(1194, 834);
const _tabletInsets = EdgeInsets.only(top: 24, bottom: 20);

void main() {
  final skip = !goldensHere || !isTouch;
  screenTests([
    (name: 'phone', open: (t, {before}) async {
      await touchApp(t, tvNetworks: true, before: before);
      goldenScale(t);
    }),
    // On its side with the camera cutout on the left, then on the right (Android pads only that
    // side), so a full-screen layer kept inside the safe area shows a gap at that edge.
    for (final side in ['left', 'right'])
      (name: 'phone_${side}_cutout', open: (t, {before}) async {
        await touchApp(t, size: const Size(874, 402), padding: EdgeInsets.only(left: side == 'left' ? 62 : 0, right: side == 'right' ? 62 : 0, bottom: 21), tvNetworks: true, before: before);
        goldenScale(t, ratio: 0.75);
      }),
    // An iPad (11-inch).
    (name: 'tablet', open: (t, {before}) async {
      await touchApp(t, size: const Size(834, 1194), padding: const EdgeInsets.only(top: 24, bottom: 20), tvNetworks: true, before: before);
      goldenScale(t, ratio: 0.5);
    }),
  ], skip: skip);

  group('phone', () {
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
