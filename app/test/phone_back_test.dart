// Android Back on a phone or tablet (issue #64): Back from a More page returns to where More
// was opened, Back from any other tab goes Home, and only Back on Home leaves the app. The
// profile picker closes on Back without taking the app with it, with the Back key (or a
// phone's buttons bar) and with the gesture.
//
// Needs the touch layout: run with CONSOLE_TOUCH=1.
import 'package:console_app/platform.dart';
import 'package:console_app/ui/home/spotlight.dart';
import 'package:console_app/ui/nav.dart';
import 'package:console_app/ui/profiles.dart';
import 'package:console_app/ui/touch.dart';
import 'package:console_core/console_core.dart' show PlexHomeUser;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'tv_harness.dart';

/// Counts the app's attempts to leave (SystemNavigator.pop; only made on Android, so these
/// tests mostly go by which tab is lit).
class _System {
  _System(WidgetTester t) {
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'SystemNavigator.pop') leaves++;
      return null;
    });
    addTearDown(() => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
  }
  int leaves = 0;
}

Future<void> _wait(WidgetTester t, [int frames = 10]) async {
  for (var i = 0; i < frames; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

String _tab(WidgetTester t) => t.widget<TouchBar>(find.byType(TouchBar)).current;

ShellNav _nav(WidgetTester t) => ShellNav.of(t.element(find.descendant(of: find.byType(ShellNav), matching: find.byType(Navigator)).first));

/// Android's system Back: the gesture, or a Back key nothing in the app handled.
Future<void> _back(WidgetTester t) async {
  await t.binding.handlePopRoute();
  await _wait(t);
}

void main() {
  group('Back on a phone', () {
    testWidgets('a More page goes back to the tab More was opened on, then Home, then out', (t) async {
      final sys = _System(t);
      await touchApp(t);
      _nav(t).go(const CollectionsDest());
      await _wait(t);
      expect(_tab(t), 'collections');

      for (final d in const <Dest>[MoodsDest(), ChannelsDest(), RequestsDest(), SettingsDest(), TrendingDest()]) {
        _nav(t).go(d);
        await _wait(t);
        expect(_tab(t), d.railId);
        await _back(t);
        expect(_tab(t), 'collections', reason: 'Back from $d');
        expect(sys.leaves, 0, reason: 'Back from $d left the app');
      }

      // Collections is a tab: Back goes Home first.
      await _back(t);
      expect(_tab(t), 'home');
      expect(sys.leaves, 0);
      // Back on Home leaves (on Android; a test runs on a desktop, where it stays).
      expect(t.takeException(), isNull);
    });

    testWidgets('a second More page takes the first one\'s place: Back still returns to where More was opened', (t) async {
      final sys = _System(t);
      await touchApp(t);
      _nav(t).go(const LibraryDest('1'));
      await _wait(t);
      _nav(t).go(const MoodsDest());
      await _wait(t);
      _nav(t).go(const ChannelsDest());
      await _wait(t);
      expect(_tab(t), 'channels');
      await _back(t);
      expect(_tab(t), 'library:1');
      await _back(t);
      expect(_tab(t), 'home');
      expect(sys.leaves, 0);
    });

    testWidgets('a More page opened over a title page goes back to that title page', (t) async {
      await touchApp(t);
      _nav(t).go(const LibraryDest('1'));
      await _wait(t);
      _nav(t).push(const ItemDest('1'));
      await _wait(t);
      final title = find.descendant(of: find.byType(Navigator).last, matching: find.byWidgetPredicate((w) => w.runtimeType.toString() == 'ItemPage'));
      expect(title, findsOneWidget);
      _nav(t).go(const SettingsDest());
      await _wait(t);
      expect(_tab(t), 'settings');
      await _back(t);
      expect(_tab(t), 'library:1', reason: 'the tab under the title page is lit again');
      expect(find.byWidgetPredicate((w) => w.runtimeType.toString() == 'ItemPage'), findsOneWidget);
    });

    testWidgets('the bottom bar\'s More sheet opens its pages the same way', (t) async {
      final sys = _System(t);
      await touchApp(t);
      await t.tap(find.text('More').last);
      await _wait(t);
      await t.tap(find.text('Moods').last);
      await _wait(t);
      expect(_tab(t), 'moods');
      await _back(t);
      expect(_tab(t), 'home');
      expect(sys.leaves, 0);
    });

    testWidgets('a More page over search results: Back brings the results back with their words, then where the search started', (t) async {
      await touchApp(t);
      _nav(t).go(const CollectionsDest());
      await _wait(t);
      _nav(t).go(const SearchDest('Film'));
      await _wait(t);
      _nav(t).go(const SettingsDest());
      await _wait(t);
      await _back(t);
      expect(_tab(t), 'search');
      expect(find.widgetWithText(TextField, 'Film'), findsOneWidget, reason: 'the search box shows the words again');
      await _back(t);
      expect(_tab(t), 'collections');
    });

    testWidgets('leaving a More page by a tab forgets where an earlier search started', (t) async {
      await touchApp(t);
      _nav(t).go(const CollectionsDest());
      await _wait(t);
      _nav(t).go(const SearchDest('Film'));
      await _wait(t);
      _nav(t).go(const SettingsDest());
      await _wait(t);
      _nav(t).go(const HomeDest());
      await _wait(t);
      _nav(t).go(const SearchDest('Show'));
      await _wait(t);
      await _back(t);
      expect(_tab(t), 'home', reason: 'not back to Collections, where the old search started');
    });

    testWidgets('Home\'s Spotlight (and its trailer) pauses under a More page and resumes after', (t) async {
      await touchApp(t);
      bool active() => t.widget<Spotlight>(find.byType(Spotlight, skipOffstage: false)).active;
      expect(active(), isTrue);
      _nav(t).go(const MoodsDest());
      await _wait(t);
      expect(active(), isFalse);
      await _back(t);
      expect(active(), isTrue);
    });

    testWidgets('Back from search results returns to the page the search started on', (t) async {
      final sys = _System(t);
      await touchApp(t);
      _nav(t).go(const CollectionsDest());
      await _wait(t);
      _nav(t).go(const SearchDest('Film'));
      await _wait(t);
      await _back(t);
      expect(_tab(t), 'collections');
      await _back(t);
      expect(_tab(t), 'home');
      expect(sys.leaves, 0);
    });
  }, skip: !isTouch);

  group('Who\'s watching?', () {
    /// Collections, then More > Switch Profile, as the S25 sweep did.
    Future<_System> openPicker(WidgetTester t) async {
      final sys = _System(t);
      await touchApp(t, before: (s) => s.homeList = const [PlexHomeUser(uuid: 'a', title: 'Sam', admin: true), PlexHomeUser(uuid: 'b', title: 'Kid')]);
      _nav(t).go(const CollectionsDest());
      await _wait(t);
      await t.tap(find.text('More').last);
      await _wait(t);
      await t.tap(find.textContaining('Switch Profile').last);
      await _wait(t);
      expect(find.byType(ProfilePicker), findsOneWidget);
      return sys;
    }

    testWidgets('the Back key closes only the picker, though the focus is still on the page below', (t) async {
      final sys = await openPicker(t);
      // On the phone the picker's profiles load from plex.tv first, and until then the focus
      // stays on the page below: the Back key reaches the shell's Back shortcut.
      final page = Focus.of(t.element(find.text('Collections').last));
      page.requestFocus();
      await t.pump();
      expect(FocusManager.instance.primaryFocus, page);
      await simulateKeyDownEvent(LogicalKeyboardKey.goBack, physicalKey: PhysicalKeyboardKey.browserBack, platform: 'web');
      await simulateKeyUpEvent(LogicalKeyboardKey.goBack, physicalKey: PhysicalKeyboardKey.browserBack, platform: 'web');
      await _wait(t);
      expect(find.byType(ProfilePicker), findsNothing);
      expect(_tab(t), 'collections', reason: 'the page below did not step back as well');
      expect(sys.leaves, 0);
    });

    testWidgets('the back gesture closes only the picker', (t) async {
      final sys = await openPicker(t);
      await _back(t);
      expect(find.byType(ProfilePicker), findsNothing);
      expect(_tab(t), 'collections');
      expect(sys.leaves, 0);
    });
  }, skip: !isTouch);
}
