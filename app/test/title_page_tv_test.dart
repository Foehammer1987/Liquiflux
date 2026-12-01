import 'package:console_app/platform.dart';
import 'package:console_app/ui/nav.dart';
import 'package:console_app/ui/pages/home_page.dart';
import 'package:console_ui/console_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'tv_harness.dart';

/// The Frosted Glass title page on a TV (1.1.37): its banner opens on Play, the ratings are
/// never focused (no links on a TV), Down reaches the rows and Up comes back to Play.
/// Run with CONSOLE_TV=1.
void main() {
  setUp(() => FocusManager.instance.highlightStrategy = FocusHighlightStrategy.alwaysTraditional);
  tearDown(() => FocusManager.instance.highlightStrategy = FocusHighlightStrategy.automatic);

  Future<void> settle(WidgetTester t, {int ms = 4000}) async {
    for (var i = 0; i < ms ~/ 100; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  bool inScore() => FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<ScoreChip>() != null;

  testWidgets('ratings show but take no focus; Down and Up move between Play and the rows', skip: !isTv, (t) async {
    await tvApp(t);
    ShellNav.of(t.element(find.byType(HomePage))).push(const ItemDest('1'));
    await settle(t);
    expect(find.byType(ScoreChip), findsNWidgets(4));
    expect(find.descendant(of: find.byType(ScoreChip), matching: find.byType(Focusable)), findsNothing);
    expect(focused(), 'Play');

    final seen = <String?>[];
    for (var i = 0; i < 3; i++) {
      await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await settle(t, ms: 600);
      expect(inScore(), isFalse);
      seen.add(focused());
    }
    expect(seen.first, contains('Actor 0'), reason: '$seen');

    await t.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await settle(t, ms: 600);
    await t.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await settle(t, ms: 600);
    await t.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await settle(t, ms: 600);
    expect(focused(), 'Play');

    // Up from Play: the Back button, still reachable over the banner.
    await t.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await settle(t, ms: 600);
    expect(inScore(), isFalse);
    expect(focused(), 'Back');

    await t.pumpWidget(const SizedBox());
    await settle(t, ms: 6000);
  });
}
