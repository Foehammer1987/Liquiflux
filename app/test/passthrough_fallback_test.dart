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

  // The same answer goes to mpv and to ExoPlayer, which then decodes (FFmpeg) instead of handing
  // DTS over to mpv.
  test("Passthrough is skipped only when the output says it can't take the bitstream (#179)", () {
    expect(usePassthrough(wanted: true, outputTakes: false), isFalse);
    expect(usePassthrough(wanted: true, outputTakes: true), isTrue);
    expect(usePassthrough(wanted: true, outputTakes: null), isTrue);
    expect(usePassthrough(wanted: false, outputTakes: true), isFalse);
  });

  test('Windows and Android ask the output first; other systems, or no bitstream codec, just try', () {
    expect(outputAsked('windows', 'ac3'), isTrue);
    expect(outputAsked('android', 'dts'), isTrue);
    expect(outputAsked('macos', 'ac3'), isFalse);
    expect(outputAsked('android', null), isFalse);
  });

  test('a transcode asks about the codec the server sends, not the file\'s (TrueHD arrives as AC3)', () {
    expect(bitstreamCodec(transcoding: true, source: 'truehd', sent: 'ac3'), 'ac3');
    expect(bitstreamCodec(transcoding: false, source: 'truehd', sent: 'ac3'), 'truehd');
    // Not knowing what the server sends: the output isn't asked, so Passthrough is still tried.
    expect(iec61937Codec(bitstreamCodec(transcoding: true, source: 'truehd', sent: null)), isNull);
  });

  test("Plex's codec names map to the bitstream the output is asked about", () {
    expect(iec61937Codec('ac3'), 'ac3');
    expect(iec61937Codec('EAC3'), 'eac3');
    expect(iec61937Codec('dca'), 'dts');
    expect(iec61937Codec('truehd'), 'truehd');
    expect(iec61937Codec('aac'), isNull);
    expect(iec61937Codec(null), isNull);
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
