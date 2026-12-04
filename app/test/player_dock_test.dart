import 'package:console_app/platform.dart';
import 'package:console_app/ui/player/player_dock.dart';
import 'package:console_app/ui/player/player_gestures.dart';
import 'package:console_app/ui/touch.dart' show touchBarHeight;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// The desktop mini player's layer (PlayerDock): the app stays mounted under the player, is
/// hidden while the player fills the window, and is usable again while it sits in a corner.
void main() {
  final dock = PlayerDock.instance;
  const area = Size(1600, 900);

  setUp(() => dock.corner = Alignment.bottomRight);

  /// Where the host puts the mini player: above the bottom bar in the touch layout.
  Rect miniAt(Alignment c) => PlayerDockHost.miniRect(area, c, isTouch ? const EdgeInsets.only(bottom: touchBarHeight) : EdgeInsets.zero);

  Future<int Function()> pumpApp(WidgetTester tester) async {
    tester.view.physicalSize = area;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => PlayerDockHost(child: child!),
        home: Scaffold(
          body: ListView(
            children: [
              TextButton(onPressed: () => taps++, child: const Text('Library')),
              const SizedBox(height: 2000),
            ],
          ),
        ),
      ),
    );
    return () => taps;
  }

  Widget player() => const ColoredBox(key: ValueKey('player'), color: Colors.black, child: SizedBox.expand());

  testWidgets('the player fills the window and hides the app once it has come in', (tester) async {
    await pumpApp(tester);
    expect(dock.active, isFalse);
    var closed = false;
    dock.open((_) => player()).then((_) => closed = true);
    await tester.pump();
    expect(dock.active, isTrue);
    // Still fading in: the app shows under it.
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Library'), findsOneWidget);
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byKey(const ValueKey('player'))), area);
    expect(find.text('Library'), findsNothing, reason: 'offstage under a full-window player');
    expect(find.text('Library', skipOffstage: false), findsOneWidget, reason: 'but still mounted');
    dock.close();
    await tester.pumpAndSettle();
    expect(dock.active, isFalse);
    expect(closed, isTrue);
    expect(find.text('Library'), findsOneWidget);
  });

  testWidgets('minimized, the player sits in a corner and the app takes clicks and scrolls', (tester) async {
    final taps = await pumpApp(tester);
    dock.open((_) => player());
    await tester.pumpAndSettle();
    dock.minimize();
    await tester.pumpAndSettle();
    expect(dock.mini, isTrue);
    final rect = tester.getRect(find.byKey(const ValueKey('player')));
    expect(rect, miniAt(Alignment.bottomRight));
    expect(rect.width / rect.height, closeTo(16 / 9, 0.01));
    await tester.tap(find.text('Library'));
    expect(taps(), 1);
    await tester.drag(find.byType(ListView), const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(tester.state<ScrollableState>(find.byType(Scrollable)).position.pixels, greaterThan(200));
    // The player is still the same one, just smaller.
    expect(dock.active, isTrue);
    dock.expand();
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byKey(const ValueKey('player'))), area);
    dock.close();
    await tester.pumpAndSettle();
  });

  testWidgets('dragging the mini player moves it to the nearest corner', (tester) async {
    await pumpApp(tester);
    dock.open((_) => player());
    await tester.pumpAndSettle();
    dock.minimize();
    await tester.pumpAndSettle();
    await tester.timedDrag(find.byKey(const ValueKey('player')), const Offset(-1000, -500), const Duration(milliseconds: 600));
    await tester.pumpAndSettle();
    expect(dock.corner, Alignment.topLeft);
    expect(tester.getRect(find.byKey(const ValueKey('player'))), miniAt(Alignment.topLeft));
    dock.close();
    await tester.pumpAndSettle();
  });

  testWidgets('a phone\'s mini player: a drag from the middle of the picture moves it, the finger leading', (tester) async {
    await pumpApp(tester);
    var expanded = 0;
    // As on a phone: touch gestures (off in the corner) over the picture's own taps.
    dock.open(
      (_) => PlayerGestures(
        enabled: false,
        position: () => Duration.zero,
        duration: () => const Duration(hours: 1),
        volume: () => 50,
        onVolume: (_) {},
        onSeek: (_) => fail('no seeking in the corner'),
        fill: false,
        onFill: (_) {},
        child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: () => expanded++, onDoubleTap: () {}, child: player()),
      ),
    );
    await tester.pumpAndSettle();
    dock.minimize();
    await tester.pumpAndSettle();
    final start = tester.getRect(find.byKey(const ValueKey('player')));
    final g = await tester.startGesture(start.center);
    for (var i = 0; i < 10; i++) {
      await g.moveBy(const Offset(-100, -50));
      await tester.pump(const Duration(milliseconds: 60));
    }
    // Mid-drag the frame is under the finger, not still in its corner.
    expect(tester.getRect(find.byKey(const ValueKey('player'))).center.dx, lessThan(start.center.dx - 600));
    await g.up();
    await tester.pumpAndSettle();
    expect(dock.corner, Alignment.topLeft);
    expect(tester.getRect(find.byKey(const ValueKey('player'))), miniAt(Alignment.topLeft));
    await tester.tap(find.byKey(const ValueKey('player')));
    await tester.pump(const Duration(milliseconds: 400));
    expect(expanded, 1, reason: 'a tap still goes to the picture');
    dock.close();
    await tester.pumpAndSettle();
  });

  testWidgets('Back closes the full-window player; in its corner it is the app\'s', (tester) async {
    await pumpApp(tester);
    expect(dock.back(), isFalse, reason: 'nothing open');
    dock.open((_) => player());
    await tester.pumpAndSettle();
    dock.minimize();
    await tester.pumpAndSettle();
    expect(dock.back(), isFalse, reason: 'in the corner, Back steps the app back');
    expect(dock.active, isTrue);
    dock.expand();
    await tester.pumpAndSettle();
    expect(dock.back(), isTrue);
    await tester.pumpAndSettle();
    expect(dock.active, isFalse);
    expect(find.text('Library'), findsOneWidget);
  });

  testWidgets('opening another title replaces the one playing, mini or not', (tester) async {
    await pumpApp(tester);
    var firstClosed = false;
    dock.open((_) => player()).then((_) => firstClosed = true);
    await tester.pumpAndSettle();
    dock.minimize();
    await tester.pumpAndSettle();
    dock.open((_) => const ColoredBox(key: ValueKey('second'), color: Colors.black, child: SizedBox.expand()));
    await tester.pumpAndSettle();
    expect(firstClosed, isTrue);
    expect(dock.mini, isFalse, reason: 'a new title opens full window');
    expect(find.byKey(const ValueKey('player')), findsNothing);
    expect(tester.getSize(find.byKey(const ValueKey('second'))), area);
    dock.close();
    await tester.pumpAndSettle();
  });

  // The frame's outline (shadow + hairline) and the app's hole, as painted now.
  ({double shadow, double edge, Rect? hole}) frame(WidgetTester tester) {
    final box = tester.widget<AnimatedContainer>(find.descendant(of: find.byType(PlayerDockHost), matching: find.byType(AnimatedContainer)).first);
    final deco = box.decoration! as BoxDecoration;
    final fore = box.foregroundDecoration! as BoxDecoration;
    // The app's clip (the frame's own rounded clip is a ClipPath too, with another clipper).
    final clip = tester.widget<ClipPath>(find.byWidgetPredicate((w) => w is ClipPath && (w.clipper == null || w.clipper is MiniHole), skipOffstage: false));
    return (shadow: deco.boxShadow!.single.color.a, edge: (fore.border! as Border).top.color.a, hole: (clip.clipper as MiniHole?)?.hole);
  }

  testWidgets('with the picture on a plane behind the app, the app leaves the mini player see-through; closed, nothing is left', (tester) async {
    PlayerDockHost.planeBehind = true;
    addTearDown(() => PlayerDockHost.planeBehind = false);
    await pumpApp(tester);
    dock.open((_) => player());
    await tester.pumpAndSettle();
    expect(frame(tester).hole, isNull, reason: 'full window: the app is offstage');
    dock.minimize();
    await tester.pumpAndSettle();
    final mini = miniAt(Alignment.bottomRight);
    expect(frame(tester).hole, mini);
    expect(frame(tester).edge, greaterThan(0));
    // Closed from the corner (the X, or Back): no hole, no outline over the app.
    dock.close();
    await tester.pumpAndSettle();
    expect(dock.active, isFalse);
    expect(frame(tester), (shadow: 0.0, edge: 0.0, hole: null));
    final appClip = find.byWidgetPredicate((w) => w is ClipPath && (w.clipper == null || w.clipper is MiniHole), skipOffstage: false);
    expect(tester.widget<ClipPath>(appClip).clipBehavior, Clip.none, reason: 'no hole, no clipping');
    // And after a player left full window the usual way.
    dock.open((_) => player());
    await tester.pumpAndSettle();
    dock.close();
    await tester.pumpAndSettle();
    expect(frame(tester), (shadow: 0.0, edge: 0.0, hole: null));
  });

  test("on Android the app leaves a hole where the mini player is, so the picture behind shows", () {
    const hole = Rect.fromLTWH(600, 300, 320, 180);
    final path = const MiniHole(hole, 14).getClip(const Size(1000, 500));
    expect(path.contains(const Offset(760, 390)), isFalse); // the middle of the mini player
    expect(path.contains(const Offset(601, 301)), isTrue); // its rounded corner
    expect(path.contains(const Offset(100, 100)), isTrue); // the app
    expect(path.contains(const Offset(950, 490)), isTrue);
  });

  test('the nearest corner follows where it is dropped and which way it is thrown', () {
    final mini = PlayerDockHost.miniSize(area);
    expect(PlayerDockHost.nearestCorner(area, const Offset(100, 100) & mini, Offset.zero), Alignment.topLeft);
    expect(PlayerDockHost.nearestCorner(area, const Offset(1100, 600) & mini, Offset.zero), Alignment.bottomRight);
    // Dropped just left of the middle but flung right.
    expect(PlayerDockHost.nearestCorner(area, Rect.fromCenter(center: const Offset(780, 700), width: mini.width, height: mini.height), const Offset(2000, 0)), Alignment.bottomRight);
  });

  test('the mini player keeps a sensible size in small and large windows', () {
    expect(PlayerDockHost.miniSize(const Size(800, 600)).width, 300);
    expect(PlayerDockHost.miniSize(const Size(3840, 2160)).width, 480);
  });

  test('on a phone or tablet, upright or on its side, the mini player fits inside the screen in every corner', () {
    for (final phone in const [Size(360, 780), Size(412, 915), Size(915, 412), Size(780, 360), Size(800, 1280), Size(1280, 800)]) {
      for (final c in const [Alignment.topLeft, Alignment.topRight, Alignment.bottomLeft, Alignment.bottomRight]) {
        final r = PlayerDockHost.miniRect(phone, c);
        expect(Offset.zero & phone, isA<Rect>().having((s) => s.contains(r.topLeft) && s.contains(r.bottomRight - const Offset(1, 1)), 'contains $c on $phone', isTrue));
        // Most of a phone's width; on a tablet the same 300 points (it scales with the density).
        expect(r.width, greaterThanOrEqualTo(phone.shortestSide < 600 ? phone.shortestSide * 0.6 : 300));
      }
    }
  });

  test('the mini player keeps clear of the system bars and the bottom bar (#158: 3-button navigation)', () {
    // Upright: the nav buttons and the app's bottom bar below; on its side the nav bar is on the right.
    for (final (phone, clear) in const [(Size(384, 832), EdgeInsets.only(top: 40, bottom: 48 + 58)), (Size(832, 384), EdgeInsets.only(top: 24, right: 48, bottom: 58))]) {
      final inside = Rect.fromLTRB(clear.left, clear.top, phone.width - clear.right, phone.height - clear.bottom);
      for (final c in const [Alignment.topLeft, Alignment.topRight, Alignment.bottomLeft, Alignment.bottomRight]) {
        final r = PlayerDockHost.miniRect(phone, c, clear);
        expect(inside.contains(r.topLeft) && inside.contains(r.bottomRight - const Offset(1, 1)), isTrue, reason: '$c on $phone: $r');
      }
    }
  });

  testWidgets('touch: with the keyboard up (the bottom bar hidden behind it) the mini player sits above the keyboard', (tester) async {
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    addTearDown(tester.view.resetViewInsets);
    await pumpApp(tester);
    dock.open((_) => player());
    await tester.pumpAndSettle();
    dock.minimize();
    await tester.pumpAndSettle();
    expect(tester.getRect(find.byKey(const ValueKey('player'))).bottom, area.height - 300 - PlayerDockHost.margin);
    dock.close();
    await tester.pumpAndSettle();
  }, skip: !isTouch);

  testWidgets("the host puts the mini player inside the screen's system bars", (tester) async {
    tester.view.padding = const FakeViewPadding(right: 48, bottom: 30);
    addTearDown(tester.view.resetPadding);
    await pumpApp(tester);
    dock.open((_) => player());
    await tester.pumpAndSettle();
    dock.minimize();
    await tester.pumpAndSettle();
    final r = tester.getRect(find.byKey(const ValueKey('player')));
    expect(r.right, lessThanOrEqualTo(area.width - 48 - PlayerDockHost.margin));
    expect(r.bottom, lessThanOrEqualTo(area.height - 30 - PlayerDockHost.margin));
    dock.close();
    await tester.pumpAndSettle();
  });
}
