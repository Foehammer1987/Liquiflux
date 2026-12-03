// Issue #143: Plex won't convert a title (Dolby Vision 5) at the quality set, but the device
// can play the file. The player asks first, with the bitrate the original needs.
import 'package:console_app/ui/tv_popups.dart';
import 'package:console_ui/console_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<Future<bool>> open(WidgetTester tester, {int? mbps}) async {
    late BuildContext ctx;
    await tester.pumpWidget(
      MaterialApp(
        theme: ConsoleTheme.dark(glass: false),
        home: Builder(
          builder: (c) {
            ctx = c;
            return const SizedBox.expand();
          },
        ),
      ),
    );
    final result = confirmPlayOriginal(ctx, mbps: mbps);
    await tester.pumpAndSettle();
    return result;
  }

  testWidgets('says the bitrate, and OK on a remote plays (Play is focused first)', (tester) async {
    final result = await open(tester, mbps: 18);
    expect(find.text('Play at Original? It needs about 18 Mbps'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(await result, isTrue);
  });

  testWidgets('Cancel and Return don\'t play', (tester) async {
    var result = await open(tester, mbps: 18);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(await result, isFalse);
    result = await open(tester);
    expect(find.text('Play at Original?'), findsOneWidget, reason: 'no bitrate known: no number');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(await result, isFalse);
  });
}
