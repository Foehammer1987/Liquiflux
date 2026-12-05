// Picking another season keeps the page where it is (#198): the old episodes stay up while
// the new ones load, so the page never shrinks under you and jumps back to the top.
//
// Runs as a desktop by default; CONSOLE_TOUCH=1 for a phone (picker above the list),
// CONSOLE_TV=1 for a TV (focus stays on the season you picked).
import 'dart:async';

import 'package:console_app/platform.dart';
import 'package:console_app/state/app_state.dart';
import 'package:console_app/ui/detail/episode_list.dart';
import 'package:console_app/ui/nav.dart';
import 'package:console_core/console_core.dart';
import 'package:console_ui/console_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'tv_harness.dart';

void main() {
  testWidgets('another season loads in place, without a jump to the top', (t) => _pick(t));

  testWidgets('a season that fails to load shows the error, not the last season', (t) => _pick(t, fail: true));
}

/// Picks Season 2 of a show, scrolled down to its episodes. [fail]: Plex answers 500 for it.
Future<void> _pick(WidgetTester t, {bool fail = false}) async {
  final season2 = Completer<void>();
  // Season 2's episodes wait until the test lets them through. No related titles and no
  // Seerr: the episodes are the end of the page, as in many libraries.
  final slow = MockClient((req) async {
    if (req.url.path == '/library/metadata/20102/children') {
      await season2.future;
      if (fail) return http.Response('', 500);
    }
    if (req.url.path.endsWith('/related')) return fakeServers().get(req.url.replace(path: '/nothing'));
    return fakeServers().get(req.url);
  });
  void plex(AppState s) => s
    ..plex = PlexClient(
      baseUrl: 'http://plex.test:32400',
      token: 'tok',
      clientId: 'c',
      http: JsonHttp(client: slow),
    )
    ..seerrConn = Conn.off;
  isTouch ? await touchApp(t, before: plex) : await tvApp(t, before: plex);
  final nav = ShellNav.of(t.element(find.descendant(of: find.byType(ShellNav), matching: find.byType(Navigator)).first));
  nav.go(const ItemDest('201'));
  for (var i = 0; i < 20; i++) {
    await t.pump(const Duration(milliseconds: 200));
  }

  final pick = find.text('Season 2');
  await t.ensureVisible(find.byType(EpisodeList));
  await t.pump(const Duration(milliseconds: 300));
  await t.ensureVisible(pick);
  final page = Scrollable.of(t.element(find.byType(EpisodeList))).position;
  // Off the top edge, where the floating top bar sits over it.
  page.jumpTo(page.pixels - 200);
  await t.pump(const Duration(milliseconds: 300));
  if (isTv) {
    // Walk focus onto Season 2 and pick it with Enter, as a remote does.
    for (var i = 0; i < 40 && focused() != 'Season 2'; i++) {
      await t.sendKeyEvent(focused().startsWith('Season') ? LogicalKeyboardKey.arrowRight : LogicalKeyboardKey.arrowDown);
      await t.pump(const Duration(milliseconds: 300));
    }
    expect(focused(), 'Season 2');
    // The page eases over to the focused season.
    for (var i = 0; i < 10; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
  }
  final before = page.pixels;
  expect(before, greaterThan(0), reason: 'the episodes are below the banner');
  if (isTv) {
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
  } else {
    await t.tap(pick);
  }
  for (var i = 0; i < 5; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
  // Loading: season 1's episodes still showing, the page where it was.
  expect(find.byType(LoadingNote), findsNothing);
  expect(find.byType(EpisodeList), findsOneWidget);
  expect(page.pixels, before);

  season2.complete();
  for (var i = 0; i < 10; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
  if (fail) {
    expect(find.byType(ErrorNote), findsOneWidget);
    expect(find.byType(EpisodeList), findsNothing, reason: "season 1's episodes would play under Season 2");
  } else {
    expect(find.textContaining('A film about 2010201', findRichText: true), findsWidgets);
    expect(page.pixels, before);
  }
  if (isTv) expect(focused(), 'Season 2');

  await t.pumpWidget(const SizedBox());
  for (var i = 0; i < 60; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
}
