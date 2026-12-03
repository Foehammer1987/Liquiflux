import 'package:console_ui/console_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const orange = Color(0xFFE08A3C), rust = Color(0xFFD9743A), amber = Color(0xFFE0A040), blue = Color(0xFF3C8AE0);

  test('neighbouring ranks get clearly different colours', () {
    // Five posters that are all warm orange, like a row of action films.
    final out = ArtColor.distinct([
      [orange],
      [rust],
      [amber],
      [blue],
      [orange],
      [rust, blue],
    ]);
    for (var i = 1; i < out.length; i++) {
      expect(ArtColor.hueDistance(out[i], out[i - 1]), greaterThanOrEqualTo(60), reason: 'rank ${i + 1} vs $i');
      if (i > 1) expect(ArtColor.hueDistance(out[i], out[i - 2]), greaterThanOrEqualTo(60), reason: 'rank ${i + 1} vs ${i - 1}');
    }
    expect(out.first, orange, reason: 'the first keeps its own artwork colour');
    expect(out[3], blue, reason: 'a colour that already stands apart is kept');
  });

  test('grey artwork still gets a colour', () {
    final out = ArtColor.distinct([const [], const [], const []]);
    expect(out, hasLength(3));
    expect(ArtColor.hueDistance(out[0], out[1]), greaterThanOrEqualTo(60));
  });

  test('palette lists separate colours strongest first', () {
    final px = <int>[
      for (var i = 0; i < 300; i++) ...[220, 60, 40, 255],
      for (var i = 0; i < 100; i++) ...[40, 90, 220, 255],
    ];
    final p = ArtColor.palette(px);
    expect(p, hasLength(2));
    expect(HSLColor.fromColor(p.first).hue, lessThan(30));
    expect(ArtColor.accent(p, p.first), p[1]);
  });

  test('a turned colour sits opposite on the wheel and lift keeps it bright enough to read', () {
    // The TV rail's edge tab is the backdrop colour turned 180 degrees, then lifted.
    final tab = ArtColor.lift(ArtColor.rotate(orange, 180));
    expect(ArtColor.hueDistance(tab, orange), closeTo(180, 1));
    final hsl = HSLColor.fromColor(ArtColor.lift(const Color(0xFF102040)));
    expect(hsl.lightness, inInclusiveRange(0.54, 0.69)); // 0.55-0.68, give or take 8-bit rounding
    expect(hsl.saturation, greaterThanOrEqualTo(0.6));
  });

  testWidgets('ArtTint shows its fallback with no artwork, and a fixed palette at once', (t) async {
    Color? seen;
    Widget tint(String? url) => ArtTint(
      url: url,
      fallback: blue,
      builder: (_, c) {
        seen = c;
        return const SizedBox();
      },
    );
    await t.pumpWidget(tint(null));
    expect(seen, blue);

    ArtColor.fixed = const [amber];
    addTearDown(() => ArtColor.fixed = null);
    await t.pumpWidget(tint('/art/1'));
    await t.pump();
    expect(seen, amber, reason: 'no 600 ms fade under the golden palette');
  });
}
