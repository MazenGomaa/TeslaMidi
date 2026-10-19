import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tesla_midi/app/ui/widgets/tab_listenable_builder.dart';
import 'package:tesla_midi/core/render/pulse_shape.dart';

void main() {
  testWidgets('a hidden tab does not rebuild; it catches up when shown', (
    tester,
  ) async {
    final n = ValueNotifier(0);
    var builds = 0;
    Widget app(bool visible) => Directionality(
      textDirection: TextDirection.ltr,
      child: TickerMode(
        enabled: visible,
        child: TabListenableBuilder(
          listenable: n,
          builder: (_) {
            builds++;
            return Text('${n.value}');
          },
        ),
      ),
    );
    await tester.pumpWidget(app(true));
    n.value++;
    await tester.pump();
    expect(find.text('1'), findsOneWidget);
    final before = builds;
    await tester.pumpWidget(app(false));
    final hidden = builds;
    for (var i = 0; i < 10; i++) {
      n.value++;
      await tester.pump();
    }
    expect(builds, hidden); // no rebuilds while hidden
    expect(hidden - before, lessThanOrEqualTo(1));
    await tester.pumpWidget(app(true));
    expect(find.text('11'), findsOneWidget);
  });

  test('pulse shapes compare by value (previews repaint only on change)', () {
    expect(PulseShape(width: 120e-6), PulseShape(width: 120e-6));
    expect(
      PulseShape(width: 120e-6).hashCode,
      PulseShape(width: 120e-6).hashCode,
    );
    expect(PulseShape(width: 120e-6), isNot(PulseShape(width: 130e-6)));
  });
}
