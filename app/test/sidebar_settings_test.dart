// Settings > Appearance > Sidebar Libraries rows: they fit a narrow phone with large text,
// and on a TV the focus stays on a row after its arrow moves it to the top.
import 'package:console_app/platform.dart';
import 'package:console_app/ui/nav.dart';
import 'package:console_ui/console_ui.dart' show ConsoleButton, LucideIcons;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'tv_harness.dart';

Future<void> _wait(WidgetTester t, [int frames = 10]) async {
  for (var i = 0; i < frames; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

ShellNav _nav(WidgetTester t) => ShellNav.of(t.element(find.descendant(of: find.byType(ShellNav), matching: find.byType(Navigator)).first));

Finder _arrow(String label) => find.byWidgetPredicate((w) => w is ConsoleButton && w.label == label);

void main() {
  testWidgets('phone: the library rows fit 320 wide with large text', (t) async {
    await touchApp(t, size: const Size(320, 4000), textScale: 2);
    _nav(t).go(const SettingsDest());
    await _wait(t);
    await t.tap(find.text('Appearance'));
    await _wait(t);
    expect(find.text('Libraries'), findsOneWidget);
    expect(find.byIcon(LucideIcons.gripVertical), findsNWidgets(2));
    expect(t.takeException(), isNull);
  }, skip: !isTouch);

  testWidgets('TV: moving a library to the top keeps the focus on its row, and Down still moves', (t) async {
    await tvApp(t);
    _nav(t).go(const SettingsDest());
    await _wait(t);
    // A TV opens a category when it takes the focus.
    Focus.of(t.element(find.text('Appearance'))).requestFocus();
    await _wait(t);
    final up = _arrow('Move TV Shows up');
    await t.ensureVisible(up);
    Focus.of(t.element(find.descendant(of: up, matching: find.byIcon(LucideIcons.chevronUp)))).requestFocus();
    await _wait(t, 3);
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await _wait(t);
    bool onRow(String key) {
      final ctx = FocusManager.instance.primaryFocus?.context;
      return ctx != null && find.ancestor(of: find.byElementPredicate((e) => e == ctx), matching: find.byKey(ValueKey(key))).evaluate().isNotEmpty;
    }

    expect(onRow('library:2'), isTrue, reason: 'focus stays on the TV Shows row');
    // Down steps through the row's other controls, then on to Movies, now second.
    for (var i = 0; i < 3 && !onRow('library:1'); i++) {
      expect(onRow('library:2'), isTrue);
      await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await _wait(t, 3);
    }
    expect(onRow('library:1'), isTrue, reason: 'Down reaches Movies, now second');
    await t.pumpWidget(const SizedBox());
    await _wait(t, 50);
  }, skip: !isTv);
}
