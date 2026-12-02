// Desktop window screens (Windows, Mac). Run without CONSOLE_TV or CONSOLE_TOUCH.
import 'package:console_app/platform.dart';
import 'package:flutter/material.dart';

import '../tv_harness.dart';
import 'golden_harness.dart';
import 'screens.dart';

/// The harness's window resized to [size] logical pixels, drawn at [ratio] (smaller pictures).
OpenApp _window(Size size, double ratio) => (t, {before}) async {
  // No TvCanvas: the desktop app lays out at the window's own size (main.dart).
  await tvApp(t, before: before, canvas: false);
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  goldenScale(t, ratio: ratio);
  await goldenSettle(t, rounds: 2);
};

void main() {
  screenTests([
    (name: 'desktop', open: _window(const Size(1920, 1080), 0.5)),
    // The smallest window the app allows (main.dart's minimumSize).
    (name: 'window', open: _window(const Size(960, 600), 0.75)),
  ], skip: !goldensHere || isTv || isTouch);
}
