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

  test('Player is saved, and a value it does not know reads as mpv', () {
    expect(const PlaybackPrefs().player, 'mpv');
    expect(PlaybackPrefs.fromJson(const PlaybackPrefs().copyWith(player: 'exo').toJson()).player, 'exo');
    expect(PlaybackPrefs.fromJson({'player': 'vlc'}).player, 'mpv');
  });
}
