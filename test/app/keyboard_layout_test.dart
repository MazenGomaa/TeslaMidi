import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tesla_midi/app/ui/live/keyboard.dart';

void main() {
  test('portrait: one row per octave, higher octave on top', () {
    final rows = keyboardRows(48, 2, const Size(336, 400));
    expect(rows.length, 2);
    expect(rows[0].base, 60);
    expect(rows[1].base, 48);
    expect(rows[0].whites, 8);
    expect(rows[1].rect.bottom, closeTo(400, 1e-9));
    expect(rows[0].rect.bottom, lessThan(rows[1].rect.top));
  });

  test('keys never longer than keyAspect × width', () {
    for (final size in const [Size(336, 1000), Size(800, 600)]) {
      for (final r in keyboardRows(48, 2, size)) {
        expect(
          r.rect.height,
          lessThanOrEqualTo(r.whiteWidth * keyAspect + 1e-9),
        );
      }
    }
  });

  test('landscape: one row of two octaves', () {
    final rows = keyboardRows(48, 2, const Size(800, 250));
    expect(rows.length, 1);
    expect(rows.single.whites, 15);
  });

  testWidgets('taps land on the right keys in stacked rows', (tester) async {
    final down = <int>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: SizedBox(
            width: 336,
            height: 400,
            child: PianoKeyboard(base: 48, onDown: down.add, onUp: (_) {}),
          ),
        ),
      ),
    );
    final box = tester.getRect(find.byKey(const Key('keyboard')));
    final rows = keyboardRows(48, 2, box.size);
    final w = rows.first.whiteWidth;
    Future<void> tap(KeyRow r, double dx, double fy) async =>
        tester.tapAt(box.topLeft + Offset(dx, r.rect.top + r.rect.height * fy));
    await tap(rows[1], w * 0.5, 0.9); // bottom row, first white: C3
    await tap(rows[0], w * 0.5, 0.9); // top row, first white: C4
    await tap(rows[1], w * 1.0, 0.3); // bottom row, C#3
    await tap(rows[0], w * 7.5, 0.9); // top row, last white: C5
    expect(down, [48, 60, 49, 72]);
  });
}
