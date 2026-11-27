import 'package:console_app/ui/touch.dart';
import 'package:console_ui/console_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final search = TextEditingController();
  final notes = TextEditingController();

  Future<void> page(WidgetTester tester, {bool touch = true}) async {
    search.clear();
    notes.clear();
    await tester.pumpWidget(
      MaterialApp(
        theme: ConsoleTheme.dark(),
        builder: (context, child) => TouchDensity(touch: touch, child: child!),
        home: Scaffold(
          body: Column(
            children: [
              ConsoleField(label: 'Search', controller: search, clearable: true),
              ConsoleField(label: 'Extra Options', controller: notes, lines: 5),
              Expanded(
                child: ListView(
                  key: const Key('list'),
                  children: [for (var i = 0; i < 40; i++) SizedBox(height: 60, child: Text('Row $i'))],
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
  }

  FocusNode node(WidgetTester tester, int i) => tester.widget<EditableText>(find.byType(EditableText).at(i)).focusNode;

  testWidgets('a tap outside the field closes the keyboard on a phone', (tester) async {
    await page(tester);
    await tester.tap(find.byType(EditableText).first);
    await tester.pump();
    expect(node(tester, 0).hasFocus, isTrue);
    expect(tester.testTextInput.isVisible, isTrue);
    await tester.tap(find.text('Row 2'));
    await tester.pump();
    expect(node(tester, 0).hasFocus, isFalse);
    expect(tester.testTextInput.isVisible, isFalse);
  });

  testWidgets('a multi-line box closes on a tap outside too', (tester) async {
    await page(tester);
    await tester.tap(find.byType(EditableText).at(1));
    await tester.pump();
    tester.testTextInput.enterText('a=1\nb=2');
    await tester.pump();
    await tester.tap(find.text('Row 3'));
    await tester.pump();
    expect(node(tester, 1).hasFocus, isFalse);
    expect(notes.text, 'a=1\nb=2');
  });

  testWidgets('dragging a list closes the keyboard', (tester) async {
    await page(tester);
    await tester.tap(find.byType(EditableText).first);
    await tester.pump();
    await tester.drag(find.byKey(const Key('list')), const Offset(0, -200));
    await tester.pump();
    expect(node(tester, 0).hasFocus, isFalse);
  });

  testWidgets('a scroll the app makes leaves the keyboard up', (tester) async {
    await page(tester);
    await tester.tap(find.byType(EditableText).first);
    await tester.pump();
    final list = tester.state<ScrollableState>(find.descendant(of: find.byKey(const Key('list')), matching: find.byType(Scrollable)));
    list.position.jumpTo(300);
    await tester.pump();
    expect(node(tester, 0).hasFocus, isTrue);
  });

  testWidgets('on a desktop or TV build nothing changes', (tester) async {
    await page(tester, touch: false);
    await tester.tap(find.byType(EditableText).first);
    await tester.pump();
    // Flutter's own rule on a touch screen: the field keeps focus.
    await tester.tap(find.text('Row 2'));
    await tester.pump();
    expect(node(tester, 0).hasFocus, isTrue);
  });

  testWidgets('taps in the field, to move the cursor, keep the keyboard up', (tester) async {
    await page(tester);
    await tester.tap(find.byType(EditableText).first);
    await tester.pump();
    tester.testTextInput.enterText('cowboy bebop');
    await tester.pump();
    final box = tester.getRect(find.byType(EditableText).first);
    await tester.tapAt(box.centerLeft + const Offset(4, 0));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tapAt(box.center);
    await tester.pump(const Duration(milliseconds: 500));
    expect(node(tester, 0).hasFocus, isTrue);
    expect(tester.testTextInput.isVisible, isTrue);
  });

  testWidgets('the X shows only while there is text, empties the box and closes the keyboard', (tester) async {
    await page(tester);
    expect(find.byIcon(LucideIcons.circleX), findsNothing);
    await tester.tap(find.byType(EditableText).first);
    await tester.pump();
    tester.testTextInput.enterText('akira');
    await tester.pump();
    expect(find.byIcon(LucideIcons.circleX), findsOneWidget);
    await tester.tap(find.byIcon(LucideIcons.circleX));
    await tester.pump();
    expect(search.text, isEmpty);
    expect(find.byIcon(LucideIcons.circleX), findsNothing);
    expect(node(tester, 0).hasFocus, isFalse);
    expect(tester.testTextInput.isVisible, isFalse);
  });
}
