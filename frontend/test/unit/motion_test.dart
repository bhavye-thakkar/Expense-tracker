import 'package:expense_tracker/widgets/motion.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _app(Widget child, {bool reduce = false}) => MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(disableAnimations: reduce),
        child: Scaffold(body: Center(child: child)),
      ),
    );

// The fade inside the i-th Entrance (route transitions add their own FadeTransitions higher up).
double _opacity(WidgetTester t, int i) => t
    .widget<FadeTransition>(find.descendant(of: find.byType(Entrance).at(i), matching: find.byType(FadeTransition)))
    .opacity
    .value;

void main() {
  testWidgets('Entrance cascades: later items start later, all end fully visible', (t) async {
    await t.pumpWidget(_app(Column(children: [
      for (var i = 0; i < 3; i++) Entrance(child: Text('item $i')),
    ])));
    await t.pump(const Duration(milliseconds: 200));
    expect(_opacity(t, 0), greaterThan(_opacity(t, 2))); // staggered
    await t.pumpAndSettle();
    expect(_opacity(t, 0), 1);
    expect(_opacity(t, 2), 1);
  });

  testWidgets('Entrance does nothing when the system asks for reduced motion', (t) async {
    await t.pumpWidget(_app(const Entrance(child: Text('still')), reduce: true));
    expect(find.descendant(of: find.byType(Entrance), matching: find.byType(FadeTransition)), findsNothing);
  });

  testWidgets('Pressable shrinks under the finger and springs back', (t) async {
    await t.pumpWidget(_app(const Pressable(child: SizedBox(width: 100, height: 100, child: Text('tap')))));
    double scale() => t.widget<AnimatedScale>(find.byType(AnimatedScale)).scale;
    expect(scale(), 1);
    final g = await t.startGesture(t.getCenter(find.text('tap')));
    await t.pump();
    expect(scale(), lessThan(1));
    await g.up();
    await t.pump();
    expect(scale(), 1);
  });
}
