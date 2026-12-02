// The player's pause screen over a stand-in picture, opened on top of the app the way the
// player page is, so the phone, tablet and TV goldens see the same density and canvas.
import 'package:console_app/services/playback_prefs.dart';
import 'package:console_app/ui/player/pause_screen.dart';
import 'package:console_app/ui/player/player_session.dart';
import 'package:console_app/ui/player/riptide.dart';
import 'package:console_core/console_core.dart';
import 'package:console_ui/console_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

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
