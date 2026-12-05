// Phone and tablet screens. Run with CONSOLE_TOUCH=1 (tools/goldens.sh does).
import 'dart:async';

import 'package:console_app/platform.dart';
import 'package:console_app/state/app_state.dart';
import 'package:console_app/ui/nav.dart';
import 'package:console_app/ui/player/player_dock.dart';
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

/// A Galaxy S25 with Android's 3-button navigation: upright the buttons are under the screen,
/// on its side they are down the right edge, and the status bar stays on top (1.1.55 pass).
const _s25 = EdgeInsets.only(top: 40, bottom: 48);
const _s25Wide = EdgeInsets.only(top: 24, right: 48);
const _wide = Size(874, 402);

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

  // Screens that ran under bars or over each other on the S25 in the 1.1.55 pass, in both looks
  // (Frosted Glass stored as pictures, Flat checked for fit).
  for (final look in looks.entries) {
    group('phone ${look.key}', () {
      void glass(AppState a) => a.settings = a.settings.copyWith(glass: look.value);

      // #157: every row in sight above the control bar (it scrolls if there are more).
      for (final (name, size, padding) in [('phone_player_info', const Size(402, 874), _s25), ('phone_wide_player_info', _wide, _s25Wide)]) {
        testWidgets('Playback Info: $name', (t) async {
          await touchApp(t, size: size, padding: padding, before: glass);
          goldenScale(t, ratio: 0.75);
          await openPlayer(t, pauseItem());
          await t.tap(find.byTooltip('Playback Info (I)'));
          await goldenSettle(t);
          await expectScreen(t, name, picture: look.value);
        }, skip: skip);
      }

      // #158: the mini player above the bottom bar and clear of the system's buttons.
      for (final (name, size, padding) in [('phone_mini_player', const Size(402, 874), _s25), ('phone_wide_mini_player', _wide, _s25Wide)]) {
        testWidgets('mini player: $name', (t) async {
          await touchApp(t, size: size, padding: padding, tvNetworks: true, dock: true, before: glass);
          goldenScale(t, ratio: 0.75);
          unawaited(PlayerDock.instance.open((_) => const ColoredBox(color: Color(0xFF4797FF))));
          await goldenSettle(t);
          PlayerDock.instance.minimize();
          await goldenSettle(t);
          await expectScreen(t, name, picture: look.value);
        }, skip: skip);
      }

      // #173: Play or Resume across the screen, the round buttons in one row with their names under
      // them, even from a narrow Android phone through iPhone SE (3rd gen), the S25 and the iPhone
      // 16 Pro Max. Resume has the most round buttons (Restart and Trailer too).
      for (final (name, size, padding, resume) in [
        ('phone_320_resume', const Size(320, 640), const EdgeInsets.only(top: 24, bottom: 48), true),
        ('phone_360_resume', const Size(360, 780), _s25, true),
        ('phone_se_resume', const Size(375, 667), const EdgeInsets.only(top: 20), true),
        ('phone_s25_resume', const Size(384, 832), _s25, true),
        ('phone_412_resume', const Size(412, 915), _s25, true),
        ('phone_pro_max_resume', const Size(440, 956), const EdgeInsets.only(top: 62, bottom: 34), true),
        ('phone_360_play', const Size(360, 780), _s25, false),
        ('phone_412_play', const Size(412, 915), _s25, false),
      ]) {
        testWidgets('title page buttons: $name', (t) async {
          fakeResumeTrailer = resume;
          addTearDown(() => fakeResumeTrailer = false);
          await touchApp(t, size: size, padding: padding, tvNetworks: true, before: glass);
          goldenScale(t, ratio: 0.75);
          await goldenGo(t, const ItemDest('1'));
          await expectScreen(t, name, picture: look.value);
        }, skip: skip);
      }

      // #159: a clear logo, on its side under the status bar, clear of Back and the shell's logo.
      testWidgets('title page on its side with a clear logo', (t) async {
        fakeClearLogos = true;
        addTearDown(() => fakeClearLogos = false);
        await touchApp(t, size: _wide, padding: _s25Wide, tvNetworks: true, before: glass);
        goldenScale(t, ratio: 0.75);
        await goldenGo(t, const ItemDest('1'));
        await expectScreen(t, 'phone_wide_movie_logo', picture: look.value);
      }, skip: skip);
    });
  }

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
