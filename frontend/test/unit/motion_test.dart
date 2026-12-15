import 'package:expense_tracker/widgets/motion.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _app(Widget child, {bool reduce = false}) => MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(disableAnimations: reduce),
        child: Scaffold(body: Center(child: child)),
      ),
    );

double _opacity(WidgetTester t, Finder of) =>
    t.widget<Opacity>(find.ancestor(of: of, matching: find.byType(Opacity)).first).opacity;

void main() {
  testWidgets('Entrance cascades: later items start later, all end fully visible', (t) async {
    await t.pumpWidget(_app(Column(children: [
      for (var i = 0; i < 3; i++) Entrance(child: Text('item $i')),
    ])));
    await t.pump(const Duration(milliseconds: 200));
    final first = _opacity(t, find.text('item 0')), last = _opacity(t, find.text('item 2'));
    expect(first, greaterThan(last)); // staggered
    await t.pumpAndSettle();
    expect(_opacity(t, find.text('item 0')), 1);
    expect(_opacity(t, find.text('item 2')), 1);
  });

  testWidgets('Entrance does nothing when the system asks for reduced motion', (t) async {
    await t.pumpWidget(_app(const Entrance(child: Text('still')), reduce: true));
    expect(find.ancestor(of: find.text('still'), matching: find.byType(Opacity)), findsNothing);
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
