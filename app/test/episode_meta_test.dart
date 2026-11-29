// The episode list on a phone held upright (issue #67): the length and air date fit on one
// line beside the still. Drawn with the app's real fonts (the golden harness loads them), as
// the test font's square letters are far wider than the real ones.
import 'package:console_app/ui/detail/episode_list.dart';
import 'package:console_core/console_core.dart';
import 'package:console_ui/console_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'golden/golden_harness.dart';

PlexItem _ep(int index) => PlexItem.fromJson({
  'ratingKey': '$index',
  'type': 'episode',
  'title': 'Betrothed and Bewildered',
  'index': index,
  'parentIndex': 3,
  'duration': 1380000,
  'originallyAvailableAt': '2004-09-18',
  'summary': 'The Grand Ruler of Tamaran arrives with news that changes everything for the team.',
});

void main() {
  goldenSetUp();

  // A Galaxy S25 upright: 384 dp, less the page, panel and row padding.
  testWidgets('phone: length and air date on one line, a short date', (t) async {
    await t.pumpWidget(
      MaterialApp(
        theme: ConsoleTheme.dark(),
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 288,
              child: ConsoleDensity(
                compact: true,
                child: SingleChildScrollView(
                  child: EpisodeList(episodes: [_ep(3)], imageUrl: (_) => null, onOpen: (_) {}, onPlay: (_) {}),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    final meta = find.text('23m · Sep 18, 2004');
    expect(meta, findsOneWidget);
    final style = t.widget<Text>(meta).style!;
    expect(t.getSize(meta).height, lessThan(style.fontSize! * (style.height ?? 1.2) * 1.6), reason: 'one line, not two');
    // The synopsis runs under the still, across the row.
    expect(t.getSize(find.textContaining('The Grand Ruler')).width, greaterThan(240));
    await t.pumpWidget(const SizedBox());
    // goldenSetUp's stand-in pictures; Flutter checks it is unset again.
    debugNetworkImageHttpClientProvider = null;
  });
}
