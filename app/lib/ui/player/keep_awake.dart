import 'dart:async';

import 'package:flutter/foundation.dart';
// media_kit's own counted lock, so the two never undo each other: when a spotlight
// trailer's Video lets go of its lock, a playing video's lock here still holds.
// ignore: implementation_imports
import 'package:media_kit_video/src/utils/wakelock.dart';

/// Keeps the screen (and the TV) awake while a video plays, on every platform.
///
/// media_kit's Video widget does this for itself, but the 2019 Shield and other
/// low-memory Android TVs draw the picture on a plane behind the app, Samsung TVs on
/// the TV's own video plane and the Apple TV in a native view, all with no Video
/// widget: there nothing held the screen on, and the TV went to sleep mid-film.
///
/// After a pause the lock is kept for [grace], so a pause from Watch Together or the
/// end of a sleep-timer fade doesn't send the TV to its screensaver at once; after
/// that the screen may sleep again as usual.
class KeepAwake {
  KeepAwake({this.grace = const Duration(minutes: 5), void Function(bool on)? set}) : _set = set ?? _mediaKit;

  final Duration grace;
  final void Function(bool on) _set;
  Timer? _off;
  bool _on = false;

  bool get on => _on;

  void playing(bool playing) {
    _off?.cancel();
    _off = null;
    if (playing) {
      _apply(true);
    } else if (_on) {
      _off = Timer(grace, () => _apply(false));
    }
  }

  /// The player is gone: let go at once.
  void release() {
    _off?.cancel();
    _off = null;
    _apply(false);
  }

  void _apply(bool on) {
    if (on == _on) return;
    _on = on;
    debugPrint('screen awake: ${on ? 'on' : 'off'}');
    _set(on);
  }

  static void Function(bool) get _mediaKit {
    final lock = Wakelock();
    return (on) => on ? lock.enable() : lock.disable();
  }
}
