// Phone and tablet screens. Run with CONSOLE_TOUCH=1 (tools/goldens.sh does).
import 'package:console_app/platform.dart';
import 'package:flutter/material.dart';

import '../tv_harness.dart';
import 'golden_harness.dart';
import 'screens.dart';

void main() {
  screenTests([
    (name: 'phone', open: (t, {before}) async {
      await touchApp(t, tvNetworks: true, before: before);
      goldenScale(t);
    }),
    // On its side with the camera cutout on the left, then on the right (Android pads only that
    // side), so a full-screen layer kept inside the safe area shows a gap at that edge.
    for (final side in ['left', 'right'])
      (name: 'phone_${side}_cutout', open: (t, {before}) async {
        await touchApp(t, size: const Size(874, 402), padding: EdgeInsets.only(left: side == 'left' ? 62 : 0, right: side == 'right' ? 62 : 0, bottom: 21), tvNetworks: true, before: before);
        goldenScale(t, ratio: 0.75);
      }),
    // An iPad (11-inch).
    (name: 'tablet', open: (t, {before}) async {
      await touchApp(t, size: const Size(834, 1194), padding: const EdgeInsets.only(top: 24, bottom: 20), tvNetworks: true, before: before);
      goldenScale(t, ratio: 0.5);
    }),
  ], skip: !goldensHere || !isTouch);
}
