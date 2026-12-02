// TV screens (1080p, as a remote sees them). Run with CONSOLE_TV=1 (tools/goldens.sh does).
import 'package:console_app/platform.dart';

import '../tv_harness.dart';
import 'golden_harness.dart';
import 'screens.dart';

void main() {
  screenTests([
    (name: 'tv', open: (t, {before}) async {
      await tvApp(t, before: before);
      goldenScale(t, ratio: 0.75);
    }),
  ], skip: !goldensHere || !isTv);
}
