import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// The screen turning off (or locking) on an Android phone or tablet (MainActivity.kt's
/// ACTION_SCREEN_OFF), so the player can pause (Settings > Playback > Touch). Going Home or
/// into picture-in-picture isn't the screen going off and doesn't count.
abstract final class ScreenOff {
  static const _channel = MethodChannel('liquiflux/screen');

  /// Counts the times the screen has gone off; listen to hear the next one.
  static final count = ValueNotifier(0);

  /// Starts hearing about it (once is enough).
  static void listen() {
    // Harmless where nothing sends it (tests, other platforms).
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'off') count.value++;
    });
  }

  /// Calls [pause] each time the screen goes off while [enabled] says so (read then, so a
  /// change in Settings counts at once). Waking calls nothing. Returns the way to stop.
  static VoidCallback watch({required bool Function() enabled, required void Function() pause}) {
    listen();
    void off() {
      if (enabled()) pause();
    }

    count.addListener(off);
    return () => count.removeListener(off);
  }
}
