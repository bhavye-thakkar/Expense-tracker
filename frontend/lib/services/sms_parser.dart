// Pure Dart (no Flutter imports): turns Indian bank / UPI / card SMS into transactions.
import 'dart:math' show min;

class ParsedTransaction {
  final String smsId;
  final double amount;
  final bool isDebit;
  final String merchant;
  final DateTime date;

  /// One of the app's strings: 'UPI', 'Credit Card', 'Debit Card', 'Bank Transfer', 'Cash', 'Others'.
  final String paymentMethod;
  final String raw;

  /// 'EMI' (a loan instalment) and/or 'Auto-pay' (NACH, UPI AutoPay, card standing instruction).
  final List<String> tags;

  const ParsedTransaction({
    required this.smsId,
    required this.amount,
    required this.isDebit,
    required this.merchant,
    required this.date,
    required this.paymentMethod,
    required this.raw,
    this.tags = const [],
  });
}

/// Plain SMS fields, so this file doesn't depend on sms_service.dart.
typedef RawSms = ({String id, String address, String body, DateTime date});

RegExp _re(String p) => RegExp(p, caseSensitive: false);

// Not a completed money movement: reminders, failures, promos, loan offers, collect requests.
final _reject = _re(r'will be (?:auto[- ]?)?(?:debited|credited|charged|deducted)'
    r'|\bdue\b|\bfailed\b|\bdeclined\b|unsuccessful|insufficient|\brejected\b|could not be|not been processed'
    r'|pre-?approved|\boffers?\b|% off|cashback of up ?to|use code|coupon|apply now|\beligible\b|\bloan (?:of|up ?to|upto)'
    r'|\breminder\b|\bupcoming\b|\bscheduled\b|has requested|collect request');
final _otp = _re(r'\botp\b|one[- ]time password|verification code');
final _done = _re(r'\b(?:debited|credited|spent|paid|sent|withdrawn|received|deposited)\b');

final _amount = _re(r'(?<![a-z])(?:rs\.?|inr|₹)\s*([0-9][0-9,]*(?:\.[0-9]+)?)');
final _bareAmount = _re(r'\b(?:debited|credited)\s+(?:by|with|for)\s+([0-9][0-9,]*(?:\.[0-9]+)?)'); // SBI: "debited by 500.0"
final _balanceBefore = _re(r'(?:bal|balance|limit|lmt)[\s.:\-]*(?:is|of)?[\s.:\-]*$');

final _debitWords = _re(r'\b(?:debited|debit of|spent|paid|sent|withdrawn|withdrawal|purchased?|txn of|transaction of|used at|deducted)\b');
final _creditWords = _re(r'\b(?:credited|received|deposited|refund(?:ed)?)\b');
final _account = _re(r'\b(?:a/c|acct|account|ac\b|card)');

RegExp _after(String kw) => _re(r'\b' + kw + r'[\s:\-]+(?:vpa\s+)?(?=([^\n]+))');
final _upiSlash = _re(r'upi/[a-z0-9]+/\d+/([^/\n]+)'); // Axis: UPI/P2M/<ref>/<NAME>
final _iciciStyle = _re(r';\s*([^;\n]+?)\s+credited\b'); // ICICI: "debited ...; SWIGGY credited"
// (pattern, try every match?) in priority order. "on" scans all matches since dates usually come first.
final List<(RegExp, bool)> _debitKeys = [
  (_upiSlash, false), (_after('info'), false), (_iciciStyle, false), (_after('at'), false),
  (_after('to'), false), (_after('towards'), false), (_after('for'), false), (_after('on'), true),
];
final List<(RegExp, bool)> _creditKeys = [
  (_upiSlash, false), (_after('info'), false), (_after('from'), false), (_after('by'), false),
];

final _emi = _re(r'\bemi\b|\bloan\b');
final _autoPay = _re(r'\b(?:e-?)?nach\b|\bach\b|mandate|auto-?pay|auto-?debit|standing instruction|\bsi txn');
// "UPI AutoPay mandate NETFLIX", "ACH D- BAJAJ FINANCE": the payee comes after this.
final _payPrefix = _re(r'^(?:upi[\s-]*)?(?:auto[\s-]?pay|e?-?nach|ach)\b(?:\s*(?:dr|d|debit)\b)?(?:\s*mandate)?[\s:\-]*');

final _vpa = _re(r'^([a-z0-9._-]+)@[a-z]+');
const _vpaNoise = {'upi', 'pay', 'payment', 'payments', 'ok', 'merchant', 'mer', 'rzp', 'qr', 'ybl', 'ibl', 'axl'};
final _stop = _re(r'\s+(?:on|ref|refno|rrn|upi|avl|avbl|available|bal|via|using|thru|through|if|not|call|from|dated?'
    r'|txn|trxn|imps|neft|rtgs|with|is|has|was|for|by|credited|debited|executed)\b|[(;:,\n]|\.(?:\s|$)|\s-'
    r'|\.\s*rrn\b'); // "MANGI LAL GADRI.RRN 5345..." (no space after the dot)
final _badStart = _re(r'^(?:your|ur\b|a/c|ac\b|acct|account|card|the\b|date|xx|rs\b|inr|neft|imps|rtgs|upi\b|using|ref|you\b|self|mobile|loan\b|\d)');

const _senders = {
  'HDFC': 'HDFC Bank', 'ICICI': 'ICICI Bank', 'SBI': 'SBI', 'AXIS': 'Axis Bank', 'KOTAK': 'Kotak Bank',
  'PAYTM': 'Paytm', 'PPBL': 'Paytm', 'PHONEPE': 'PhonePe', 'BOB': 'Bank of Baroda', 'PNB': 'PNB',
  'IDFC': 'IDFC First Bank', 'INDUS': 'IndusInd Bank', 'YESB': 'Yes Bank', 'FEDB': 'Federal Bank', 'CANB': 'Canara Bank',
  'INDBNK': 'Indian Bank', 'UNIONB': 'Union Bank', 'BOIIND': 'Bank of India', 'CBOI': 'Central Bank', 'IDBI': 'IDBI Bank',
  'AUBANK': 'AU Bank', 'RBLBNK': 'RBL Bank', 'IOB': 'Indian Overseas Bank', 'UCOBNK': 'UCO Bank',
};

/// Returns null for anything that isn't a completed money movement.
ParsedTransaction? parseSms(String id, String address, String body, DateTime date) {
  final text = body.replaceAll(RegExp(r'[ \t]+'), ' ').trim();
  final lower = text.toLowerCase();
  if (_reject.hasMatch(lower)) return null;
  if (_otp.hasMatch(lower) && !_done.hasMatch(lower)) return null;

  final amount = _amountOf(text);
  if (amount == null || amount <= 0) return null;
  final isDebit = _isDebit(lower);
  if (isDebit == null) return null;

  final method = _method(lower, isDebit);
  final merchant = method == 'Cash' ? 'ATM' : (_merchant(text, isDebit) ?? _senderName(address));
  return ParsedTransaction(
      smsId: id, amount: amount, isDebit: isDebit, merchant: merchant, date: date, paymentMethod: method, raw: body,
      tags: [if (isDebit && _emi.hasMatch(lower)) 'EMI', if (isDebit && _autoPay.hasMatch(lower)) 'Auto-pay']);
}

/// Parses all, skipping non-transactions and duplicates (same direction, amount, merchant, minute).
List<ParsedTransaction> parseAll(Iterable<RawSms> messages) {
  final seen = <String>{};
  final out = <ParsedTransaction>[];
  for (final m in messages) {
    final t = parseSms(m.id, m.address, m.body, m.date);
    if (t == null) continue;
    final key = '${t.isDebit}|${t.amount}|${t.merchant.toLowerCase()}|${t.date.millisecondsSinceEpoch ~/ 60000}';
    if (seen.add(key)) out.add(t);
  }
  return out;
}

/// e.g. "₹250.00 at Swiggy via UPI" — categorization input.
String describe(ParsedTransaction t) =>
    '₹${t.amount.toStringAsFixed(2)} ${t.isDebit ? 'at' : 'from'} ${t.merchant} via ${t.paymentMethod}';

double? _amountOf(String text) {
  for (final m in _amount.allMatches(text)) {
    if (_balanceBefore.hasMatch(text.substring(m.start < 25 ? 0 : m.start - 25, m.start))) continue;
    return double.tryParse(m.group(1)!.replaceAll(',', ''));
  }
  final m = _bareAmount.firstMatch(text);
  return m == null ? null : double.tryParse(m.group(1)!.replaceAll(',', ''));
}

bool? _isDebit(String lower) {
  final d = _debitWords.allMatches(lower).map((m) => m.start).toList();
  final c = _creditWords.allMatches(lower).map((m) => m.start).toList();
  if (d.isEmpty && c.isEmpty) return null;
  if (c.isEmpty) return true;
  if (d.isEmpty) return false;
  // Both present: the verb closest to the user's account/card wins.
  final anchors = _account.allMatches(lower).map((m) => m.start).toList();
  if (anchors.isEmpty) return d.first < c.first;
  int dist(List<int> xs) => [for (final x in xs) for (final a in anchors) (x - a).abs()].reduce(min);
  return dist(d) <= dist(c);
}

String _method(String lower, bool isDebit) {
  if (_re(r'\batm\b').hasMatch(lower) && _re(r'withdraw|cash').hasMatch(lower)) return 'Cash';
  if (_re(r'credit card|\bcc\b').hasMatch(lower) ||
      (lower.contains('card') && _re(r'(?:avl|avbl|available)\.?\s*(?:limit|lmt)').hasMatch(lower))) {
    return 'Credit Card';
  }
  if (_re(r'\bupi\b|\bvpa\b|[a-z0-9._-]+@[a-z]{2,}(?![a-z.])').hasMatch(lower)) return 'UPI';
  if (lower.contains('debit card') || (isDebit && _re(r'\bcard\b').hasMatch(lower))) return 'Debit Card';
  if (_re(r'\b(?:neft|imps|rtgs|e?nach|ach)\b|net ?banking|internet banking').hasMatch(lower)) return 'Bank Transfer';
  // An RRN (UPI reference number) with no IMPS/NEFT mention is a UPI payment ("...GADRI.RRN 5345...").
  if (_re(r'\brrn\b').hasMatch(lower)) return 'UPI';
  return 'Others';
}

// ponytail: keyword heuristics; bodies with the merchant on a bare line (e.g. Axis card alerts) fall back to the bank name.
String? _merchant(String text, bool isDebit) {
  for (final (re, all) in isDebit ? _debitKeys : _creditKeys) {
    for (final m in all ? re.allMatches(text) : re.allMatches(text).take(1)) {
      final name = _clean(m.group(1)!);
      if (name != null) return name;
    }
  }
  return null;
}

String? _clean(String candidate) {
  var s = candidate.trim().replaceFirst(_payPrefix, '');
  final vpa = _vpa.firstMatch(s);
  if (vpa != null) {
    // "swiggy.upi@axisbank" -> "swiggy"; phone/QR handles (digit-heavy) drop out entirely.
    s = vpa.group(1)!.split(RegExp(r'[._-]')).where((w) => !_vpaNoise.contains(w.toLowerCase()) && !RegExp(r'\d{3}').hasMatch(w)).join(' ');
  } else {
    if (_badStart.hasMatch(s)) return null;
    final stop = _stop.firstMatch(s);
    if (stop != null) s = s.substring(0, stop.start);
  }
  final out = s
      .split(RegExp(r'\s+'))
      .where((w) => w.isNotEmpty && !RegExp(r'\d{4}').hasMatch(w)) // drop refs / masked account numbers
      .take(5)
      .map(_titleWord)
      .join(' ')
      .replaceAll(RegExp(r'^[^A-Za-z0-9]+|[^A-Za-z0-9)]+$'), '');
  return RegExp(r'[A-Za-z].*[A-Za-z]').hasMatch(out) ? out : null;
}

// Title-cases ALLCAPS / lowercase words, keeps intentional mixed case ("BigBasket").
String _titleWord(String w) =>
    w == w.toUpperCase() || w == w.toLowerCase() ? w[0].toUpperCase() + w.substring(1).toLowerCase() : w;

String _senderName(String address) {
  final header = address.toUpperCase().replaceFirst(RegExp(r'^[A-Z]{2}-'), '');
  for (final e in _senders.entries) {
    if (header.contains(e.key)) return e.value;
  }
  return 'Unknown';
}

/// A card or bank account the user's payment SMS mention, e.g. Indian Bank account ··7295 with ₹69,179 left.
typedef Account = ({String bank, String last4, String kind, double? balance, DateTime seen, int payments});

final _last4 = _re(r'\b(?:a/?c|acct|account|card)(?:\s*(?:no\.?|ending(?:\s+(?:with|in))?))?[\s:.]*(?:x+|\*+)?\s*(\d{4})\b');
final _avail = _re(r'(?:avl|avbl|available)\.?\s*(?:bal(?:ance)?|lmt|limit)[\s.:\-]*(?:is\s*)?(?:rs\.?|inr|₹)?\s*([0-9][0-9,]*(?:\.[0-9]+)?)');

/// Cards and accounts in [messages] (newest first), most used first: from each payment SMS, the bank, the last 4
/// digits, and the newest available balance (or card limit) it showed.
List<Account> accountsIn(Iterable<RawSms> messages) {
  final found = <String, Account>{};
  for (final m in messages) {
    final t = parseSms(m.id, m.address, m.body, m.date);
    final last4 = t == null ? null : _last4.firstMatch(m.body)?.group(1);
    if (t == null || last4 == null) continue;
    final bank = _senderName(m.address);
    final kind = switch (t.paymentMethod) { 'Credit Card' => 'Credit card', 'Debit Card' => 'Debit card', _ => 'Account' };
    final balance = double.tryParse(_avail.firstMatch(m.body)?.group(1)?.replaceAll(',', '') ?? '');
    final old = found['$bank|$last4'];
    found['$bank|$last4'] = old == null
        ? (bank: bank, last4: last4, kind: kind, balance: balance, seen: m.date, payments: t.isDebit ? 1 : 0)
        : (
            bank: bank,
            last4: last4,
            kind: old.kind == 'Account' ? kind : old.kind,
            balance: old.balance ?? balance, // the newest SMS came first
            seen: old.seen,
            payments: old.payments + (t.isDebit ? 1 : 0),
          );
  }
  return found.values.toList()..sort((a, b) => b.payments.compareTo(a.payments));
}
