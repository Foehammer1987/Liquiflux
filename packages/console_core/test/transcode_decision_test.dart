import 'dart:convert';

import 'package:console_core/console_core.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

PlexItem movie() => PlexItem(ratingKey: '42', key: '/library/metadata/42', type: 'movie', title: 'Film');

void main() {
  group('transcodeDecision', () {
    late List<http.Request> seen;
    PlexClient client(Map<String, dynamic> container) {
      seen = [];
      return PlexClient(
        baseUrl: 'https://plex.example:32400',
        token: 'tok',
        clientId: 'c',
        http: JsonHttp(
          client: MockClient((req) async {
            seen.add(req);
            return http.Response(jsonEncode({'MediaContainer': container}), 200, headers: {'content-type': 'application/json'});
          }),
        ),
      );
    }

    test('asks /decision with the same request as start.m3u8, token in the headers only', () async {
      final plex = client({'generalDecisionCode': 1001, 'generalDecisionText': 'Direct play not available; Conversion OK.', 'transcodeDecisionCode': 1001});
      final start = plex.transcodeUrl(movie(), session: 's1', maxBitrateKbps: 3000, resolution: '1280x720');
      final d = await plex.transcodeDecision(start);
      expect(d.refused, isFalse);
      expect(d.generalCode, 1001);
      final r = seen.single;
      expect(r.url.path, '/video/:/transcode/universal/decision');
      expect(r.url.queryParameters['session'], 's1');
      expect(r.url.queryParameters['maxVideoBitrate'], '3000');
      expect(r.url.queryParameters['protocol'], 'hls');
      expect(r.url.queryParameters.containsKey('X-Plex-Token'), isFalse);
      expect(r.headers['X-Plex-Token'], 'tok');
    });

    test('a 2xxx or 3xxx code is a refusal, with the server\'s most specific reason', () async {
      final plex = client({'generalDecisionCode': 2000, 'generalDecisionText': 'Neither direct play nor conversion is available.', 'transcodeDecisionCode': 4005, 'transcodeDecisionText': 'No transcode target for this client.'});
      final d = await plex.transcodeDecision(plex.transcodeUrl(movie(), session: 's2'));
      expect(d.refused, isTrue);
      expect(d.reason, 'No transcode target for this client.');
    });

    test('the stream the server will send: its height, bitrate (#145) and sound codec (#179)', () async {
      final plex = client({
        'generalDecisionCode': 1001,
        'Metadata': [
          {
            'Media': [
              {'height': 404, 'width': 720, 'bitrate': 1786, 'videoResolution': 'sd', 'audioCodec': 'ac3'},
            ],
          },
        ],
      });
      final d = await plex.transcodeDecision(plex.transcodeUrl(movie(), session: 's9'));
      expect(d.height, 404);
      expect(d.bitrateKbps, 1786);
      expect(d.audioCodec, 'ac3');
      final none = await client({'generalDecisionCode': 1001}).transcodeDecision(plex.transcodeUrl(movie(), session: 's10'));
      expect(none.height, isNull);
      expect(none.audioCodec, isNull);
    });

    test('a server without decision codes is not a refusal', () async {
      final plex = client({});
      final d = await plex.transcodeDecision(plex.transcodeUrl(movie(), session: 's3'));
      expect(d.refused, isFalse);
      expect(d.reason, isNotEmpty);
    });

    test('only for a transcode address on this server', () async {
      final plex = client({});
      expect(() => plex.transcodeDecision('https://elsewhere.example/video/:/transcode/universal/start.m3u8'), throwsArgumentError);
      expect(() => plex.transcodeDecision('https://plex.example:32400/library/parts/1/file.mkv'), throwsArgumentError);
      expect(seen, isEmpty);
    });
  });

  group('session and location', () {
    PlexClient plex() => PlexClient(baseUrl: 'https://plex.example:32400', token: 'tok', clientId: 'c');

    test('the transcode names the play, says lan even away from home, and gives the buffer size', () {
      final q = Uri.parse(plex().transcodeUrl(movie(), session: 't1', playback: 'p1', remote: true)).queryParameters;
      expect(q['session'], 't1');
      expect(q['X-Plex-Session-Identifier'], 'p1');
      expect(q['location'], 'lan');
      expect(q['mediaBufferSize'], '${PlexClient.mediaBufferKb}');
      expect(q['autoAdjustQuality'], '0');
      expect(q['hasMDE'], '1');
    });

    test('without a play name the transcode session stands in', () {
      expect(Uri.parse(plex().transcodeUrl(movie(), session: 't2')).queryParameters['X-Plex-Session-Identifier'], 't2');
    });

    test('progress reports carry the play name; a paused transcode is pinged', () async {
      final seen = <http.Request>[];
      final p = PlexClient(
        baseUrl: 'https://plex.example:32400',
        token: 'tok',
        clientId: 'c',
        http: JsonHttp(
          client: MockClient((req) async {
            seen.add(req);
            return http.Response('{}', 200, headers: {'content-type': 'application/json'});
          }),
        ),
      );
      await p.timeline(movie(), state: 'paused', timeMs: 5000, playback: 'p1');
      await p.pingTranscode('t1');
      await p.timeline(movie(), state: 'playing', timeMs: 6000);
      expect(seen[0].url.path, '/:/timeline');
      expect(seen[0].url.queryParameters['X-Plex-Session-Identifier'], 'p1');
      expect(seen[1].url.path, '/video/:/transcode/universal/ping');
      expect(seen[1].url.queryParameters['session'], 't1');
      expect(seen[2].url.queryParameters.containsKey('X-Plex-Session-Identifier'), isFalse);
    });
  });

  group('client profile', () {
    PlexClient on(String platform) => PlexClient(baseUrl: 'https://plex.example:32400', token: 'tok', clientId: 'c', platform: platform);

    test('macOS and Linux ask for the Generic profile and state the HLS target', () {
      for (final p in ['macOS', 'Linux']) {
        final plex = on(p);
        expect(plex.headers['X-Plex-Client-Profile-Name'], 'Generic', reason: p);
        expect(plex.headers['X-Plex-Platform'], p, reason: 'the dashboard still shows the real system');
        final q = Uri.parse(plex.transcodeUrl(movie(), session: 's')).queryParameters;
        expect(q['X-Plex-Client-Profile-Extra'], contains('protocol=hls'), reason: p);
        expect(q['X-Plex-Client-Profile-Extra'], contains('videoCodec=h264'), reason: p);
      }
    });

    test('Windows, Android and iOS keep the server\'s own profile, as before', () {
      for (final p in ['Windows', 'Android', 'iOS']) {
        expect(on(p).headers.containsKey('X-Plex-Client-Profile-Name'), isFalse, reason: p);
      }
      for (final p in ['Windows', 'iOS']) {
        expect(Uri.parse(on(p).transcodeUrl(movie(), session: 's')).queryParameters.containsKey('X-Plex-Client-Profile-Extra'), isFalse, reason: p);
      }
    });

    test('Android states the HLS target, so AC3 and E-AC3 5.1 come through (#144)', () {
      final extra = Uri.parse(on('Android').transcodeUrl(movie(), session: 's')).queryParameters['X-Plex-Client-Profile-Extra'];
      expect(extra, startsWith(PlexClient.hlsProfileExtra));
      expect(extra, contains('audioCodec=eac3,ac3,aac'));
    });

    test('Android asks for E-AC3 no wider than 5.1; mpv elsewhere keeps 7.1 (#149)', () {
      final extra = Uri.parse(on('Android').transcodeUrl(movie(), session: 's')).queryParameters['X-Plex-Client-Profile-Extra'];
      expect(extra, contains('+add-limitation(scope=videoAudioCodec&scopeName=eac3&type=upperBound&name=audio.channels&value=6)'));
      expect(Uri.parse(on('macOS').transcodeUrl(movie(), session: 's')).queryParameters['X-Plex-Client-Profile-Extra'], PlexClient.hlsProfileExtra);
    });

    test('the decision is asked with the same profile', () async {
      final seen = <http.Request>[];
      final plex = PlexClient(
        baseUrl: 'https://plex.example:32400',
        token: 'tok',
        clientId: 'c',
        platform: 'macOS',
        http: JsonHttp(
          client: MockClient((req) async {
            seen.add(req);
            return http.Response(jsonEncode({'MediaContainer': {'generalDecisionCode': 1001}}), 200, headers: {'content-type': 'application/json'});
          }),
        ),
      );
      await plex.transcodeDecision(plex.transcodeUrl(movie(), session: 's'));
      expect(seen.single.headers['X-Plex-Client-Profile-Name'], 'Generic');
      expect(seen.single.url.queryParameters['X-Plex-Client-Profile-Extra'], PlexClient.hlsProfileExtra);
    });
  });
}

