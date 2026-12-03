// Pause When the Screen Is Off (issue #139): on unless turned off, kept, the screen-off call
// from MainActivity.kt is heard. The switch in a phone's Settings: phone_settings_test.dart.
import 'package:console_app/services/playback_prefs.dart';
import 'package:console_app/services/screen_off.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('pausing when the screen goes off is on unless turned off, and the choice is kept', () {
    expect(const PlaybackPrefs().pauseScreenOff, isTrue);
    expect(PlaybackPrefs.fromJson(const PlaybackPrefs(pauseScreenOff: false).toJson()).pauseScreenOff, isFalse);
    expect(PlaybackPrefs.fromJson(const {}).pauseScreenOff, isTrue, reason: 'settings saved before 1.1.54');
  });

  testWidgets('each screen-off call from Android is counted', (t) async {
    TestWidgetsFlutterBinding.ensureInitialized();
    ScreenOff.listen();
    final before = ScreenOff.count.value;
    Future<void> send(String method) => t.binding.defaultBinaryMessenger.handlePlatformMessage(
      'liquiflux/screen',
      const StandardMethodCodec().encodeMethodCall(MethodCall(method)),
      (_) {},
    );
    await send('off');
    await send('off');
    await send('on');
    expect(ScreenOff.count.value, before + 2);
  });


  testWidgets('a screen-off pauses playback while the setting is on, and not while it is off', (t) async {
    var on = true, playing = true, pauses = 0;
    final stop = ScreenOff.watch(
      enabled: () => on,
      pause: () {
        pauses++;
        playing = false;
      },
    );
    addTearDown(stop);
    Future<void> send(String method) => t.binding.defaultBinaryMessenger.handlePlatformMessage(
      'liquiflux/screen',
      const StandardMethodCodec().encodeMethodCall(MethodCall(method)),
      (_) {},
    );
    await send('off');
    expect((pauses, playing), (1, false));
    // Waking doesn't start it again.
    await send('on');
    expect((pauses, playing), (1, false));
    // Turned off in Settings: the next screen-off leaves it playing.
    playing = true;
    on = false;
    await send('off');
    expect((pauses, playing), (1, true));
    // Once the player has gone, nothing more.
    stop();
    on = true;
    await send('off');
    expect(pauses, 1);
  });
}
