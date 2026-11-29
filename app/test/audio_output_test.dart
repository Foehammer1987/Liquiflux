import 'package:console_app/ui/player/audio_output.dart';
import 'package:flutter_test/flutter_test.dart';

/// Android's audio output for Passthrough (issue #79): AudioTrack for Passthrough, OpenSL ES
/// (media_kit's own) otherwise, and a switch (with mpv's ao-reload) only on a real change.
void main() {
  test('Passthrough picks AudioTrack, off picks OpenSL ES', () {
    expect(AndroidAudioOutput.forPassthrough(true), 'audiotrack');
    expect(AndroidAudioOutput.forPassthrough(false), 'opensles');
  });

  test('a new mpv starts on OpenSL ES: only Passthrough needs a switch', () {
    expect(AndroidAudioOutput.switchTo(passthrough: true), 'audiotrack');
    expect(AndroidAudioOutput.switchTo(passthrough: false), isNull);
  });

  test('switches only when the output changes', () {
    expect(
      AndroidAudioOutput.switchTo(passthrough: true, current: 'audiotrack'),
      isNull,
    );
    expect(
      AndroidAudioOutput.switchTo(passthrough: false, current: 'audiotrack'),
      'opensles',
    );
    expect(
      AndroidAudioOutput.switchTo(passthrough: false, current: 'opensles'),
      isNull,
    );
    expect(
      AndroidAudioOutput.switchTo(passthrough: true, current: 'opensles'),
      'audiotrack',
    );
  });

  test('turning Passthrough on, off and on again switches each time', () {
    String? current;
    final switches = <String>[];
    for (final on in [true, true, false, false, true]) {
      final ao = AndroidAudioOutput.switchTo(passthrough: on, current: current);
      if (ao != null) {
        switches.add(ao);
        current = ao;
      }
    }
    expect(switches, ['audiotrack', 'opensles', 'audiotrack']);
  });
}
