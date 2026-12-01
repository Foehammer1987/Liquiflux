import 'dart:convert';

import 'package:console_app/state/app_state.dart';
import 'package:console_app/ui/pages/home_page.dart';
import 'package:console_core/console_core.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'tv_harness.dart';

/// A Plex server with libraries and nothing in them.
http.Client emptyServer() => MockClient((req) async {
  final p = req.url.path;
  final dirs = p == '/library/sections'
      ? [
          {'key': '1', 'title': 'Movies', 'type': 'movie'},
        ]
      : const <Map<String, dynamic>>[];
  return http.Response(
    jsonEncode({
      'MediaContainer': {'size': 0, 'totalSize': 0, 'friendlyName': 'Homeserver', 'machineIdentifier': 'm', 'Metadata': const [], 'Directory': dirs},
    }),
    200,
    headers: {'content-type': 'application/json'},
  );
});

/// Home on an empty library says so, instead of "Picking something good…" for ever.
void main() {
  testWidgets('an empty library shows an empty state, not endless loading', (t) async {
    await tvApp(
      t,
      before: (s) => s
        ..plex = PlexClient(baseUrl: 'http://plex.test:32400', token: 'tok', clientId: 'c', http: JsonHttp(client: emptyServer()))
        ..sections = [PlexSection(key: '1', title: 'Movies', type: 'movie')],
    );
    expect(find.textContaining('Picking something good'), findsNothing);
    expect(find.textContaining('Nothing to show yet'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('a library with titles still gets its spotlight', (t) async {
    await tvApp(t);
    expect(find.textContaining('Nothing to show yet'), findsNothing);
    expect(find.textContaining('Picking something good'), findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('a Plex server that can\'t be reached says so, not endless loading', (t) async {
    await tvApp(
      t,
      before: (s) => s
        ..plex = PlexClient(baseUrl: 'http://plex.test:32400', token: 'tok', clientId: 'c', http: JsonHttp(client: emptyServer()))
        ..settings = s.settings.copyWith(plexServerName: 'Basement Box')
        ..plexConn = Conn.failed
        ..plexUnreachable = true,
    );
    expect(find.textContaining('Picking something good'), findsNothing);
    expect(find.textContaining('Can’t reach Basement Box'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  test('the unreachable note names the signed-in server, or a plain stand-in', () {
    expect(unreachableNote('Basement Box'), startsWith('Can’t reach Basement Box from this network.'));
    expect(unreachableNote('  '), startsWith('Can’t reach your Plex server from this network.'));
  });

  testWidgets('with nothing on Home to focus, Left still opens the rail (Settings stays in reach)', (t) async {
    await tvApp(
      t,
      before: (s) => s
        ..plex = PlexClient(baseUrl: 'http://plex.test:32400', token: 'tok', clientId: 'c', http: JsonHttp(client: emptyServer()))
        ..plexConn = Conn.failed
        ..plexUnreachable = true,
    );
    expect(find.textContaining('Can’t reach'), findsOneWidget);
    await press(t, LogicalKeyboardKey.arrowLeft);
    expect(focused(), isNot('none'));
    expect(focused(), isNot(startsWith('FocusScopeNode')));
    // Down the rail to Settings, and in.
    for (var i = 0; i < 20 && !focused().toLowerCase().contains('settings'); i++) {
      await press(t, LogicalKeyboardKey.arrowDown);
    }
    expect(focused(), 'rail:settings');
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('a refused sign-in says so, not "can\'t reach"', (t) async {
    await tvApp(
      t,
      before: (s) => s
        ..plex = PlexClient(baseUrl: 'http://plex.test:32400', token: 'tok', clientId: 'c', http: JsonHttp(client: emptyServer()))
        ..settings = s.settings.copyWith(plexServerName: 'Basement')
        ..plexConn = Conn.failed
        ..plexUnreachable = false,
    );
    expect(find.textContaining('Can’t reach'), findsNothing);
    expect(find.textContaining('Basement didn’t accept the sign-in'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });
}
