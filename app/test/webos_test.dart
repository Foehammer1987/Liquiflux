import 'dart:async';

import 'package:console_app/services/webos_player.dart';
import 'package:console_app/ui/player/player_session.dart';
import 'package:console_core/console_core.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart' as mk;
import 'package:video_player_drm/video_player_platform_interface.dart';

/// LG's player plugin without a TV: records what the app asks of it and plays back the
/// events a TV would send.
class _FakeLg extends VideoPlayerPlatform {
  final calls = <String>[];
  final sources = <DataSource>[];
  final _events = <int, StreamController<VideoEvent>>{};
  int _next = 0;
  Duration position = Duration.zero;
  bool failCreate = false;

  void send(int id, VideoEvent e) => _events[id]!.add(e);

  @override
  Future<void> init() async {}

  @override
  Future<int?> create(DataSource dataSource) async {
    sources.add(dataSource);
    if (failCreate) throw PlatformException(code: 'create', message: 'no pipeline for ${dataSource.uri}');
    final id = _next++;
    // ignore: close_sinks, kept in _events for the test's life
    final c = _events[id] = StreamController<VideoEvent>();
    // A TV answers once the pipeline has loaded the stream.
    scheduleMicrotask(
      () => c.add(
        VideoEvent(
          eventType: VideoEventType.initialized,
          duration: const Duration(minutes: 90),
          size: const Size(3840, 2160),
          audioTracks: [
            {'language': 'eng', 'trackId': 1},
            {'language': 'jpn', 'trackId': 2},
          ],
          subtitleTracks: [
            {'language': 'eng', 'trackId': 3},
          ],
        ),
      ),
    );
    return id;
  }

  @override
  Stream<VideoEvent> videoEventsFor(int playerId) => _events[playerId]!.stream;
  @override
  Future<void> dispose(int playerId) async => calls.add('dispose $playerId');
  @override
  Future<void> play(int playerId) async => calls.add('play');
  @override
  Future<void> pause(int playerId) async => calls.add('pause');
  @override
  Future<void> seekTo(int playerId, Duration position) async {
    this.position = position;
    calls.add('seek ${position.inSeconds}');
  }

  @override
  Future<Duration> getPosition(int playerId) async => position;
  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async => calls.add('speed $speed');
  @override
  // As LG's plugin answers: it has no volume of its own in this release.
  Future<void> setVolume(int playerId, double volume) async => throw PlatformException(code: 'unsupported');
  @override
  Future<void> setLooping(int playerId, bool looping) async {}
  @override
  Future<void> selectTrack(int playerId, String type, int index) async => calls.add('track $type $index');
  @override
  Future<void> setSubtitleEnable(int playerId, bool enable) async => calls.add('subtitles $enable');
  @override
  Widget buildView(int playerId) => const SizedBox.expand();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('LG\'s player behind media_kit\'s API', () {
    late _FakeLg lg;
    late WebOsPlayer player;

    setUp(() {
      lg = _FakeLg();
      VideoPlayerPlatform.instance = lg;
      player = WebOsPlayer();
    });
    tearDown(() => player.dispose());

    Future<void> open({Duration? start, bool play = true}) => player.open(
      mk.Media('https://plex.example/library/parts/1/file.mkv', httpHeaders: const {'X-Plex-Token': 'secret', 'Accept': 'x'}, start: start),
      play: play,
    );

    test('opens with Plex\'s headers in the address, since LG\'s player sends none', () async {
      await open();
      final uri = Uri.parse(lg.sources.single.uri!);
      expect(uri.queryParameters['X-Plex-Token'], 'secret');
      expect(uri.queryParameters.containsKey('Accept'), isFalse);
      expect(lg.sources.single.httpHeaders, isEmpty);
      expect(lg.sources.single.formatHint, isNull);
      expect(lg.calls, containsAllInOrder(['subtitles false', 'play']));
      expect(player.state.duration, const Duration(minutes: 90));
      expect(player.state.width, 3840);
    });

    test('a transcode is opened as HLS, from where the title was left', () async {
      await player.open(mk.Media('https://plex.example/video/:/transcode/universal/start.m3u8?session=a', start: const Duration(seconds: 30)));
      expect(lg.sources.single.formatHint, VideoFormat.hls);
      expect(lg.calls, containsAllInOrder(['seek 30', 'play']));
    });

    test('the file\'s tracks are numbered from 1 in the TV\'s order, as mpv numbers them', () async {
      await open();
      final t = player.state.tracks;
      expect(t.audio.map((a) => a.id), ['auto', 'no', '1', '2']);
      expect(t.audio[3].language, 'jpn');
      expect(t.subtitle.map((s) => s.id), ['auto', 'no', '1']);
      await player.setAudioTrack(mk.AudioTrack('2', null, null));
      await player.setSubtitleTrack(mk.SubtitleTrack('1', null, null));
      expect(lg.calls, containsAllInOrder(['track audio 1', 'track text 0', 'subtitles true']));
      await player.setSubtitleTrack(mk.SubtitleTrack.no());
      expect(lg.calls.last, 'subtitles false');
      // A track that isn't there is left alone.
      lg.calls.clear();
      await player.setAudioTrack(mk.AudioTrack('7', null, null));
      expect(lg.calls, isEmpty);
    });

    test('the end of the title reaches the session', () async {
      await open();
      final done = <bool>[];
      player.stream.completed.listen(done.add);
      lg.send(0, VideoEvent(eventType: VideoEventType.completed));
      await pumpEventQueue();
      expect(done, [true]);
      expect(player.state.playing, isFalse);
    });

    test('a TV that can\'t open the stream says so, and the open still returns', () async {
      final errors = <String>[];
      player.stream.error.listen(errors.add);
      lg.failCreate = true;
      await open();
      await pumpEventQueue();
      expect(errors.single, contains('could not open'));
      // The address (it carries the Plex token) never reaches the message.
      expect(errors.single, isNot(contains('secret')));
      expect(player.state.buffering, isFalse);
    });

    test('volume is the TV\'s own: the plugin is never asked', () async {
      await open();
      await player.setVolume(40);
      expect(player.state.volume, 40);
    });

    test('a newer open replaces an older one, which lets go of its pipeline', () async {
      await open();
      await open();
      expect(lg.calls.where((c) => c.startsWith('dispose')), ['dispose 0']);
      expect(lg.sources, hasLength(2));
    });
  });

  group('what an LG TV leaves to Plex', () {
    PlexStream s(String codec, int type, [Map<String, dynamic> more = const {}]) => PlexStream.fromJson({'id': 1, 'streamType': type, 'codec': codec, ...more});

    test('TrueHD sound; DTS is tried on the TV first', () {
      for (final c in ['truehd', 'mlp']) {
        expect(PlayerSession.directNeedsServer(direct: true, audio: s(c, 2), video: s('hevc', 1), lg: true), isTrue, reason: c);
      }
      for (final c in ['dca', 'eac3', 'ac3', 'aac']) {
        expect(PlayerSession.directNeedsServer(direct: true, audio: s(c, 2), video: s('hevc', 1), lg: true), isFalse, reason: c);
      }
    });

    test('AV1 plays on the TV; VC-1 and picture subtitles go through Plex', () {
      expect(PlayerSession.directNeedsServer(direct: true, video: s('av1', 1), lg: true), isFalse);
      expect(PlayerSession.directNeedsServer(direct: true, video: s('vc1', 1), lg: true), isTrue);
      expect(PlayerSession.directNeedsServer(direct: true, video: s('h264', 1), subtitle: s('pgs', 3), lg: true), isTrue);
    });

    test('Dolby Vision with nothing underneath is repackaged when it is in a Matroska file', () {
      final p5 = s('hevc', 1, {'DOVIPresent': true, 'DOVIProfile': 5, 'DOVIBLCompatID': 0});
      final p8 = s('hevc', 1, {'DOVIPresent': true, 'DOVIProfile': 8, 'DOVIBLCompatID': 1});
      expect(p5.dolbyVisionOnly, isTrue);
      expect(p8.doviProfile, 8);
      expect(p8.dolbyVisionOnly, isFalse);
      expect(PlayerSession.directNeedsServer(direct: true, video: p5, lg: true, container: 'mkv'), isTrue);
      // MP4 is one of the two containers LG's player reads Dolby Vision from.
      expect(PlayerSession.directNeedsServer(direct: true, video: p5, lg: true, container: 'mp4'), isFalse);
      // Profile 8 falls back to its HDR10 picture, so the file plays as it is.
      expect(PlayerSession.directNeedsServer(direct: true, video: p8, lg: true, container: 'mkv'), isFalse);
      // Elsewhere the container doesn't matter.
      expect(PlayerSession.directNeedsServer(direct: true, video: p5, container: 'mkv'), isFalse);
    });
  });
}
