import 'package:console_app/services/exo_player.dart';
import 'package:console_app/services/playback_prefs.dart';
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

  test('Player is saved, and a value it does not know reads as the default, Android Player', () {
    expect(const PlaybackPrefs().player, 'exo');
    expect(PlaybackPrefs.fromJson(const PlaybackPrefs().copyWith(player: 'mpv').toJson()).player, 'mpv');
    expect(PlaybackPrefs.fromJson({'player': 'vlc'}).player, 'exo');
  });
}
