// Phone layouts that were cramped on a Galaxy S25 (issue #67): the episode list held upright,
// a title page, Home with the keyboard up and Shuffle Play on its side.
//
// Run with CONSOLE_TOUCH=1 for the touch layout.
import 'package:console_app/platform.dart';
import 'package:console_app/ui/detail/episode_list.dart';
import 'package:console_app/ui/home/spotlight.dart';
import 'package:console_app/ui/nav.dart';
import 'package:console_app/ui/touch.dart';
import 'package:console_core/console_core.dart';
import 'package:console_ui/console_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'tv_harness.dart';

const _upright = Size(384, 832);
const _uprightPad = EdgeInsets.only(top: 36, bottom: 24);
const _sideways = Size(832, 384);
const _sidewaysPad = EdgeInsets.only(left: 36, bottom: 24);

Future<void> _open(WidgetTester t, Dest d) async {
  final nav = ShellNav.of(t.element(find.descendant(of: find.byType(ShellNav), matching: find.byType(Navigator)).first));
  nav.go(d);
  for (var i = 0; i < 15; i++) {
    await t.pump(const Duration(milliseconds: 200));
  }
}

void main() {
  testWidgets('upright: a title page that fails to load keeps Retry below the search strip', (t) async {
    // Frosted Glass title pages run to the top edge, under their banner; the error note must not.
    final broken = MockClient((req) async => req.url.path.startsWith('/library/metadata/') ? http.Response('', 500) : fakeServers().get(req.url));
    await touchApp(t, size: _upright, padding: _uprightPad, before: (s) => s.plex = PlexClient(baseUrl: 'http://plex.test:32400', token: 'tok', clientId: 'c', http: JsonHttp(client: broken)));
    await _open(t, const ItemDest('1'));
    final retry = find.text('Retry');
    expect(retry, findsOneWidget);
    final search = t.getRect(find.byType(TextField).first);
    expect(t.getRect(retry).top, greaterThan(search.bottom));
  }, skip: !isTouch);

  testWidgets('upright: episode titles get most of the width beside a smaller still', (t) async {
    await touchApp(t, size: _upright, padding: _uprightPad);
    await _open(t, const ItemDest('201'));
    expect(t.takeException(), isNull);
    await t.ensureVisible(find.byType(EpisodeList));
    await t.pump(const Duration(milliseconds: 300));
    final title = t.getRect(find.textContaining('1. ').first);
    expect(title.width, greaterThan(120), reason: 'the title is not squeezed to a few letters');
    // The synopsis runs under the still at the list's full width.
    final summary = t.getRect(find.textContaining('A film about 2010101').first);
    expect(summary.left, lessThan(title.left - 100));
  }, skip: !isTouch);

  testWidgets('on its side: Play shows above the bottom bar without scrolling', (t) async {
    await touchApp(t, size: _sideways, padding: _sidewaysPad);
    for (final d in const [ItemDest('1'), ItemDest('201')]) {
      await _open(t, d);
      expect(t.takeException(), isNull);
      final bar = t.getRect(find.byType(TouchBar));
      final play = t.getRect(find.byWidgetPredicate((w) => w is Text && (w.data == 'Play' || (w.data ?? '').startsWith('Resume'))).first);
      // With room to spare for a title on two lines or a second row of buttons.
      expect(play.bottom, lessThan(bar.top - 48), reason: '$d');
    }
  }, skip: !isTouch);

  testWidgets('on its side: the keyboard covers Home instead of squashing the spotlight', (t) async {
    await touchApp(t, size: _sideways, padding: _sidewaysPad);
    final before = t.getSize(find.byType(Spotlight)).height;
    t.view.viewInsets = const FakeViewPadding(bottom: 190 * 3);
    for (var i = 0; i < 5; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    expect(t.takeException(), isNull);
    expect(t.getSize(find.byType(Spotlight)).height, before);
  }, skip: !isTouch);

  testWidgets('upright: the chosen season is scrolled into view on a narrow phone', (t) async {
    await touchApp(t, size: const Size(280, 640), padding: _uprightPad);
    await _open(t, const ItemDest('201'));
    await t.ensureVisible(find.byType(EpisodeList));
    await t.pump(const Duration(milliseconds: 300));
    final picker = t.widget<ConsoleSegmented<String>>(find.byType(ConsoleSegmented<String>));
    final strip = find.ancestor(of: find.byType(ConsoleSegmented<String>), matching: find.byType(SingleChildScrollView)).first;
    final scroll = t.widget<SingleChildScrollView>(strip).controller!;
    expect(scroll.position.maxScrollExtent, greaterThan(0), reason: 'the seasons are wider than the screen');
    picker.pick(picker.options.length - 1);
    for (var i = 0; i < 10; i++) {
      await t.pump(const Duration(milliseconds: 200));
    }
    expect(t.takeException(), isNull);
    final last = t.getRect(find.text(picker.options.last.$2).last);
    expect(last.right, lessThanOrEqualTo(280));
    expect(last.left, greaterThanOrEqualTo(0));
  }, skip: !isTouch);
}
