import 'package:console_app/ui/player/keep_awake.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late List<bool> calls;
  late KeepAwake awake;
  setUp(() {
    calls = [];
    awake = KeepAwake(set: calls.add);
  });

  testWidgets('playing holds the screen on, a long pause lets it sleep', (t) async {
    awake.playing(true);
    expect(calls, [true]);
    awake.playing(false);
    await t.pump(const Duration(minutes: 4));
    expect(awake.on, isTrue, reason: 'a short pause keeps the screen on');
    await t.pump(const Duration(minutes: 1, seconds: 1));
    expect(awake.on, isFalse);
    expect(calls, [true, false]);
  });

  testWidgets('playing again within the grace keeps the one lock', (t) async {
    awake.playing(true);
    awake.playing(false);
    await t.pump(const Duration(minutes: 3));
    awake.playing(true);
    await t.pump(const Duration(minutes: 10));
    expect(calls, [true]);
    expect(awake.on, isTrue);
  });

  testWidgets('release lets go at once and cancels the grace', (t) async {
    awake.playing(true);
    awake.playing(false);
    awake.release();
    expect(calls, [true, false]);
    await t.pump(const Duration(minutes: 10));
    expect(calls, [true, false]);
  });

  testWidgets('a pause before any playing takes no lock', (t) async {
    awake.playing(false);
    await t.pump(const Duration(minutes: 10));
    awake.release();
    expect(calls, isEmpty);
  });
}
