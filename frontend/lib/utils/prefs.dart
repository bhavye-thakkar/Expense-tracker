import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../theme.dart';

/// One daily notification: on or off, and when, in minutes after midnight.
typedef Daily = ({bool on, int at});

/// App-wide settings the profile page changes; screens listen to the notifiers.
class Prefs {
  static final themeMode = ValueNotifier<ThemeMode>(ThemeMode.system);
  static final currency = ValueNotifier<String>('₹');

  /// City for the fuel prices on the Cards tab.
  static final city = ValueNotifier<String>('Ahmedabad');
  static const cities = ['Ahmedabad', 'Surat', 'Vadodara', 'Rajkot', 'Mumbai', 'Pune', 'Delhi', 'Bengaluru',
      'Hyderabad', 'Chennai', 'Kolkata', 'Jaipur', 'Lucknow', 'Chandigarh', 'Indore', 'Bhopal'];

  /// The daily notifications: "Paid anything in cash?" twice, then the end of the day.
  static final daily = ValueNotifier<List<Daily>>(
      const [(on: true, at: 14 * 60), (on: true, at: 19 * 60), (on: true, at: 21 * 60 + 30)]);
  static Set<String> _importedSms = {};

  /// SMS payments from this day on are imported; null until the user picks a day.
  static DateTime? smsSince;
  static late SharedPreferences _p;

  static const currencies = ['₹', '\$', '€', '£'];

  static Future<void> load() async {
    _p = await SharedPreferences.getInstance();
    // Once, when the whole app took the Cards tab's dark bento look: Auto becomes Dark. Light / Dark picks stay.
    if (!(_p.getBool('bento_look') ?? false)) {
      if ((_p.getInt('theme_mode') ?? 0) == ThemeMode.system.index) await _p.setInt('theme_mode', ThemeMode.dark.index);
      await _p.setBool('bento_look', true);
    }
    themeMode.value = ThemeMode.values[_p.getInt('theme_mode') ?? 0];
    Board._load(_p);
    currency.value = _p.getString('currency') ?? '₹';
    city.value = _p.getString('city') ?? city.value;
    final times = _p.getStringList('daily');
    // 'cash_check' was the one switch before each had its own: off stays off
    final cash = _p.getBool('cash_check') ?? true;
    daily.value = [
      for (final (i, d) in daily.value.indexed)
        if (times?.elementAtOrNull(i)?.split(':') case [final on, final at])
          (on: on == '1', at: int.tryParse(at) ?? d.at)
        else
          (on: d.on && (i == 2 || cash), at: d.at)
    ];
    _importedSms = (_p.getStringList('imported_sms') ?? []).toSet();
    smsSince = DateTime.tryParse(_p.getString('sms_since') ?? '');
  }

  static Future<void> setThemeMode(ThemeMode m) async {
    themeMode.value = m;
    await _p.setInt('theme_mode', m.index);
  }

  static Future<void> setCurrency(String c) async {
    currency.value = c;
    await _p.setString('currency', c);
  }

  static Future<void> setCity(String c) async {
    city.value = c;
    await _p.setString('city', c);
  }

  static Future<void> setDaily(int i, Daily d) async {
    daily.value = [...daily.value]..[i] = d;
    await _p.setStringList('daily', [for (final d in daily.value) '${d.on ? 1 : 0}:${d.at}']);
  }

  static Future<void> setSmsSince(DateTime d) async {
    smsSince = DateTime(d.year, d.month, d.day);
    await _p.setString('sms_since', smsSince!.toIso8601String());
  }

  static bool isImported(String smsId) => _importedSms.contains(smsId);

  /// Reads the marks again: an import that ran with the app closed has its own copy of them.
  static Future<void> reloadImported() async {
    await _p.reload();
    _importedSms = (_p.getStringList('imported_sms') ?? []).toSet();
  }

  // ponytail: grows by one id per imported SMS; trim to the newest N if it ever matters.
  static Future<void> markImported(Iterable<String> ids) async {
    _importedSms.addAll(ids);
    await _p.setStringList('imported_sms', _importedSms.toList());
  }
}

/// Where each bento tile shows (Home, the Cards tab, or off) and in what order. Long-press a tile to move it;
/// Profile → Tiles sets each one.
class Board {
  static const names = {
    'hero': 'Spent this month',
    'cards': 'Cards',
    'fuel': 'Fuel prices',
    'trend': 'This period vs before',
    'allocation': 'Where it went',
    'next': 'Next payment',
    'usual': 'Today vs usual',
    'stream': 'Payment stream',
    'activity': 'Recent activity',
    'budgets': 'Budgets',
  };
  static const pages = ['home', 'cards', 'off'];

  /// Every tile in order, with its page.
  static final layout = ValueNotifier<List<(String, String)>>([for (final id in names.keys) (id, 'cards')]);

  static void _load(SharedPreferences p) {
    final saved = [
      for (final s in p.getStringList('board') ?? <String>[])
        if (s.split(':') case [final id, final page] when names.containsKey(id) && pages.contains(page)) (id, page)
    ];
    // tiles added in a later version start on Cards, after the rest
    layout.value = [...saved, for (final id in names.keys) if (!saved.any((t) => t.$1 == id)) (id, 'cards')];
  }

  static Future<void> _save(List<(String, String)> v) async {
    layout.value = v;
    await Prefs._p.setStringList('board', [for (final (id, page) in v) '$id:$page']);
  }

  static String pageOf(String id) => layout.value.firstWhere((t) => t.$1 == id).$2;
  static List<String> on(String page) => [for (final (id, p) in layout.value) if (p == page) id];

  /// Puts [id] on [page]; it keeps its place in the order.
  static Future<void> move(String id, String page) => _save([for (final t in layout.value) t.$1 == id ? (id, page) : t]);

  /// Swaps [id] with the tile before ([by] -1) or after (1) it on its page.
  static Future<void> shift(String id, int by) {
    final v = [...layout.value], page = pageOf(id);
    final mine = [for (var i = 0; i < v.length; i++) if (v[i].$2 == page) i];
    final at = mine.indexWhere((i) => v[i].$1 == id), to = at + by;
    if (to < 0 || to >= mine.length) return Future.value();
    final a = mine[at], b = mine[to], t = v[a];
    v[a] = v[b];
    v[b] = t;
    return _save(v);
  }
}

/// Money in the user's chosen currency. ₹ uses Indian grouping (1,23,456.00).
String money(double v, {int decimals = 2}) {
  final c = Prefs.currency.value;
  return NumberFormat.currency(locale: c == '₹' ? 'en_IN' : 'en_US', symbol: c, decimalDigits: decimals).format(v);
}

/// Outline icon and block color per category, for list rows, pickers and the treemap.
const _categoryLook = <String, (IconData, Color)>{
  'Food': (Icons.restaurant_outlined, blockSalmon),
  'Transportation': (Icons.directions_car_outlined, blockPeriwinkle),
  'Shopping': (Icons.shopping_bag_outlined, blockIndigo),
  'Entertainment': (Icons.movie_outlined, blockLavender),
  'Bills': (Icons.receipt_long_outlined, blockAmber),
  'Health': (Icons.favorite_border_rounded, blockLime),
  'Education': (Icons.school_outlined, blockForest),
};
IconData iconFor(String category) => _categoryLook[category]?.$1 ?? Icons.category_outlined;
Color colorFor(String category) => _categoryLook[category]?.$2 ?? blockPeach;

String friendlyDate(DateTime d) {
  final now = DateTime.now();
  final day = DateTime(d.year, d.month, d.day), today = DateTime(now.year, now.month, now.day);
  final diff = today.difference(day).inDays;
  if (diff == 0) return 'Today';
  if (diff == 1) return 'Yesterday';
  if (diff < 7) return DateFormat('EEEE').format(d);
  return DateFormat(d.year == now.year ? 'd MMM' : 'd MMM yyyy').format(d);
}
