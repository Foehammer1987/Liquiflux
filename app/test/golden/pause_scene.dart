// The player's pause screen over a stand-in picture, opened on top of the app the way the
// player page is, so the phone, tablet and TV goldens see the same density and canvas.
import 'package:console_app/services/playback_prefs.dart';
import 'package:console_app/ui/pages/player_page.dart';
import 'package:console_app/ui/player/pause_screen.dart';
import 'package:console_app/ui/player/player_session.dart';
import 'package:console_app/ui/player/riptide.dart';
import 'package:console_core/console_core.dart';
import 'package:console_ui/console_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';

import '../tv_harness.dart';
import 'golden_harness.dart';

/// A session that never starts mpv: the pause screen only reads the item and the clock.
class _Paused extends PlayerSession {
  _Paused(PlexClient plex, PlexItem item) : super(plex: plex, prefs: const PlaybackPrefs(), local: true, item: item, resume: false, onExit: () {}, onPlay: (_) {}, onPrefs: (_) {});

  @override
  Duration get position => const Duration(minutes: 11);

  @override
  Duration get duration => Duration(milliseconds: item.duration ?? 0);
}

/// A film with a wide clear logo, a long synopsis and a big cast (the worst case on a phone),
/// or an episode with no logo.
PlexItem pauseItem({bool episode = false}) => PlexItem.fromJson({
  ...(episode ? {...movie(3), 'type': 'episode', 'title': 'The One Where Everything Goes Sideways', 'grandparentTitle': 'Show With A Long Name', 'parentIndex': 2, 'index': 7} : movie(1)),
  'summary':
      'Years after the last war, a family that settled on a distant moon is found again by the people who drove them out. '
      'They leave their home for the sea, learn the ways of a reef clan and its creatures, and are drawn into one more fight to protect each other.',
  if (!episode)
    'Image': [
      {'type': 'clearLogo', 'url': '/library/metadata/1/clearLogo/1'},
    ],
});

/// Opens the pause screen for [item] over whatever the app shows.
Future<void> openPause(WidgetTester t, PlexItem item) async {
  final plex = PlexClient(
    baseUrl: 'http://plex.test:32400',
    token: 'tok',
    clientId: 'c',
    http: JsonHttp(client: fakeServers()),
  );
  final riptide = Riptide(plex: plex, server: '')..follow(item);
  final session = _Paused(plex, item);
  const tint = Color(0xFF4797FF);
  final accent = Color.lerp(tint, Colors.white, 0.35)!;
  final nav = t.state<NavigatorState>(find.byType(Navigator).first);
  nav.push(
    PageRouteBuilder<void>(
      pageBuilder: (_, _, _) => Material(
        color: Colors.black,
        child: Stack(
          fit: StackFit.expand,
          children: [
            ArtImage(plex.imageUrl('/library/metadata/1/art/1', width: 1280, height: 720)!, fit: BoxFit.contain),
            PauseScreen(session: session, riptide: riptide, tint: tint, accent: accent),
          ],
        ),
      ),
    ),
  );
  await goldenSettle(t);
}

/// A player with no mpv: opening "plays" at once, an hour and 40 minutes long.
class NoMpv extends PlatformPlayer {
  NoMpv(PlayerConfiguration config) : super(configuration: config) {
    last = this;
  }

  /// The player the page opened last.
  static NoMpv? last;

  void _playing(bool on) {
    state = state.copyWith(playing: on);
    if (!playingController.isClosed) playingController.add(on);
  }

  @override
  Future<void> open(Playable playable, {bool play = true}) async {
    const length = Duration(minutes: 100);
    state = state.copyWith(duration: length, position: const Duration(minutes: 11), width: 1920, height: 800);
    durationController.add(length);
    positionController.add(state.position);
    _playing(play);
  }

  @override
  Future<void> play() async => _playing(true);
  @override
  Future<void> pause() async => _playing(false);
  @override
  Future<void> playOrPause() async => _playing(!state.playing);
  @override
  Future<void> stop() async => _playing(false);
  @override
  Future<void> seek(Duration duration) async {}
  @override
  Future<void> setVolume(double volume) async {}
  @override
  Future<void> setRate(double rate) async {}
  @override
  Future<void> setPitch(double pitch) async {}
  @override
  Future<void> setAudioTrack(AudioTrack track) async {}
  @override
  Future<void> setSubtitleTrack(SubtitleTrack track) async {}
  @override
  Future<void> setVideoTrack(VideoTrack track) async {}
  @override
  Future<void> setAudioDevice(AudioDevice audioDevice) async {}
  @override
  Future<void> setPlaylistMode(PlaylistMode playlistMode) async {}
}

/// Opens the real player page for [item] on [NoMpv], with its controls showing, or (with
/// [paused]) on its pause screen.
Future<void> openPlayer(WidgetTester t, PlexItem item, {bool paused = false}) async {
  PlayerSession.testPlayer = NoMpv.new;
  PlayerSession.now = () => DateTime(2026, 1, 1, 20);
  addTearDown(() {
    PlayerSession.testPlayer = null;
    PlayerSession.now = DateTime.now;
  });
  final nav = t.state<NavigatorState>(find.byType(Navigator).first);
  nav.push(MaterialPageRoute<void>(builder: (_) => PlayerPage(item: item, resume: false, choose: false)));
  await goldenSettle(t);
  if (paused) {
    await t.tap(find.byType(PlayerPage), warnIfMissed: false);
    await goldenSettle(t, rounds: 30);
  }
}
