import 'package:expense_tracker/screens/add_expense_screen.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a split saves one payment per way used', () {
    expect(splitPayments({'Cash': '300', 'UPI': ' 200.5 ', 'Debit Card': '', 'Other': '0'}),
        [('Cash', 300.0), ('UPI', 200.5)]);
  });

  test('the ways must add up to the amount', () {
    expect(splitProblem(500, {'Cash': '300', 'UPI': '200'}), isNull);
    expect(splitProblem(500, {'Cash': '300', 'UPI': '199.999'}), isNull); // rounding
    expect(splitProblem(500, {'Cash': '300', 'UPI': ''}), contains('200.00 still to put on a way'));
    expect(splitProblem(500, {'Cash': '450', 'UPI': '100'}), contains('50.00 more than the amount'));
    expect(splitProblem(500, {'Cash': '', 'UPI': '0'}), 'Put the amount on at least one way');
    expect(splitProblem(500, {'Cash': 'abc', 'UPI': '500'}), 'Each amount must be a number');
    expect(splitProblem(500, {'Cash': '-100', 'UPI': '600'}), 'Each amount must be a number');
  });
}
