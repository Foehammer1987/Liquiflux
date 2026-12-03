// TV screens (1080p, as a remote sees them). Run with CONSOLE_TV=1 (tools/goldens.sh does).
import 'package:console_app/platform.dart';
import 'package:console_app/ui/home/spotlight.dart';
import 'package:flutter_test/flutter_test.dart';

import '../tv_harness.dart';
import 'golden_harness.dart';
import 'pause_scene.dart';
import 'screens.dart';

void main() {
  final skip = !goldensHere || !isTv;
  // The edge tab takes its colour from the banner's art: hold the banner on its first title.
  setUpAll(() => Spotlight.rotates = false);
  tearDownAll(() => Spotlight.rotates = true);
  screenTests([
    (name: 'tv', open: (t, {before}) async {
      await tvApp(t, before: before);
      goldenScale(t, ratio: 0.75);
    }),
  ], skip: skip);

  testWidgets('pause screen', (t) async {
    await tvApp(t);
    goldenScale(t, ratio: 1.5);
    await openPause(t, pauseItem());
    await expectScreen(t, 'tv_pause');
  }, skip: skip);
}
