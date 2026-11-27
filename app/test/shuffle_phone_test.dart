// Shuffle Play on a phone held upright: the poster goes on top and the pick, its buttons
// and the filters get the screen's width (before, a fixed 860 x 540 card left them a
// sliver beside the poster on an iPhone and cut them off on Android). A phone on its side
// gets a smaller poster with the details scrolling; TVs and desktops keep the card.
//
// The layout tests run with CONSOLE_TOUCH=1.
import 'package:console_app/platform.dart';
import 'package:console_app/ui/pages/home_page.dart';
import 'package:console_app/ui/shuffle/shuffle_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'tv_harness.dart';

Future<void> _open(WidgetTester t) async {
  showShuffle(t.element(find.byType(HomePage)));
  for (var i = 0; i < 25; i++) {
    await t.pump(const Duration(milliseconds: 200));
  }
}

void main() {
  group('ShuffleFit', () {
    test('a TV and a desktop keep the 860 x 540 card', () {
      for (final s in [const Size(960, 540), const Size(1280, 720), const Size(1920, 1080)]) {
        final f = ShuffleFit.forScreen(s, EdgeInsets.zero);
        expect(f.stacked, isFalse);
        expect(f.scroll, isFalse);
        expect(f.size, const Size(860, 540));
        expect(f.reel, 450);
      }
    });

    test('a phone upright stacks; on its side it scrolls beside a smaller poster', () {
      final up = ShuffleFit.forScreen(const Size(402, 874), const EdgeInsets.only(top: 62, bottom: 34));
      expect(up.stacked, isTrue);
      expect(up.size.width, lessThan(402));
      final side = ShuffleFit.forScreen(const Size(874, 402), const EdgeInsets.only(left: 62, right: 62, bottom: 21));
      expect(side.stacked, isFalse);
      expect(side.scroll, isTrue);
      expect(side.size.height, lessThan(402));
      expect(side.reel, lessThan(side.size.height));
    });
  });

  group('Shuffle Play on a phone', () {
    testWidgets('upright: the pick and buttons get the full width, below the poster', (t) async {
      await touchApp(t);
      await _open(t);
      expect(t.takeException(), isNull);
      final play = t.getRect(find.text('Play').last);
      final again = t.getRect(find.text('Shuffle Again'));
      expect(play.top, lessThan(874), reason: 'Play shows without scrolling');
      expect(again.top, greaterThan(play.bottom), reason: 'the buttons stack under Play, not squeezed beside the poster');
      expect(find.text('Only things I haven’t finished'), findsOneWidget);
      expect(find.text('Under 2h'), findsOneWidget);
    });

    for (final (name, size, padding, scale) in [
      ('the smallest iPhone with the largest text', const Size(375, 667), const EdgeInsets.only(top: 20), 3.0),
      ('a small Android phone', const Size(360, 740), const EdgeInsets.only(top: 24, bottom: 16), 1.0),
      ('a phone on its side', const Size(874, 402), const EdgeInsets.only(left: 62, right: 62, bottom: 21), 1.0),
      ('a tablet upright', const Size(800, 1280), const EdgeInsets.only(top: 24, bottom: 20), 1.0),
    ]) {
      testWidgets('$name: nothing overflows', (t) async {
        await touchApp(t, size: size, padding: padding, textScale: scale);
        await _open(t);
        expect(t.takeException(), isNull);
        expect(find.text('Shuffle Again'), findsOneWidget);
      });
    }
  }, skip: !isTouch);
}
