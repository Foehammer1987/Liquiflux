import 'package:console_ui/console_ui.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('ScrollArrows: hover shows the forward arrow, tapping it pages the row', (tester) async {
    late ScrollController scroll;
    await tester.pumpWidget(
      MaterialApp(
        theme: ConsoleTheme.dark(),
        home: Scaffold(
          body: SizedBox(
            height: 100,
            child: ScrollArrows(
              builder: (context, controller) {
                scroll = controller;
                return ListView(controller: controller, scrollDirection: Axis.horizontal, children: [for (var i = 0; i < 20; i++) const SizedBox(width: 200)]);
              },
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.byIcon(LucideIcons.chevronLeft), findsNothing);
    final forward = find.byIcon(LucideIcons.chevronRight);
    expect(forward, findsOneWidget);

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: tester.getCenter(find.byType(ScrollArrows)));
    await tester.pumpAndSettle();
    await tester.tap(forward);
    await tester.pumpAndSettle();
    expect(scroll.offset, greaterThan(0));
    expect(find.byIcon(LucideIcons.chevronLeft), findsOneWidget);
  });
}
