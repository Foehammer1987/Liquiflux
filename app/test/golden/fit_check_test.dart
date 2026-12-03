// The goldens' fit check (clippedText) finds cut-off text and leaves ellipsized text alone.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'golden_harness.dart';

Widget _box(Widget child) => MaterialApp(
  home: Center(child: SizedBox(width: 60, height: 20, child: DefaultTextStyle(style: const TextStyle(fontSize: 10), child: child))),
);

void main() {
  testWidgets('text clipped without an ellipsis is reported', (t) async {
    await t.pumpWidget(_box(const Text('A title far too long for its box', maxLines: 1, softWrap: false, overflow: TextOverflow.clip)));
    expect(clippedText(t), ['text cut off: "A title far too long for its box"']);
  });

  testWidgets('wrapped text taller than its box is reported', (t) async {
    await t.pumpWidget(_box(const Text('Two lines of text here at least', overflow: TextOverflow.clip)));
    expect(clippedText(t), hasLength(1));
  });

  testWidgets('ellipsized text and text that fits are not', (t) async {
    await t.pumpWidget(_box(const Text('A title far too long for its box', maxLines: 1, overflow: TextOverflow.ellipsis)));
    expect(clippedText(t), isEmpty);
    await t.pumpWidget(_box(const Text('Hi')));
    expect(clippedText(t), isEmpty);
  });
}
