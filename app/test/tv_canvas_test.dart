import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:console_app/main.dart' show TvCanvas;

void main() {
  // An LG TV: 1920 logical pixels across, wider than the canvas, under a parent (a Stack)
  // that lets its child be smaller than the screen. The canvas must still fill the screen.
  testWidgets('TvCanvas fills a screen wider than the canvas, under a loose parent', (tester) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final key = GlobalKey();
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: MediaQuery(
          data: const MediaQueryData(size: Size(1920, 1080)),
          child: Stack(children: [TvCanvas(child: SizedBox.expand(key: key))]),
        ),
      ),
    );
    final box = tester.renderObject<RenderBox>(find.byKey(key));
    expect(box.size, const Size(1440, 810));
    expect(box.localToGlobal(Offset.zero), Offset.zero);
    expect(box.localToGlobal(const Offset(1440, 810)), const Offset(1920, 1080));
  });

  testWidgets('TvCanvas fills a 960-wide screen (other TVs)', (tester) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final key = GlobalKey();
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: MediaQuery(
          data: const MediaQueryData(size: Size(960, 540), devicePixelRatio: 2),
          child: Stack(children: [TvCanvas(child: SizedBox.expand(key: key))]),
        ),
      ),
    );
    final box = tester.renderObject<RenderBox>(find.byKey(key));
    expect(box.size, const Size(1440, 810));
    expect(box.localToGlobal(const Offset(1440, 810)), const Offset(960, 540));
  });
}
