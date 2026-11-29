import 'dart:async';

import 'package:console_app/platform.dart';
import 'package:console_app/ui/nav.dart';
import 'package:console_app/ui/common.dart';
import 'package:console_app/ui/pages/home_page.dart';
import 'package:console_app/ui/pages/library_page.dart';
import 'package:console_app/ui/shuffle/shuffle_dialog.dart';
import 'package:console_core/console_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'tv_harness.dart';

/// Where focus is as a page or Shuffle opens on a TV, and right after launch (issue #68).
/// Run with CONSOLE_TV=1 (without it there's no focus on arrival, and these are skipped).
void main() {
  final tv = isTv;
  setUp(() => FocusManager.instance.highlightStrategy = FocusHighlightStrategy.alwaysTraditional);
  tearDown(() => FocusManager.instance.highlightStrategy = FocusHighlightStrategy.automatic);

  /// The in-memory Plex, answering as slowly as a real server: a show's episodes come in
  /// well after the page itself, as on the Shield.
  http.Client slowPlex() {
    final inner = fakeServers();
    return MockClient((req) async {
      final p = req.url.path;
      final slow = p.endsWith('/children') || p.endsWith('/allLeaves');
      await Future<void>.delayed(Duration(milliseconds: slow ? 1200 : 300));
      return inner.get(req.url, headers: req.headers);
    });
  }

  Future<void> settle(WidgetTester t, {int ms = 6000}) async {
    for (var i = 0; i < ms ~/ 100; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> done(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await settle(t, ms: 6000);
  }

  testWidgets('a show opened from a library opens on Resume, not on Back, when its episodes load late', skip: !tv, (t) async {
    await tvApp(t, before: (s) => s.plex = PlexClient(baseUrl: 'http://plex.test:32400', token: 'tok', clientId: 'c', http: JsonHttp(client: slowPlex())));
    ShellNav.of(t.element(find.byType(HomePage))).go(const LibraryDest('2'));
    await settle(t);
    ShellNav.of(t.element(find.byType(LibraryPage))).push(const ItemDest('205'));
    await settle(t);
    expect(focused(), 'Resume S1 · E1');
    await done(t);
  });

  testWidgets('an episode opens on Resume while the server is slow', skip: !tv, (t) async {
    await tvApp(t, before: (s) => s.plex = PlexClient(baseUrl: 'http://plex.test:32400', token: 'tok', clientId: 'c', http: JsonHttp(client: slowPlex())));
    ShellNav.of(t.element(find.byType(HomePage))).push(const ItemDest('2050101'));
    await settle(t);
    expect(focused(), 'Resume');
    await done(t);
  });

  testWidgets('a person opens on their first title, not on Back', skip: !tv, (t) async {
    await tvApp(t);
    ShellNav.of(t.element(find.byType(HomePage))).push(const PersonDest(name: 'Actor 1', plexTagId: 7001));
    await settle(t);
    expect(focused(), isNot('Back'));
    expect(FocusManager.instance.primaryFocus!.context!.findAncestorWidgetOfExactType<PlexPoster>(), isNotNull, reason: focused());
    await done(t);
  });

  testWidgets('Shuffle Play opens on Play, and the first Down stays out of the Close button', skip: !tv, (t) async {
    await tvApp(t);
    // The test font is wider than the TV's, and the filters run 14 px past the card; that's
    // the font, not the focus being looked at here.
    final report = FlutterError.onError;
    FlutterError.onError = (e) => e.exceptionAsString().contains('overflowed') ? null : report?.call(e);
    unawaited(showShuffle(t.element(find.byType(HomePage))));
    await settle(t, ms: 3000);
    expect(focused(), 'Play');
    await press(t, LogicalKeyboardKey.arrowDown);
    expect(focused(), isNot('Close'));
    // Up climbs the options in a straight line, the first of each row under Play.
    await press(t, LogicalKeyboardKey.arrowUp);
    expect(focused(), isNot('Close'));
    Navigator.of(t.element(find.text('Shuffle Again'))).pop();
    await done(t);
    FlutterError.onError = report;
  });

  testWidgets('right after launch a control has focus within the first frames, so the first press moves it', skip: !tv, (t) async {
    await tvApp(t, settle: 0);
    await t.pump(const Duration(milliseconds: 50));
    await t.pump(const Duration(milliseconds: 50));
    final p = FocusManager.instance.primaryFocus;
    expect(p, isNotNull);
    expect(p, isNot(isA<FocusScopeNode>()), reason: 'focus was on the page itself: a press there only gives it focus');
    await settle(t, ms: 2000);
    await done(t);
  });
}
