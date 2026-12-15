import 'package:expense_tracker/main.dart' show buildTheme;
import 'package:expense_tracker/widgets/analytics_bento.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

BentoYear _year(String label) => BentoYear(label, [for (var m = 0; m < 12; m++) 100.0 + (m * 37 % 90)],
    stats: const [BentoStat('Monthly avg', 812.4, delta: -4.2, note: 'per month'), BentoStat('Year total', 9748.8, delta: 12, note: '87 expenses')],
    rows: const [('Credit Card', r'$4,210.00'), ('UPI', r'$3,002.10'), ('Cash', r'$1,800.00')]);

Widget _bento({bool empty = false}) => AnalyticsBento(
      headline: BentoHeadline(
        label: 'Spent · last 30 days',
        value: empty ? 0 : 1834.5,
        delta: empty ? null : 8.3,
        note: 'Avg. expense \$40.10',
        caption: 'Running total',
        series: [for (var i = 0; i < 30; i++) BentoPoint('Day $i', empty ? 0 : i * 61.0)],
      ),
      waves: BentoWaves(
        label: 'Expenses this week',
        count: empty ? 0 : 12,
        delta: empty ? null : -20,
        note: 'Spend by weekday, last 3 weeks',
        top: [for (var w = 0; w < 3; w++) [for (var d = 0; d < 7; d++) empty ? 0.0 : (d * 13 + w * 7) % 50.0]],
        bottom: [for (var w = 0; w < 3; w++) [for (var d = 0; d < 7; d++) empty ? 0.0 : (d * 29 + w * 5) % 70.0]],
        axis: const ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'],
        topLabel: 'Card',
        bottomLabel: 'Cash & other',
      ),
      categories: BentoCategories(
        title: 'Spending by category',
        periods: const [BentoPeriod('Week', 210.5, delta: 19.6), BentoPeriod('Month', 1290.25, delta: -3), BentoPeriod('Year', 15432.99)],
        items: empty
            ? const []
            : const [
                BentoItem('Food', [80, 420, 5100], color: Color(0xFFFF5A1F)),
                BentoItem('Shopping', [60, 310, 3900], color: Color(0xFF8B3DFF)),
                BentoItem('Bills', [0, 300, 3600], color: Color(0xFFFFB800)),
                BentoItem('Transportation', [40, 160, 1700], color: Color(0xFF22D3EE)),
                BentoItem('Health', [20.5, 60.25, 700], color: Color(0xFF7CFF5B)),
                BentoItem('Others', [10, 40, 432.99]),
              ],
        columns: const ['Summary', 'Week', 'Month', 'Year'],
        rows: const [
          ('Total', [r'$210.50', r'$1,290.25', r'$15,432.99']),
          ('Average', [r'$30.07', r'$43.01', r'$177.39']),
          ('Highest', [r'$80.00', r'$300.00', r'$1,200.00']),
        ],
      ),
      seasonality: BentoSeasonality(title: 'Seasonality', years: empty ? const [] : [_year('2026'), _year('2025')]),
      initialPeriod: 1,
    );

Future<void> _pump(WidgetTester tester, Widget bento, Brightness b) async {
  tester.view.physicalSize = const Size(390 * 3, 2600 * 3); // a phone width, tall enough to lay out every card
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    theme: buildTheme(b),
    home: Scaffold(body: SingleChildScrollView(padding: const EdgeInsets.all(16), child: bento)),
  ));
  await tester.pump(const Duration(seconds: 2));
}

void main() {
  test('smoothPath never bends past the points (no dip below 0 before a jump)', () {
    // running total on screen (y grows down): flat at 0 (y=100), then a big payment, then flat again
    final step = [for (final (x, y) in [(0, 100), (10, 100), (20, 100), (30, 10), (40, 5), (50, 5)]) Offset(x * 1.0, y * 1.0)];
    final b = smoothPath(step).getBounds();
    expect(b.bottom, lessThanOrEqualTo(100.001)); // catmull-rom went to ~116 here: the dip
    expect(b.top, greaterThanOrEqualTo(4.999));
    // up and down (the weekly waves): stays inside the lowest and highest point
    final zig = [for (final (x, y) in [(0, 50), (10, 0), (20, 80), (30, 20), (40, 60)]) Offset(x * 1.0, y * 1.0)];
    final z = smoothPath(zig).getBounds();
    expect([z.top >= -0.001, z.bottom <= 80.001], [true, true]);
  });

  test('squarify fills the box exactly, tiles stay inside', () {
    final rects = squarify([('a', 60), ('b', 25), ('c', 10), ('d', 5)], 0, 0, 300, 200);
    expect(rects.length, 4);
    expect(rects.fold(0.0, (s, r) => s + r.w * r.h), closeTo(300 * 200, 1e-6));
    for (final r in rects) {
      expect(r.x >= -1e-9 && r.y >= -1e-9 && r.x + r.w <= 300 + 1e-6 && r.y + r.h <= 200 + 1e-6, isTrue);
    }
    expect(squarify([], 0, 0, 10, 10), isEmpty);
  });

  for (final b in Brightness.values) {
    testWidgets('bento lays out on a phone without overflow ($b)', (tester) async {
      await _pump(tester, _bento(), b);
      expect(tester.takeException(), isNull);
      // switch period and year, scrub a chart
      await tester.tap(find.text('Year').first);
      await tester.tap(find.text('2025'));
      await tester.pump(const Duration(seconds: 1));
      await tester.tapAt(tester.getCenter(find.byType(CustomPaint).at(2)));
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('bento handles no expenses', (tester) async {
    await _pump(tester, _bento(empty: true), Brightness.light);
    expect(tester.takeException(), isNull);
    expect(find.text('No expenses in selected month'), findsOneWidget);
    expect(find.text('No expenses yet'), findsOneWidget);
  });
}
