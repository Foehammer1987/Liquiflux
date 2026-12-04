import 'package:console_app/services/gpu_memory.dart';
import 'package:console_ui/console_ui.dart' show ArtMemory;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// Issue #168: on the Shield the title page's pictures stayed blank after the player closed.
void main() {
  testWidgets('artwork given back from a closing player is drawn without a key press', (t) async {
    ArtMemory.releaseCovered.value = true;
    addTearDown(() => ArtMemory.releaseCovered.value = false);
    Widget app({required bool player}) => Directionality(
      textDirection: TextDirection.ltr,
      child: Column(children: [const _Art(), if (player) const _Player()]),
    );
    await t.pumpWidget(app(player: true));
    expect(find.text('blank'), findsOneWidget);
    // The player closes: its dispose runs while the frame is being finished.
    await t.pumpWidget(app(player: false));
    expect(t.binding.hasScheduledFrame, isTrue);
    await t.pump();
    expect(find.text('art'), findsOneWidget);
  });
}

class _Art extends StatelessWidget {
  const _Art();

  @override
  Widget build(BuildContext context) =>
      ValueListenableBuilder<bool>(valueListenable: ArtMemory.releaseCovered, builder: (_, released, _) => Text(released ? 'blank' : 'art'));
}

class _Player extends StatefulWidget {
  const _Player();

  @override
  State<_Player> createState() => _PlayerState();
}

class _PlayerState extends State<_Player> {
  @override
  void dispose() {
    GpuMemory.giveArtBack();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const SizedBox();
}
