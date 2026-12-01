// How the Saga Rated: always one row of bars. On a phone it used to stack into a column and
// spill over Faces of the Saga; a phone scrolls a long series sideways instead. On a TV or
// desktop the bars shrink to fit, since a remote can't scroll a row with nothing to focus.
//
// Run with and without CONSOLE_TOUCH=1.
import 'package:console_app/platform.dart';
import 'package:console_app/ui/nav.dart';
import 'package:console_core/console_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'tv_harness.dart';

Franchise _series(int n) => Franchise(
  name: 'Long Saga Collection',
  overview: 'A long film series.',
  parts: [
    for (var i = 1; i <= n; i++)
      FranchisePart(
        title: 'Saga $i',
        plex: PlexItem(ratingKey: '95$i', key: '/library/metadata/95$i', type: 'movie', title: 'Saga $i', year: 1980 + i, duration: 7200000, thumb: '/t/95$i', audienceRating: 6 + (i % 4) / 2),
      ),
  ],
);

Future<void> _open(WidgetTester t, Franchise f) async {
  ShellNav.of(t.element(find.descendant(of: find.byType(ShellNav), matching: find.byType(Navigator)).first)).go(CollectionDest(f));
  for (var i = 0; i < 15; i++) {
    await t.pump(const Duration(milliseconds: 200));
  }
}

Finder _bar(int i) => find.byWidgetPredicate((w) => w is Tooltip && (w.message ?? '').startsWith('Saga $i: '));

ScrollPosition _row(WidgetTester t) => t.state<ScrollableState>(find.ancestor(of: _bar(1), matching: find.byType(Scrollable)).first).position;

void main() {
  testWidgets('a phone: the bars sit side by side, nothing overflows', (t) async {
    await touchApp(t);
    await _open(t, _series(4));
    expect(t.takeException(), isNull);
    expect(_row(t).axis, Axis.horizontal);
    final first = t.getRect(_bar(1));
    final last = t.getRect(_bar(4));
    expect(last.top, first.top, reason: 'one row, not a column');
    expect(last.left, greaterThan(first.right - 1));
  }, skip: !isTouch);

  testWidgets('a TV: 30 films fit without scrolling', (t) async {
    await tvApp(t);
    await _open(t, _series(30));
    expect(t.takeException(), isNull);
    expect(_row(t).maxScrollExtent, 0);
    expect(t.getRect(_bar(30)).top, t.getRect(_bar(1)).top);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 6));
  }, skip: isTouch);
}
