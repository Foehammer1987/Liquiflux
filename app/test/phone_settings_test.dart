// Settings on a phone or tablet (issue #71): a phone lists the sections and opens one over
// the whole width, Back returns to the list (not out of Settings), choices open a sheet, and
// no setting's name is squeezed so narrow that a word breaks. A tablet shows the list and the
// open section side by side.
//
// Needs the touch layout: run with CONSOLE_TOUCH=1.
import 'package:console_app/platform.dart';
import 'package:console_app/ui/nav.dart';
import 'package:console_app/ui/pages/settings_page.dart';
import 'package:console_app/ui/touch.dart';
import 'package:console_core/console_core.dart' show playbackLanguages;
import 'package:console_ui/console_ui.dart' show ConsoleSwitch, Focusable, LucideIcons;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'tv_harness.dart';

Future<void> _wait(WidgetTester t, [int frames = 10]) async {
  for (var i = 0; i < frames; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

String _tab(WidgetTester t) => t.widget<TouchBar>(find.byType(TouchBar)).current;

ShellNav _nav(WidgetTester t) => ShellNav.of(t.element(find.descendant(of: find.byType(ShellNav), matching: find.byType(Navigator)).first));

Future<void> _back(WidgetTester t) async {
  await t.binding.handlePopRoute();
  await _wait(t);
}

Future<void> _tap(WidgetTester t, Finder f) async {
  await t.ensureVisible(f);
  await t.pump();
  await t.tap(f, warnIfMissed: false);
  await _wait(t);
}

const _sections = ['Plex', 'Add-ons', 'Tracking', 'Playback', 'Audio & Subtitles', 'Video', 'Appearance', 'Notifications', 'Advanced', 'About'];

/// Whether [label] is laid out without a word broken over two lines: each line of the text
/// ends at a space (or the end).
bool _wordsWhole(WidgetTester t, Finder f) {
  final p = t.renderObject<RenderParagraph>(f);
  final text = p.text.toPlainText();
  final tp = TextPainter(text: p.text, textDirection: TextDirection.ltr, textScaler: p.textScaler)..layout(maxWidth: p.size.width);
  addTearDown(tp.dispose);
  var start = 0;
  while (start < text.length) {
    final end = tp.getLineBoundary(TextPosition(offset: start)).end;
    if (end <= start || end >= text.length) break;
    final before = text[end - 1];
    final after = text[end];
    if (before != ' ' && after != ' ' && before != '-') return false;
    start = end;
  }
  return true;
}

void main() {
  final skip = !isTouch;

  group('phone', () {
    testWidgets('lists every section in groups, each opening over the whole width', (t) async {
      await touchApp(t);
      _nav(t).go(const SettingsDest());
      await _wait(t);
      for (final g in ['ACCOUNT', 'WATCHING', 'APP']) {
        expect(find.text(g), findsOneWidget);
      }
      for (final s in _sections) {
        expect(find.text(s), findsOneWidget, reason: s);
      }
      expect(find.byType(TouchSettingRow), findsNothing);

      await _tap(t, find.text('Playback'));
      expect(find.text('Quality'), findsOneWidget);
      expect(find.text('ACCOUNT'), findsNothing);
      expect(find.byType(TouchSettingRow), findsWidgets);
      expect(t.takeException(), isNull);
    }, skip: skip);

    testWidgets('Playback has Pause When the Screen Is Off, on; a tap turns it off (issue #139)', (t) async {
      await touchApp(t);
      _nav(t).go(const SettingsDest());
      await _wait(t);
      await _tap(t, find.text('Playback'));
      final label = find.text('Pause When the Screen Is Off');
      await t.scrollUntilVisible(label, 300, scrollable: find.byType(Scrollable).last);
      await _wait(t, 3);
      final toggle = find.descendant(of: find.ancestor(of: label, matching: find.byType(TouchSettingRow)), matching: find.byType(ConsoleSwitch));
      expect(t.widget<ConsoleSwitch>(toggle).value, isTrue);
      expect(_wordsWhole(t, label), isTrue);
      await _tap(t, toggle);
      expect(t.widget<ConsoleSwitch>(toggle).value, isFalse);
      expect(t.takeException(), isNull);
    }, skip: skip);

    testWidgets('an iPhone has no Pause When the Screen Is Off: it stops by itself', (t) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      await touchApp(t);
      _nav(t).go(const SettingsDest());
      await _wait(t);
      await _tap(t, find.text('Playback'));
      final gestures = find.text('Player Gestures');
      await t.scrollUntilVisible(gestures, 300, scrollable: find.byType(Scrollable).last);
      await _wait(t, 3);
      expect(find.text('Pause When the Screen Is Off'), findsNothing);
      debugDefaultTargetPlatformOverride = null;
    }, skip: skip);

    testWidgets('Back from a section returns to the list, then Back leaves Settings', (t) async {
      await touchApp(t);
      _nav(t).go(const CollectionsDest());
      await _wait(t);
      _nav(t).go(const SettingsDest());
      await _wait(t);
      await _tap(t, find.text('Audio & Subtitles'));
      expect(find.text('Languages'), findsOneWidget);

      await _back(t);
      expect(find.text('ACCOUNT'), findsOneWidget, reason: 'Back went to the list');
      expect(_tab(t), 'settings');

      await _back(t);
      expect(_tab(t), 'collections');
      expect(t.takeException(), isNull);
    }, skip: skip);

    testWidgets('the iOS edge swipe from a section returns to the list', (t) async {
      // The swipe is the app's own gesture (BackSwipe), not the route's Cupertino one that
      // PopScope would turn off: it asks the page navigator to maybePop, which the section's
      // PopScope answers by closing the section.
      await touchApp(t);
      _nav(t).go(const CollectionsDest());
      await _wait(t);
      _nav(t).go(const SettingsDest());
      await _wait(t);
      await _tap(t, find.text('Video'));
      final swipe = t.widget<BackSwipe>(find.byType(BackSwipe));
      expect(swipe.canGoBack(), isTrue);
      swipe.onBack();
      await _wait(t);
      expect(find.text('ACCOUNT'), findsOneWidget);
      expect(_tab(t), 'settings');
      swipe.onBack();
      await _wait(t);
      expect(_tab(t), 'collections');
    }, skip: skip);

    testWidgets('the arrow at the top returns to the list', (t) async {
      await touchApp(t);
      _nav(t).go(const SettingsDest());
      await _wait(t);
      await _tap(t, find.text('Video'));
      expect(find.text('Picture Size'), findsOneWidget);
      await _tap(t, find.byKey(const ValueKey('settings-back')));
      expect(find.text('ACCOUNT'), findsOneWidget);
    }, skip: skip);

    testWidgets('a choice opens a sheet, and picking saves it', (t) async {
      final app = await touchApp(t);
      _nav(t).go(const SettingsDest());
      await _wait(t);
      await _tap(t, find.text('Playback'));
      await _tap(t, find.text('Skip Back'));
      expect(find.text('15 seconds'), findsOneWidget);
      await _tap(t, find.text('15 seconds'));
      expect(app.settings.playback.skipBack, 15);
      expect(find.text('15 seconds'), findsOneWidget, reason: 'the row shows the new value');
    }, skip: skip);

    testWidgets('a long list of choices opens with the ticked one in view', (t) async {
      await touchApp(t, before: (app) => app.settings = app.settings.copyWith(playback: app.settings.playback.copyWith(audioLanguage: playbackLanguages.last.$1)));
      _nav(t).go(const SettingsDest());
      await _wait(t);
      await _tap(t, find.text('Audio & Subtitles'));
      await _tap(t, find.text('Audio Language'));
      final ticked = find.byIcon(LucideIcons.check);
      expect(ticked, findsOneWidget);
      final y = t.getCenter(ticked).dy;
      expect(y, lessThan(874), reason: 'the ticked language is on screen');
      expect(y, greaterThan(0));
    }, skip: skip);

    testWidgets('a switch row is one stop for a keyboard, and says whether it is on', (t) async {
      final app = await touchApp(t);
      _nav(t).go(const SettingsDest());
      await _wait(t);
      await _tap(t, find.text('Appearance'));
      final handle = t.ensureSemantics();
      final row = find.ancestor(of: find.text('Hide Episode Names'), matching: find.byType(TouchSettingRow));
      final was = app.settings.spoilers.titles;
      expect(t.getSemantics(find.descendant(of: row, matching: find.byType(Focusable)).first), isSemantics(isButton: true, isToggled: was, isFocusable: true, hasTapAction: true, label: 'Hide Episode Names\nShows “Episode 4” until you’ve watched it, for names that give the twist away.'));
      handle.dispose();
    }, skip: skip);

    testWidgets('a switch flips from anywhere on its row', (t) async {
      final app = await touchApp(t);
      _nav(t).go(const SettingsDest());
      await _wait(t);
      await _tap(t, find.text('Appearance'));
      final was = app.settings.spoilers.titles;
      await _tap(t, find.text('Hide Episode Names'));
      expect(app.settings.spoilers.titles, !was);
    }, skip: skip);

    for (final size in const [Size(360, 780), Size(402, 874)]) {
      testWidgets('no word of a setting\'s name breaks at ${size.width.toInt()} wide', (t) async {
        await touchApp(t, size: Size(size.width, 4000));
        _nav(t).go(const SettingsDest());
        await _wait(t);
        for (final s in _sections) {
          await _tap(t, find.text(s));
          for (final row in t.widgetList<TouchSettingRow>(find.byType(TouchSettingRow))) {
            final label = find.descendant(of: find.byWidget(row), matching: find.text(row.label));
            expect(_wordsWhole(t, label), isTrue, reason: '"${row.label}" in $s');
          }
          await _tap(t, find.byKey(const ValueKey('settings-back')));
        }
        expect(t.takeException(), isNull);
      }, skip: skip);
    }
  });

  testWidgets('tablet: the list and the open section side by side', (t) async {
    await touchApp(t, size: const Size(834, 1194), padding: const EdgeInsets.only(top: 24, bottom: 20));
    _nav(t).go(const SettingsDest());
    await _wait(t);
    expect(find.text('ACCOUNT'), findsOneWidget);
    expect(find.text('Plex Media Server'), findsOneWidget, reason: 'Plex is open to start with');
    await _tap(t, find.text('Playback'));
    expect(find.text('ACCOUNT'), findsOneWidget);
    expect(find.text('Quality'), findsOneWidget);
    expect(find.byKey(const ValueKey('settings-back')), findsNothing);
    expect(t.takeException(), isNull);
  }, skip: skip);
}
