import 'package:console_app/ui/player/player_session.dart';
import 'package:flutter_test/flutter_test.dart';

/// Issue #131: Passthrough is turned off for a title when mpv has a sound track but opened no
/// audio output (it gave up on a device that can't take the bitstream).
void main() {
  test('a sound track with no audio output open is a stalled passthrough', () {
    expect(passthroughStalled(currentAo: '', aid: '1'), isTrue);
  });

  test('an open output, or no sound track at all, is not', () {
    expect(passthroughStalled(currentAo: 'wasapi', aid: '1'), isFalse);
    expect(passthroughStalled(currentAo: '', aid: 'no'), isFalse);
    expect(passthroughStalled(currentAo: '', aid: ''), isFalse);
  });

  test("mpv's no-audio-output error is a failed passthrough, other errors aren't (#179)", () {
    expect(passthroughOutputFailed('Could not open/initialize audio device -> no sound.'), isTrue);
    expect(passthroughOutputFailed('Could not open codec.'), isFalse);
  });

  test('a failed Passthrough is remembered per output and codec', () {
    expect(bitstreamKey('auto', 'truehd'), bitstreamKey('auto', 'TrueHD'));
    expect(bitstreamKey('auto', 'truehd'), isNot(bitstreamKey('auto', 'ac3')));
    expect(bitstreamKey('auto', 'truehd'), isNot(bitstreamKey('wasapi/{speakers}', 'truehd')));
  });

  test('the check waits while paused, buffering or seeking, and decides while playing', () {
    expect(passthroughCheckWaits(playing: false, buffering: false, seeking: false), isTrue);
    expect(passthroughCheckWaits(playing: true, buffering: true, seeking: false), isTrue);
    expect(passthroughCheckWaits(playing: true, buffering: false, seeking: true), isTrue);
    expect(passthroughCheckWaits(playing: true, buffering: false, seeking: false), isFalse);
  });
}
