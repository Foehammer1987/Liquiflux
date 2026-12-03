import 'package:console_core/console_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:console_app/services/playback_prefs.dart';
import 'package:console_app/ui/player/app_subtitles.dart';
import 'package:console_app/ui/player/decoders.dart';
import 'package:console_app/ui/player/player_session.dart';

void main() {
  group('Android player on a phone (S25)', () {
    test('Dolby Vision with no base layer under it is told apart from profiles 7 and 8', () {
      PlexStream v(Map<String, dynamic> dv) => PlexStream.fromJson({'streamType': 1, 'codec': 'hevc', ...dv});
      expect(v({'DOVIPresent': true, 'DOVIProfile': 5, 'DOVIBLCompatID': 0}).dolbyVisionOnly, isTrue);
      expect(v({'DOVIPresent': true, 'DOVIProfile': 8, 'DOVIBLCompatID': 1}).dolbyVisionOnly, isFalse);
      expect(v({'DOVIPresent': true, 'DOVIProfile': 7, 'DOVIBLCompatID': 6}).dolbyVisionOnly, isFalse);
      expect(v({}).dolbyVisionOnly, isFalse);
    });

    test('Yellowstone: TrueHD it has no decoder for starts with the AC3 beside it', () {
      final truehd = PlexStream(streamType: 2, id: 1, index: 1, codec: 'truehd', channels: 6, languageCode: 'eng');
      final ac3 = PlexStream(streamType: 2, id: 2, index: 2, codec: 'ac3', channels: 6, languageCode: 'eng');
      expect(PlayerSession.exoAudio([truehd, ac3], [truehd, ac3], truehd, [false, true]), same(ac3));
      expect(PlayerSession.exoAudio([truehd, ac3], [truehd, ac3], truehd, [true, true]), same(truehd));
    });
  });

  group('video output', () {
    test('auto is direct only on a low-memory Android TV', () {
      const p = PlaybackPrefs();
      expect(p.videoOutput, 'auto');
      expect(p.directVideo(android: true, lowMemory: true), isTrue);
      expect(p.directVideo(android: true, lowMemory: false), isFalse);
      expect(p.directVideo(android: false, lowMemory: true), isFalse);
    });

    test('a choice in Settings wins on Android, and nothing changes elsewhere', () {
      expect(const PlaybackPrefs(videoOutput: 'mpv').directVideo(android: true, lowMemory: true), isFalse);
      expect(const PlaybackPrefs(videoOutput: 'direct').directVideo(android: true, lowMemory: false), isTrue);
      expect(const PlaybackPrefs(videoOutput: 'direct').directVideo(android: false, lowMemory: false), isFalse);
    });

    test('is saved, and an unknown value reads as auto', () {
      final p = PlaybackPrefs.fromJson(const PlaybackPrefs(videoOutput: 'direct').toJson());
      expect(p.videoOutput, 'direct');
      expect(PlaybackPrefs.fromJson(const PlaybackPrefs(videoOutput: 'plane').toJson()).videoOutput, 'plane');
      expect(PlaybackPrefs.fromJson({'videoOutput': 'vulkan'}).videoOutput, 'auto');
      expect(PlaybackPrefs.fromJson({'videoOutput': 3}).videoOutput, 'auto');
      // 0.9.6's test of the same idea.
      expect(PlaybackPrefs.fromJson({'videoOutput': 'overlay'}).videoOutput, 'plane');
    });
  });

  group('video plane', () {
    test('auto uses it on a low-memory Android TV only', () {
      const p = PlaybackPrefs();
      expect(p.planeVideo(android: true, lowMemory: true), isTrue);
      expect(p.planeVideo(android: true, lowMemory: false), isFalse);
      expect(p.planeVideo(android: false, lowMemory: true), isFalse);
    });

    test('is also direct output: the app draws subtitles', () {
      const p = PlaybackPrefs(videoOutput: 'plane');
      expect(p.planeVideo(android: true, lowMemory: true), isTrue);
      expect(p.directVideo(android: true, lowMemory: true), isTrue);
    });

    test('runs as direct where the window is opaque, and not when another output is chosen', () {
      const p = PlaybackPrefs(videoOutput: 'plane');
      expect(p.planeVideo(android: true, lowMemory: false), isFalse);
      expect(p.directVideo(android: true, lowMemory: false), isTrue);
      expect(const PlaybackPrefs(videoOutput: 'direct').planeVideo(android: true, lowMemory: true), isFalse);
      expect(const PlaybackPrefs(videoOutput: 'mpv').planeVideo(android: true, lowMemory: true), isFalse);
    });
  });

  group('4K in another app (removed in 0.9.49)', () {
    test('an old saved switch is ignored and not saved again', () {
      final p = PlaybackPrefs.fromJson({'external4kApp': true, 'external4k': true});
      expect(p.toJson().keys.where((k) => k.startsWith('external')), isEmpty);
    });
  });

  group('direct output sends to Plex', () {
    final hevc = PlexStream(streamType: 1, codec: 'hevc');
    final av1 = PlexStream(streamType: 1, codec: 'av1');
    final pgs = PlexStream(streamType: 3, codec: 'pgs');
    final srt = PlexStream(streamType: 3, codec: 'srt');

    test('picture-based subtitles and codecs the decoder lacks', () {
      expect(PlayerSession.directNeedsServer(direct: true, video: hevc, subtitle: pgs), isTrue);
      expect(PlayerSession.directNeedsServer(direct: true, video: av1), isTrue);
    });

    test('not text subtitles, hardware codecs, or the mpv path', () {
      expect(PlayerSession.directNeedsServer(direct: true, video: hevc, subtitle: srt), isFalse);
      expect(PlayerSession.directNeedsServer(direct: true, video: hevc), isFalse);
      expect(PlayerSession.directNeedsServer(direct: true), isFalse);
      expect(PlayerSession.directNeedsServer(direct: false, video: av1, subtitle: pgs), isFalse);
      // An Apple TV's player draws picture-based subtitles itself: no burn-in.
      expect(PlayerSession.directNeedsServer(direct: true, video: hevc, subtitle: pgs, drawsImages: true), isFalse);
      expect(PlayerSession.directNeedsServer(direct: true, video: av1, subtitle: pgs, drawsImages: true), isTrue);
      // An Apple TV decodes VC-1 and HD AV1 itself; 4K AV1 (no hardware decoder) goes to Plex.
      PlexStream v(String codec, int height) => PlexStream(streamType: 1, id: 9, codec: codec, height: height);
      expect(PlayerSession.directNeedsServer(direct: true, video: v('vc1', 1080), appleTv: true), isFalse);
      expect(PlayerSession.directNeedsServer(direct: true, video: v('av1', 1080), appleTv: true), isFalse);
      expect(PlayerSession.directNeedsServer(direct: true, video: v('av1', 2160), appleTv: true), isTrue);
      expect(PlayerSession.directNeedsServer(direct: true, video: v('vc1', 1080)), isTrue);
    });
  });

  group('codecs the platform\'s player can\'t decode go through Plex', () {
    PlexStream a(String codec) => PlexStream(streamType: 2, codec: codec);
    PlexStream v(String codec) => PlexStream(streamType: 1, codec: codec);
    const apple = PlayerDecoders.apple;

    test('Apple: media_kit\'s full libmpv decodes everything, TrueHD and VC-1 included (issue #79)', () {
      expect(PlayerDecoders.forPlatform(apple: true), same(PlayerDecoders.all));
      for (final c in ['truehd', 'TrueHD', 'mlp', 'cook', 'aac', 'eac3', 'dca-ma', 'flac', 'pcm_s24le', 'wmapro']) {
        expect(apple.playsAudio(c), isTrue, reason: c);
      }
      for (final c in ['h264', 'hevc', 'av1', 'vc1', 'mpeg2video', 'vp9', 'wmv3']) {
        expect(apple.playsVideo(c), isTrue, reason: c);
      }
      expect(PlayerSession.decodersNeedServer(apple, audio: a('truehd'), video: v('vc1')), isFalse);
      expect(PlayerSession.decodersNeedServer(apple), isFalse, reason: 'no tracks named');
    });

    test('Windows and Android: our libmpv decodes TrueHD and MLP, not Cook (issues #75, #79)', () {
      const mk = PlayerDecoders.mediaKit;
      expect(PlayerDecoders.forPlatform(apple: false, mediaKit: true), same(mk));
      for (final c in ['truehd', 'TrueHD', 'mlp']) {
        expect(PlayerSession.decodersNeedServer(mk, audio: a(c), video: v('hevc')), isFalse, reason: c);
      }
      expect(PlayerSession.decodersNeedServer(mk, audio: a('cook'), video: v('hevc')), isTrue);
      // DTS, DTS-HD MA and DTS:X (its DTS-HD bed), E-AC3 with Atmos (its 5.1/7.1 bed), FLAC,
      // Opus and every kind of PCM decode there.
      for (final c in ['aac', 'ac3', 'eac3', 'dca', 'dca-ma', 'dts', 'flac', 'alac', 'opus', 'vorbis', 'mp3', 'mp2', 'pcm', 'pcm_s24le', 'pcm_bluray', 'wmapro']) {
        expect(mk.playsAudio(c), isTrue, reason: c);
      }
      // VC-1 is in (FFmpeg builds it for WMV3), so it still plays as it is.
      for (final c in ['h264', 'hevc', 'av1', 'vc1', 'mpeg2video', 'mpeg4', 'vp9', 'wmv3']) {
        expect(mk.playsVideo(c), isTrue, reason: c);
      }
    });

    test('Linux (the system\'s libmpv) decodes everything, as before', () {
      expect(PlayerDecoders.forPlatform(apple: false), same(PlayerDecoders.all));
      for (final c in ['truehd', 'mlp', 'cook', 'dca-ma']) {
        expect(PlayerSession.decodersNeedServer(PlayerDecoders.all, audio: a(c), video: v('vc1')), isFalse, reason: c);
      }
    });

    test('a Samsung TV doesn\'t play DTS or TrueHD itself', () {
      expect(PlayerSession.audioPlaysHere('dca', decoders: PlayerDecoders.all, samsung: true), isFalse);
      expect(PlayerSession.audioPlaysHere('truehd', decoders: PlayerDecoders.all, samsung: true), isFalse);
      expect(PlayerSession.audioPlaysHere('ac3', decoders: PlayerDecoders.all, samsung: true), isTrue);
      expect(PlayerSession.audioPlaysHere('truehd', decoders: PlayerDecoders.mediaKit), isTrue);
      expect(PlayerSession.audioPlaysHere('dca', decoders: PlayerDecoders.mediaKit), isTrue);
    });
  });

  group('app-drawn subtitles', () {
    test('main line only, trimmed, no blank lines', () {
      expect(subtitleText([' Hello \n\n there ', 'secondary']), 'Hello\nthere');
      expect(subtitleText(['', '']), '');
      expect(subtitleText(const []), '');
    });

    test('size and height follow the subtitle settings', () {
      final a = subtitleLook(height: 1000, size: 100, raise: 0, controlsShown: false);
      expect(a.fontSize, closeTo(58, 0.001));
      expect(a.bottom, closeTo(30, 0.001));
      final b = subtitleLook(height: 1000, size: 150, raise: 10, controlsShown: true);
      expect(b.fontSize, closeTo(87, 0.001));
      expect(b.bottom, closeTo(250, 0.001));
    });
  });
}
