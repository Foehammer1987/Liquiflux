import 'dart:convert';
import 'dart:io';

import 'package:console_app/services/scrobbler.dart';
import 'package:console_app/services/settings_store.dart';
import 'package:console_app/state/app_state.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'settings_store_test.dart' show FakeSecrets;

const _machine = 'machine-1';
const _home = 'https://192-168-50-195.abc.plex.direct:32400';
const _away = 'https://203-0-113-7.abc.plex.direct:32400';
const _clear = 'http://203.0.113.7:32400';

/// A TV that signed in at home, now on a phone's hotspot: the home address doesn't answer,
/// the away-from-home one does. [refuse] makes the server turn the token away instead.
/// [homeBroken]: the home address answers /identity but fails (500) everything else.
http.Response Function(http.Request) _hotspot({bool refuse = false, bool atHome = false, bool homeBroken = false, bool clearOnly = false, bool Function()? down, List<String>? asked}) => (r) {
  http.Response json(Object b, [int s = 200]) => http.Response(jsonEncode(b), s, headers: {'content-type': 'application/json'});
  asked?.add('${r.url.origin}${r.url.path}');
  if (r.url.host == 'plex.tv' && r.url.path == '/api/v2/resources') {
    return json([
      {
        'name': 'Basement Box',
        'clientIdentifier': _machine,
        'provides': 'server',
        'accessToken': 'server-tok',
        'connections': [
          {'uri': _home, 'local': true},
          if (clearOnly) {'uri': _clear, 'local': false} else {'uri': _away, 'local': false},
        ],
      },
    ]);
  }
  if (down?.call() ?? false) throw const SocketException('Network is down');
  if (r.url.origin == _home && !atHome) throw const SocketException('No route to host');
  if (homeBroken && r.url.origin == _home && r.url.path != '/identity') return http.Response('Internal Server Error', 500);
  if (r.url.origin == _away || r.url.origin == _home || r.url.origin == 'http://typed.test:32400' || r.url.origin == _clear) {
    if (refuse && r.url.path != '/identity') return json({'error': 'Unauthorized'}, 401);
    return json({
      'MediaContainer': {
        'friendlyName': 'Basement Box',
        'machineIdentifier': _machine,
        'Directory': [
          {'key': '1', 'title': 'Movies', 'type': 'movie'},
        ],
      },
    });
  }
  return http.Response('', 404);
};

void main() {
  late Directory dir;
  late AppState app;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('liquiflux-other-address');
    final secrets = FakeSecrets();
    app = AppState(SettingsStore(secrets: secrets, folder: () async => dir), scrobbler: Scrobbler(secrets: secrets, folder: () async => dir));
    app.settings = const Settings(clientId: 'c', plexUrl: _home, plexToken: 'server-tok', plexAccountToken: 'acct', plexServerName: 'Basement Box', plexMachineId: _machine);
  });
  tearDown(() {
    app.dispose();
    dir.deleteSync(recursive: true);
  });

  Future<void> settle(bool Function() done) async {
    for (var i = 0; i < 200 && !done(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  }

  test('the saved address not answering moves to one that does', () async {
    await http.runWithClient(() async {
      await app.connect();
      await settle(() => app.plexConn == Conn.ok);
      expect(app.plexConn, Conn.ok);
      expect(app.settings.plexUrl, _away);
      expect(app.plex?.baseUrl, _away);
      expect(app.settings.plexToken, 'server-tok', reason: 'the token in use stays (a Home user keeps theirs)');
    }, () => MockClient((r) async => _hotspot()(r)));
  });

  test('a refused token is a sign-in problem: the address stays', () async {
    final asked = <String>[];
    app.settings = app.settings.copyWith(plexUrl: _away);
    await http.runWithClient(() async {
      await app.connect();
      await settle(() => app.plexConn == Conn.failed);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(app.plexConn, Conn.failed);
      expect(app.settings.plexUrl, _away);
      expect(asked.where((u) => u.contains('plex.tv')).length, 1, reason: 'only the launch check; a refused token sends nothing more to plex.tv');
    }, () => MockClient((r) async => _hotspot(refuse: true, asked: asked)(r)));
  });

  test('without the server id nothing is guessed', () async {
    app.settings = app.settings.copyWith(plexMachineId: '');
    await http.runWithClient(() async {
      await app.connect();
      await settle(() => app.plexConn == Conn.failed);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(app.settings.plexUrl, _home);
    }, () => MockClient((r) async => _hotspot()(r)));
  });

  test('back home, the LAN address wins again', () async {
    app.settings = app.settings.copyWith(plexUrl: _away);
    await http.runWithClient(() async {
      await app.connect();
      await settle(() => app.plexConn == Conn.ok);
      expect(app.settings.plexUrl, _home);
    }, () => MockClient((r) async => _hotspot(atHome: true)(r)));
  });

  test('a typed-in address that answers is kept', () async {
    app.settings = app.settings.copyWith(plexUrl: 'http://typed.test:32400');
    await http.runWithClient(() async {
      await app.connect();
      await settle(() => app.plexConn == Conn.ok);
      expect(app.settings.plexUrl, 'http://typed.test:32400');
    }, () => MockClient((r) async => _hotspot(atHome: true)(r)));
  });

  test('at home on the LAN address, plex.tv is not waited on', () async {
    final asked = <String>[];
    await http.runWithClient(() async {
      await app.connect();
      expect(app.plexConn, Conn.ok);
      expect(app.settings.plexUrl, _home);
    }, () => MockClient((r) async {
      if (r.url.host == 'plex.tv') await Future<void>.delayed(const Duration(seconds: 3));
      return _hotspot(atHome: true, asked: asked)(r);
    }));
  });

  test('never switches to a plain-http internet address on its own', () async {
    await http.runWithClient(() async {
      await app.connect();
      await settle(() => app.plexConn == Conn.failed);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(app.settings.plexUrl, _home, reason: 'the token would cross the hotel network in the clear');
      expect(app.plexUnreachable, isTrue);
    }, () => MockClient((r) async => _hotspot(clearOnly: true)(r)));
  });

  test('a server that comes back is picked up without a restart', () async {
    var down = true;
    await http.runWithClient(() async {
      await app.connect();
      await settle(() => app.plexConn == Conn.failed);
      expect(app.plexUnreachable, isTrue);
      down = false;
      app.networkBack();
      await settle(() => app.plexConn == Conn.ok);
      expect(app.plexConn, Conn.ok);
    }, () => MockClient((r) async => _hotspot(atHome: true, down: () => down)(r)));
  });

  test('a saved address that answers /identity but fails the rest moves to one that works', () async {
    await http.runWithClient(() async {
      await app.connect();
      await settle(() => app.plexConn == Conn.ok);
      expect(app.plexConn, Conn.ok);
      expect(app.settings.plexUrl, _away);
      expect(app.plex?.baseUrl, _away);
    }, () => MockClient((r) async => _hotspot(atHome: true, homeBroken: true)(r)));
  });

  test('a refused token is not counted as unreachable', () async {
    app.settings = app.settings.copyWith(plexUrl: _away);
    await http.runWithClient(() async {
      await app.connect();
      await settle(() => app.plexConn == Conn.failed);
      expect(app.plexUnreachable, isFalse);
    }, () => MockClient((r) async => _hotspot(refuse: true)(r)));
  });
}
