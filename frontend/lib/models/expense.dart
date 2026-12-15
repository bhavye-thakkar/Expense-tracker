/// An expense with the same amount on the same day: the usual sign that a payment is already there
/// (added by hand, from SMS, or as a regular payment).
Expense? findDuplicate(Iterable<Expense> existing, double amount, DateTime date) {
  for (final e in existing) {
    if ((e.amount - amount).abs() < 0.005 &&
        e.date.year == date.year && e.date.month == date.month && e.date.day == date.day) {
      return e;
    }
  }
  return null;
}

class Expense {
  final int? id;
  final DateTime date;
  final String category;
  final double amount;
  final String description;
  final String paymentMethod;
  final int? userId;

  Expense({
    this.id,
    DateTime? date,
    required this.category,
    required this.amount,
    required this.description,
    required this.paymentMethod,
    this.userId,
  }) : date = date ?? DateTime.now();

  factory Expense.fromJson(Map<String, dynamic> json) {
    return Expense(
      id: json['id'],
      date: DateTime.parse(json['date']),
      category: json['category'],
      amount: double.parse(json['amount'].toString()),
      description: json['description'] ?? '',
      paymentMethod: json['payment_method'],
      userId: json['user_id'],
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'date': date.toIso8601String(),  // Include date in JSON
      'category': category,
      'amount': amount,
      'description': description,
      'payment_method': paymentMethod,
    };
  }
}