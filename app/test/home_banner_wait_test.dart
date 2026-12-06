import 'dart:async';

import 'package:console_app/state/app_state.dart';
import 'package:console_app/ui/home/spotlight.dart';
import 'package:console_core/console_core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'tv_harness.dart';

/// The fake server, with Continue Watching answering only when [onDeck] completes (an error
/// status when it completes with false), and every title the app asks full metadata for in [asked].
/// No history, so the Top 10 row asks for none.
http.Client slowOnDeck(Future<bool> onDeck, List<String> asked) {
  final inner = fakeServers();
  return MockClient((req) async {
    final p = req.url.path;
    if (p == '/library/onDeck' && !await onDeck) return http.Response('', 500);
    if (p == '/status/sessions/history/all') return http.Response('', 403);
    final m = RegExp(r'^/library/metadata/(\d+)$').firstMatch(p);
    if (m != null) asked.add(m[1]!);
    return inner.get(req.url, headers: req.headers);
  });
}

/// #199: with the Home Banner on Continue Watching, the library (cached, so it answers first on
/// the way back to Home) must not put a title up before Continue Watching has answered.
void main() {
  PlexClient plex(Future<bool> onDeck, List<String> asked) => PlexClient(baseUrl: 'http://plex.test:32400', token: 'tok', clientId: 'c', http: JsonHttp(client: slowOnDeck(onDeck, asked)));

  testWidgets('the banner waits for Continue Watching instead of flashing a library title', (t) async {
    final onDeck = Completer<bool>();
    final asked = <String>[];
    await tvApp(t, settle: 30, before: (s) => s.plex = plex(onDeck.future, asked));
    expect(asked, isEmpty, reason: 'nothing picked while Continue Watching is still loading');

    onDeck.complete(true);
    for (var i = 0; i < 30; i++) {
      await t.pump(const Duration(milliseconds: 200));
    }
    // The fake Continue Watching is episode 1 of Shows 201-208.
    expect(asked, isNotEmpty);
    expect(asked.every((k) => int.parse(k) > 2000000), isTrue, reason: 'only Continue Watching titles in the banner: $asked');
    await t.pumpWidget(const SizedBox());
  });

  for (final mode in ['continue', 'mix']) {
    testWidgets('back on Home ($mode), the banner it had shows straight away and nothing is re-picked', (t) async {
      var onDeck = Completer<bool>()..complete(true);
      final asked = <String>[];
      final client = PlexClient(baseUrl: 'http://plex.test:32400', token: 'tok', clientId: 'c', http: JsonHttp(client: MockClient((req) async => slowOnDeck(onDeck.future, asked).get(req.url, headers: req.headers))));
      void setUp(AppState s) => s
        ..plex = client
        ..settings = s.settings.copyWith(homeBanner: mode);
      await tvApp(t, before: setUp);
      final first = t.widget<Spotlight>(find.byType(Spotlight)).items.map((i) => i.ratingKey).toList();
      expect(first, isNotEmpty);
      await t.pumpWidget(const SizedBox());

      // Home again (as after a library tab) with the same sign-in, Continue Watching slow to answer.
      onDeck = Completer<bool>();
      asked.clear();
      await tvApp(t, settle: 10, before: setUp);
      expect(t.widget<Spotlight>(find.byType(Spotlight)).items.map((i) => i.ratingKey), first);
      expect(asked, isEmpty, reason: 'the banner is kept, not re-picked');
      // Continue Watching answers unchanged: still nothing re-picked.
      onDeck.complete(true);
      for (var i = 0; i < 10; i++) {
        await t.pump(const Duration(milliseconds: 200));
      }
      expect(t.widget<Spotlight>(find.byType(Spotlight)).items.map((i) => i.ratingKey), first);
      expect(asked, isEmpty);
      await t.pumpWidget(const SizedBox());
    });
  }

  testWidgets('when Continue Watching can\'t be read, the banner goes on from the library', (t) async {
    final asked = <String>[];
    await tvApp(t, before: (s) => s.plex = plex(Future.value(false), asked));
    expect(asked, isNotEmpty);
    expect(find.textContaining('Picking something good'), findsNothing);
    await t.pumpWidget(const SizedBox());
  });
}
