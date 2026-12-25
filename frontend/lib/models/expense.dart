/// The expenses with the same amount on the same day: the usual sign that a payment is already there
/// (added by hand, from SMS, or as a regular payment).
List<Expense> findDuplicates(Iterable<Expense> existing, double amount, DateTime date) => [
      for (final e in existing)
        if ((e.amount - amount).abs() < 0.005 &&
            e.date.year == date.year && e.date.month == date.month && e.date.day == date.day) e
    ];

Expense? findDuplicate(Iterable<Expense> existing, double amount, DateTime date) =>
    findDuplicates(existing, amount, date).firstOrNull;

class Expense {
  final int? id;
  final DateTime date;
  final String category;
  final double amount;
  final String description;
  final String paymentMethod;
  final int? userId;
  final List<String> tags; // picked by hand; word-matched tags are added when shown (see services/tags.dart)

  Expense({
    this.id,
    DateTime? date,
    required this.category,
    required this.amount,
    required this.description,
    required this.paymentMethod,
    this.userId,
    this.tags = const [],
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
      tags: List<String>.from(json['tags'] ?? const []),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'date': date.toIso8601String(),  // Include date in JSON
      'category': category,
      'amount': amount,
      'description': description,
      'payment_method': paymentMethod,
      'tags': tags,
    };
  }
}