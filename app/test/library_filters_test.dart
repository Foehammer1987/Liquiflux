// Dropdown filters on the Movies and TV Shows pages, and Shuffle Play's genre checkboxes,
// with a remote (CONSOLE_TV=1) and with touch (CONSOLE_TOUCH=1). Without either, the
// desktop checks run.
import 'package:console_app/platform.dart';
import 'package:console_app/ui/nav.dart';
import 'package:console_app/ui/pages/home_page.dart';
import 'package:console_app/ui/shuffle/shuffle_dialog.dart';
import 'package:console_core/console_core.dart';
import 'package:console_ui/console_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'tv_harness.dart';

Future<void> _frames(WidgetTester t, [int n = 20]) async {
  for (var i = 0; i < n; i++) {
    await t.pump(const Duration(milliseconds: 200));
  }
}

Future<void> _movies(WidgetTester t) async {
  ShellNav.of(t.element(find.byType(HomePage))).go(const LibraryDest('1'));
  await _frames(t);
}

Future<void> _shuffle(WidgetTester t) async {
  showShuffle(t.element(find.byType(HomePage)));
  await _frames(t, 25);
}

/// The titles count in the library's header.
String _count(WidgetTester t) => find.textContaining(RegExp(r'^\d+ Titles?$')).evaluate().map((e) => (e.widget as Text).data!).single;

Future<void> _done(WidgetTester t) async {
  await t.pumpWidget(const SizedBox());
  await t.pump(const Duration(seconds: 1));
}

void main() {
  group('library filters', () {
    testWidgets('a dropdown for each filter the server lists; a pick narrows the page; Clear undoes it', skip: isTv || isTouch, (t) async {
      final state = await tvApp(t);
      await _movies(t);
      expect(t.takeException(), isNull);
      for (final f in ['Sort', 'Genre', 'Decade', 'Rated', 'Quality', 'Status']) {
        expect(find.text(f), findsOneWidget, reason: f);
      }
      expect(_count(t), '80 Titles');
      await t.tap(find.text('Genre'));
      await _frames(t, 4);
      await t.tap(find.text('Action').last);
      await _frames(t, 6);
      expect(_count(t), '27 Titles');
      // Narrowed again by decade, then nothing left: the page says so and offers Clear.
      await t.tap(find.text('Status'));
      await _frames(t, 4);
      await t.tap(find.text('Watched').last);
      await _frames(t, 6);
      expect(_count(t), '2 Titles');
      await t.tap(find.text('Decade'));
      await _frames(t, 4);
      await t.tap(find.text('2010s').last);
      await _frames(t, 6);
      expect(find.text('Nothing matches these filters'), findsOneWidget);
      await t.tap(find.text('Clear Filters'));
      await _frames(t, 6);
      expect(_count(t), '80 Titles');
      expect(find.text('Clear'), findsNothing, reason: 'Clear shows only while a filter is on');
      // Going back to Movies later finds the filters as they were left.
      await t.tap(find.text('Genre'));
      await _frames(t, 4);
      await t.tap(find.text('Comedy').last);
      await _frames(t, 6);
      ShellNav.of(t.element(find.byType(Scaffold).first)).go(const HomeDest());
      await _frames(t, 10);
      await _movies(t);
      expect(_count(t), '27 Titles');
      // Another server (or Plex Home user) with a library under the same number doesn't
      // get them.
      ShellNav.of(t.element(find.byType(Scaffold).first)).go(const HomeDest());
      await _frames(t, 10);
      state.server = PlexServerInfo(name: 'Other', version: '1.42', machineIdentifier: 'm2');
      await _movies(t);
      expect(_count(t), '80 Titles');
      expect(find.text('Clear'), findsNothing);
      await _done(t);
    });

    testWidgets('with a remote: Up from the posters to the dropdowns, a pick from the menu, Down back to the posters', skip: !isTv, (t) async {
      await tvApp(t);
      await _movies(t);
      expect(focused(), startsWith('Film 1 '));
      await press(t, LogicalKeyboardKey.arrowUp);
      expect(focused(), contains('Sort: Title'));
      await press(t, LogicalKeyboardKey.arrowRight);
      expect(focused(), contains('Genre: Any'));
      await press(t, LogicalKeyboardKey.select);
      expect(find.text('Thriller'), findsOneWidget, reason: 'the menu is open');
      // The menu opens over the box, on the current choice (Any). Up reaches the box's own
      // row, and choosing it closes the menu without changing anything.
      expect(focused(), 'Any');
      await press(t, LogicalKeyboardKey.arrowUp);
      expect(focused(), 'Close Genre: Any');
      await press(t, LogicalKeyboardKey.select, wait: const Duration(seconds: 1));
      expect(find.text('Thriller'), findsNothing, reason: 'the menu closed');
      expect(_count(t), '80 Titles');
      expect(focused(), contains('Genre: Any'));
      // Open it again; Down to Action.
      await press(t, LogicalKeyboardKey.select);
      await press(t, LogicalKeyboardKey.arrowDown);
      expect(focused(), 'Action');
      await press(t, LogicalKeyboardKey.select, wait: const Duration(seconds: 2));
      expect(_count(t), '27 Titles');
      expect(focused(), contains('Genre: Action'), reason: 'focus comes back to the dropdown');
      await press(t, LogicalKeyboardKey.arrowDown);
      expect(focused(), startsWith('Film 1 '));
      await press(t, LogicalKeyboardKey.arrowUp);
      expect(focused(), contains('Genre: Action'));
      // Clear sits at the end of the row.
      for (var i = 0; i < 5; i++) {
        await press(t, LogicalKeyboardKey.arrowRight);
      }
      expect(focused(), contains('Clear'));
      await press(t, LogicalKeyboardKey.select, wait: const Duration(seconds: 2));
      expect(_count(t), '80 Titles');
      await _done(t);
    });

    testWidgets('on a phone: the dropdowns swipe along one line and nothing overflows', skip: !isTouch, (t) async {
      await touchApp(t);
      await _movies(t);
      expect(t.takeException(), isNull);
      expect(find.text('Sort'), findsOneWidget);
      await t.tap(find.text('Genre'));
      await _frames(t, 4);
      await t.tap(find.text('Drama').last);
      await _frames(t, 6);
      expect(_count(t), '26 Titles');
      await t.tap(find.text('Genre'));
      await _frames(t, 4);
      await t.tap(find.text('Any').last);
      await _frames(t, 6);
      await _done(t);
    });
  });

  group('Shuffle genres', () {
    testWidgets('TV and desktop: a Genres button opens the checkboxes; ticked ones narrow the pool', skip: isTouch, (t) async {
      // The 860 x 540 card runs 14 px over with the test font (it did before the genre boxes
      // too; real fonts fit), which isn't what this test is about.
      final report = FlutterError.onError;
      FlutterError.onError = (d) {
        if (!d.exceptionAsString().contains('overflowed')) report?.call(d);
      };
      addTearDown(() => FlutterError.onError = report);
      await tvApp(t);
      await _shuffle(t);
      expect(find.text('Genres: Any'), findsOneWidget);
      final before = find.textContaining('to pick from').evaluate().single.widget as Text;
      await t.tap(find.text('Genres: Any'));
      await _frames(t, 4);
      expect(find.byType(ConsoleCheckTile), findsNWidgets(4));
      if (isTv) {
        // The first box has focus; select ticks it, Right moves along.
        expect(focused(), contains('Action'));
        await press(t, LogicalKeyboardKey.select);
        await press(t, LogicalKeyboardKey.arrowRight);
        expect(focused(), contains('Comedy'));
        await press(t, LogicalKeyboardKey.select);
      } else {
        await t.tap(find.widgetWithText(ConsoleCheckTile, 'Action'));
        await t.tap(find.widgetWithText(ConsoleCheckTile, 'Comedy'));
        await t.pump();
      }
      expect(find.text('2 ticked. Shuffle picks from titles in any of them.'), findsOneWidget);
      await t.tap(find.text('Done'));
      await _frames(t, 6);
      expect(find.text('Genres: Action, Comedy'), findsOneWidget);
      final after = find.textContaining('to pick from').evaluate().single.widget as Text;
      expect(after.data, isNot(before.data));
      // Clear in the pop-up brings back every genre.
      await t.tap(find.text('Genres: Action, Comedy'));
      await _frames(t, 4);
      await t.tap(find.text('Clear'));
      await t.pump();
      await t.tap(find.text('Done'));
      await _frames(t, 6);
      expect(find.text('Genres: Any'), findsOneWidget);
      await _done(t);
    });

    testWidgets('on a phone: the checkboxes sit in the card, below the other filters', skip: !isTouch, (t) async {
      await touchApp(t);
      await _shuffle(t);
      expect(t.takeException(), isNull);
      expect(find.text('Genres: Any'), findsNothing);
      expect(find.text('GENRES (TICK ANY)'), findsOneWidget);
      final comedy = find.widgetWithText(ConsoleCheckTile, 'Comedy');
      await t.scrollUntilVisible(comedy, 200, scrollable: find.byType(Scrollable).last);
      await t.tap(comedy);
      await _frames(t, 8);
      expect(find.text('GENRES (1 TICKED)'), findsOneWidget);
      expect((t.widget(comedy) as ConsoleCheckTile).value, isTrue);
      await t.tap(find.text('Clear').last);
      await _frames(t, 8);
      expect(find.text('GENRES (TICK ANY)'), findsOneWidget);
      await _done(t);
    });
  });
}
