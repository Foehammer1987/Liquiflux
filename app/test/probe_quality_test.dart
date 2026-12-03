import 'package:console_app/ui/player/player_session.dart';
import 'package:flutter_test/flutter_test.dart';

/// The probe's quality=KBPS (1.1.54): Settings' steps only, and only for the probe's title.
void main() {
  test('0 is Original and is kept; a step is kept', () {
    expect(PlayerSession.probeQuality('0', playing: true), 0);
    expect(PlayerSession.probeQuality('2000', playing: true), 2000);
    expect(PlayerSession.probeQuality('40000', playing: true), 40000);
  });

  test('anything else is ignored, so Settings apply', () {
    expect(PlayerSession.probeQuality('3500', playing: true), isNull);
    expect(PlayerSession.probeQuality('fast', playing: true), isNull);
    expect(PlayerSession.probeQuality(null, playing: true), isNull);
  });

  test('a title not started by the probe keeps Settings', () {
    expect(PlayerSession.probeQuality('2000', playing: false), isNull);
  });
}
