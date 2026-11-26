import 'dart:convert';

import 'package:console_core/console_core.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

/// Trending's "Popular on" rows on the Samsung build: the services come from Seerr's
/// /watchproviders at runtime (made-up names here), never from a list in the app.
void main() {
  SeerrProvider p(int id, String name, int priority) => SeerrProvider(id: id, name: name, priority: priority);

  test('Seerr lists the region\'s services, with its names and logos', () async {
    late http.Request seen;
    final seerr = SeerrClient(
      baseUrl: 'http://seerr.test/',
      apiKey: 'k',
      http: JsonHttp(
        client: MockClient((req) async {
          seen = req;
          return http.Response(
            jsonEncode([
              {'id': 901, 'name': ' Streamly ', 'logoPath': '/s.png', 'displayPriority': 3},
              {'id': 0, 'name': 'No id'},
              {'id': 902, 'name': ''},
              {'id': 903, 'name': 'No priority'},
              'junk',
            ]),
            200,
            headers: {'content-type': 'application/json'},
          );
        }),
      ),
    );
    final list = await seerr.watchProviders('tv', region: 'gb');
    expect(seen.url.path, '/api/v1/watchproviders/tv');
    expect(seen.url.queryParameters['watchRegion'], 'GB');
    expect([for (final x in list) (x.id, x.name, x.logoPath)], [(901, 'Streamly', '/s.png'), (903, 'No priority', null)]);
    expect(list.first.priority, 3);
    expect(list.last.priority, greaterThan(100), reason: 'no priority goes last');

    await seerr.watchProviders('movie', region: 'not a region');
    expect(seen.url.path, '/api/v1/watchproviders/movies');
    expect(seen.url.queryParameters['watchRegion'], 'US');
  });

  test('a Seerr without the endpoint gives no services', () async {
    final seerr = SeerrClient(baseUrl: 'http://seerr.test', apiKey: 'k', http: JsonHttp(client: MockClient((_) async => http.Response('{}', 404))));
    expect(await seerr.watchProviders('movie'), isEmpty);
  });

  test('rows: most prominent first, merged across films and series, no shops, at most six', () {
    final films = [p(1, 'Alpha', 2), p(2, 'Big Shop', 0), p(3, 'Corner Store', 1), p(4, 'Delta', 5), p(5, 'Echo', 9)];
    final series = [p(4, 'Delta', 1), p(6, 'Foxtrot', 3), p(17, 'Golf', 4), p(18, 'Hotel', 6), p(19, 'India', 7), p(10, 'Rent Shop', 0)];
    final rows = streamingProviders([films, series]);
    // 2 and 10 are rent-or-buy shops by id; "... Store" by name.
    expect([for (final r in rows) r.name], ['Delta', 'Alpha', 'Foxtrot', 'Golf', 'Hotel', 'India']);
    expect(streamingProviders([films, series], count: 2).map((r) => r.id), [4, 1]);
    expect(streamingProviders(const []), isEmpty);
  });
}
