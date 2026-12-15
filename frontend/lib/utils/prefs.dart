import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// App-wide settings the profile page changes; screens listen to the notifiers.
class Prefs {
  static final themeMode = ValueNotifier<ThemeMode>(ThemeMode.system);
  static final currency = ValueNotifier<String>('₹');
  static Set<String> _importedSms = {};
  static late SharedPreferences _p;

  static const currencies = ['₹', '\$', '€', '£'];

  static Future<void> load() async {
    _p = await SharedPreferences.getInstance();
    themeMode.value = ThemeMode.values[_p.getInt('theme_mode') ?? 0];
    currency.value = _p.getString('currency') ?? '₹';
    _importedSms = (_p.getStringList('imported_sms') ?? []).toSet();
  }

  static Future<void> setThemeMode(ThemeMode m) async {
    themeMode.value = m;
    await _p.setInt('theme_mode', m.index);
  }

  static Future<void> setCurrency(String c) async {
    currency.value = c;
    await _p.setString('currency', c);
  }

  static bool isImported(String smsId) => _importedSms.contains(smsId);

  // ponytail: grows by one id per imported SMS; trim to the newest N if it ever matters.
  static Future<void> markImported(Iterable<String> ids) async {
    _importedSms.addAll(ids);
    await _p.setStringList('imported_sms', _importedSms.toList());
  }
}

/// Money in the user's chosen currency. ₹ uses Indian grouping (1,23,456.00).
String money(double v, {int decimals = 2}) {
  final c = Prefs.currency.value;
  return NumberFormat.currency(locale: c == '₹' ? 'en_IN' : 'en_US', symbol: c, decimalDigits: decimals).format(v);
}

/// Emoji per category, for friendly list avatars and chips.
const categoryEmoji = {
  'Food': '🍔',
  'Transportation': '🚕',
  'Shopping': '🛍️',
  'Entertainment': '🎬',
  'Bills': '🧾',
  'Health': '💊',
  'Education': '📚',
  'Others': '✨',
  'Other': '✨',
};
String emojiFor(String category) => categoryEmoji[category] ?? '✨';

String friendlyDate(DateTime d) {
  final now = DateTime.now();
  final day = DateTime(d.year, d.month, d.day), today = DateTime(now.year, now.month, now.day);
  final diff = today.difference(day).inDays;
  if (diff == 0) return 'Today';
  if (diff == 1) return 'Yesterday';
  if (diff < 7) return DateFormat('EEEE').format(d);
  return DateFormat(d.year == now.year ? 'd MMM' : 'd MMM yyyy').format(d);
}
