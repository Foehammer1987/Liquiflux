import 'package:console_core/console_core.dart';
import 'package:console_app/services/exo_player.dart';
import 'package:console_app/services/playback_prefs.dart';
import 'package:console_app/ui/player/player_session.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a sidecar subtitle file is typed by its first line', () {
    expect(subtitleMime('WEBVTT\n\n00:00.000 --> 00:01.000\nHi'), 'text/vtt');
    expect(subtitleMime('﻿WEBVTT\n'), 'text/vtt');
    expect(subtitleMime('[Script Info]\nTitle: x'), 'text/x-ssa');
    expect(subtitleMime('1\n00:00:01,000 --> 00:00:02,000\nHi'), 'application/x-subrip');
  });

  test('Playback Info names the picture ExoPlayer is showing', () {
    const pq = 'ColorInfo(BT2020, Limited range, ST2084 PQ, false, 10bit Luma, 10bit Chroma)';
    expect(exoPictureLabel({'mime': 'video/dolby-vision', 'codecs': 'dvhe.05.06', 'color': 'ColorInfo(Unset color space, Unset color range, Unset color transfer, false, 10bit Luma, 10bit Chroma)'}), 'Dolby Vision dvhe.05.06 · 10-bit');
    expect(exoPictureLabel({'mime': 'video/hevc', 'color': pq}), 'HDR10 / PQ · 10-bit');
    expect(exoPictureLabel({'mime': 'video/avc', 'color': 'ColorInfo(Unset color space, Limited range, Unset color transfer, false, 8bit Luma, 8bit Chroma)'}), 'SDR · 8-bit');
    expect(exoPictureLabel(const {}), 'SDR');
  });

  test('mpv plays DV5 where there is no Dolby Vision decoder, and styled ASS subtitles', () {
    final dv5 = PlexStream.fromJson({'streamType': 1, 'codec': 'hevc', 'DOVIProfile': 5, 'DOVIBLCompatID': 0});
    final dv8 = PlexStream.fromJson({'streamType': 1, 'codec': 'hevc', 'DOVIProfile': 8, 'DOVIBLCompatID': 1});
    PlexStream sub(String codec) => PlexStream.fromJson({'streamType': 3, 'codec': codec});
    expect(PlayerSession.exoUnfit(video: dv5, dvDecoder: false), isTrue);
    expect(PlayerSession.exoUnfit(video: dv5, dvDecoder: true), isFalse);
    expect(PlayerSession.exoUnfit(video: dv8, dvDecoder: false), isFalse);
    expect(PlayerSession.exoUnfit(video: dv8, subtitle: sub('ass'), dvDecoder: true), isTrue);
    expect(PlayerSession.exoUnfit(video: dv8, subtitle: sub('ssa'), dvDecoder: true), isTrue);
    expect(PlayerSession.exoUnfit(video: dv8, subtitle: sub('srt'), dvDecoder: true), isFalse);
  });

  test('DV5 with no Dolby Vision decoder goes to gpu-next, except on a low-memory TV', () {
    final dv5 = PlexStream.fromJson({'streamType': 1, 'codec': 'hevc', 'DOVIProfile': 5, 'DOVIBLCompatID': 0});
    final dv8 = PlexStream.fromJson({'streamType': 1, 'codec': 'hevc', 'DOVIProfile': 8, 'DOVIBLCompatID': 1});
    expect(PlayerSession.reshapesDv(video: dv5, dvDecoder: false, lowMemory: false), isTrue);
    expect(PlayerSession.reshapesDv(video: dv5, dvDecoder: true, lowMemory: false), isFalse);
    expect(PlayerSession.reshapesDv(video: dv5, dvDecoder: false, lowMemory: true), isFalse);
    expect(PlayerSession.reshapesDv(video: dv8, dvDecoder: false, lowMemory: false), isFalse);
  });

  test('the first 20 s of playing (four 5 s windows) never count as too slow', () {
    expect([for (var w = 1; w <= 6; w++) PlayerSession.countsWindow(w)], [false, false, false, false, true, true]);
  });

  test('a second of dropped frames within 5 s marks the device too slow for it, and that is saved', () {
    expect(PlayerSession.tooSlowToReshape(dropped: 23, fps: 23.976), isFalse);
    expect(PlayerSession.tooSlowToReshape(dropped: 24, fps: 23.976), isTrue);
    expect(PlayerSession.tooSlowToReshape(dropped: 30, fps: 59.94), isFalse);
    expect(PlayerSession.tooSlowToReshape(dropped: 24), isTrue);
    // The Shield shows frames late rather than dropping them: 18 drops but 1.5 s behind.
    expect(PlayerSession.tooSlowToReshape(dropped: 18, fps: 23.976, behind: 1.5), isTrue);
    expect(PlayerSession.tooSlowToReshape(dropped: 18, fps: 23.976, behind: 0.2), isFalse);
    expect(const PlaybackPrefs().dvReshapeSlowHeight, 0);
    expect(PlaybackPrefs.fromJson(const PlaybackPrefs().copyWith(dvReshapeSlowHeight: 1606).toJson()).dvReshapeSlowHeight, 1606);
    // Saved by 1.1.46 (no decoder build recorded): measured again with the new libmpv.
    expect(PlaybackPrefs.fromJson({'dvReshapeSlowHeight': 1606}).dvReshapeSlowHeight, 0);
    // Too slow at 1606 rows: a 4K title goes the hardware way, a 1080p one still gets the colours.
    PlexStream dv5(int h) => PlexStream.fromJson({'streamType': 1, 'codec': 'hevc', 'DOVIProfile': 5, 'DOVIBLCompatID': 0, 'height': h});
    expect(PlayerSession.reshapesDv(video: dv5(1606), dvDecoder: false, lowMemory: false, slowHeight: 1606), isFalse);
    expect(PlayerSession.reshapesDv(video: dv5(2160), dvDecoder: false, lowMemory: false, slowHeight: 1606), isFalse);
    expect(PlayerSession.reshapesDv(video: dv5(1080), dvDecoder: false, lowMemory: false, slowHeight: 1606), isTrue);
  });

  test('Player is saved, and a value it does not know reads as the default, Android Player', () {
    expect(const PlaybackPrefs().player, 'exo');
    expect(PlaybackPrefs.fromJson(const PlaybackPrefs().copyWith(player: 'mpv').toJson()).player, 'mpv');
    expect(PlaybackPrefs.fromJson({'player': 'vlc'}).player, 'exo');
  });
}
