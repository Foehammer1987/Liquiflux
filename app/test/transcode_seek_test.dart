import 'package:console_app/services/playback_prefs.dart';
import 'package:console_app/ui/player/player_session.dart';
import 'package:flutter_test/flutter_test.dart';

/// Seeks during a Plex transcode (1.1.3). A Fire TV user's skips went back to the start of
/// the film: the title had been resumed partway in, and a skip to a part the player didn't
/// hold made Plex restart its transcoder counting from the title's start.
void main() {
  const offset = Duration(minutes: 9, seconds: 40);
  const playing = Duration(seconds: 32);
  const buffered = Duration(seconds: 57);
  bool stays(Duration to, {Duration from = offset, Duration at = playing, Duration held = buffered}) =>
      PlayerSession.seekStaysInStream(to: to, offset: from, playing: at, buffered: held);

  group('a transcode that started partway in', () {
    test('a skip ahead into what is already read stays in the stream', () {
      expect(stays(offset + playing), isTrue);
      expect(stays(offset + playing + const Duration(seconds: 10)), isTrue);
      expect(stays(offset + buffered), isTrue);
    });

    test('a skip past what is read starts a new transcode', () {
      // The one that showed 1:26 of the film at "11:06".
      expect(stays(const Duration(minutes: 11, seconds: 6)), isFalse);
      expect(stays(offset + buffered + const Duration(seconds: 1)), isFalse);
      expect(stays(const Duration(hours: 1)), isFalse);
    });

    test('so does any skip back, even inside the stream', () {
      // 10 s back, 4 s into the stream: the player had let go of it, and Plex miscounted.
      expect(stays(offset + const Duration(seconds: 4), at: const Duration(seconds: 14)), isFalse);
      expect(stays(offset + playing - const Duration(seconds: 1)), isFalse);
      expect(stays(offset), isFalse);
      expect(stays(offset - const Duration(seconds: 1)), isFalse);
      expect(stays(Duration.zero), isFalse);
    });
  });

  test('a transcode from the start keeps every seek in the stream', () {
    bool fromStart(Duration to) => stays(to, from: Duration.zero);
    expect(fromStart(Duration.zero), isTrue);
    expect(fromStart(const Duration(seconds: 5)), isTrue);
    expect(fromStart(const Duration(minutes: 30)), isTrue);
    expect(fromStart(const Duration(hours: 1, minutes: 6, seconds: 40)), isTrue);
  });

  // Issue #146: Android Player's clock counts from the title's start in a transcode; mpv's
  // counts from where the transcode began. The clock, the progress sent to Plex (both
  // PlayerSession.position = stream + streamStart) and the seeks all go through streamStart.
  group("where a resumed transcode's clock starts", () {
    const from = Duration(minutes: 20);

    test('Android Player: no offset is added (a resume at 20:00 reads 20:00, not 40:00)', () {
      final start = PlayerSession.streamStartFor(exo: true, offset: from);
      expect(start, Duration.zero);
      expect(from + start, from);
    });

    test('mpv: the stream counts from the resume point, so the offset is added', () {
      final start = PlayerSession.streamStartFor(exo: false, offset: from);
      expect(const Duration(seconds: 4) + start, const Duration(minutes: 20, seconds: 4));
    });

    test('a transcode from the start is the same in both', () {
      expect(PlayerSession.streamStartFor(exo: true, offset: Duration.zero), Duration.zero);
      expect(PlayerSession.streamStartFor(exo: false, offset: Duration.zero), Duration.zero);
    });

    test('Android Player: a skip ahead into what is read stays in the stream; a skip back starts a new one', () {
      // Playing at 20:18 on Exo's own clock, read up to 21:00.
      bool exo(Duration to) {
        final s = PlayerSession.streamStartFor(exo: true, offset: from);
        return PlayerSession.seekStaysInStream(to: to, offset: from, playing: const Duration(minutes: 20, seconds: 18) + s - from, buffered: const Duration(minutes: 21) + s - from);
      }

      expect(exo(const Duration(minutes: 20, seconds: 30)), isTrue);
      expect(exo(const Duration(minutes: 21)), isTrue);
      expect(exo(const Duration(minutes: 25)), isFalse);
      expect(exo(const Duration(minutes: 20, seconds: 15)), isFalse);
    });

    test('mpv: the same seeks give the same answers on its own clock', () {
      bool mpv(Duration to) {
        final s = PlayerSession.streamStartFor(exo: false, offset: from);
        return PlayerSession.seekStaysInStream(to: to, offset: from, playing: const Duration(seconds: 18) + s - from, buffered: const Duration(minutes: 1) + s - from);
      }

      expect(mpv(const Duration(minutes: 20, seconds: 30)), isTrue);
      expect(mpv(const Duration(minutes: 25)), isFalse);
      expect(mpv(const Duration(minutes: 20, seconds: 15)), isFalse);
    });
  });

  // Issue #143: Plex refuses to convert Dolby Vision profile 5 at any set quality.
  test('a refused transcode plays at Original where the device can play the file', () {
    expect(PlayerSession.refusalPlaysOriginal(quality: 4000, directPlay: true), isTrue);
    expect(PlayerSession.refusalPlaysOriginal(quality: 4000, directPlay: false), isFalse, reason: 'the server is needed: the error stays');
    expect(PlayerSession.refusalPlaysOriginal(quality: 0, directPlay: true), isFalse, reason: 'Original refused: nothing left to try');
  });

  test("a drop to Original stays with that title: the next starts at Settings' quality", () {
    // The fallback only sets the session's own quality; the next episode gets a new session.
    expect(PlayerSession.startQuality(const PlaybackPrefs(remoteQuality: 4000), local: false, ratingKey: '2'), 4000);
    expect(PlayerSession.startQuality(const PlaybackPrefs(localQuality: 8000), local: true, ratingKey: '2'), 8000);
  });

  // Issue #145: the badge says what the server sends, not only the step picked.
  test('the delivered stream reads as height and bitrate', () {
    expect(PlayerSession.deliveredLabel(height: 404, kbps: 1786), '404p · 1.8 Mbps');
    expect(PlayerSession.deliveredLabel(height: 720), '720p');
    expect(PlayerSession.deliveredLabel(height: 0, kbps: 0), isNull, reason: 'nothing said: the step shows');
  });
}
