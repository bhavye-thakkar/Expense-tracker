import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:intl/intl.dart';
import 'package:timezone/timezone.dart' as tz;

import '../models/expense.dart';
import '../utils/prefs.dart';
import 'api_service.dart';
import 'lends.dart';
import 'regular_payments.dart';

typedef Reminder = ({DateTime at, String title, String body});

/// Payload of the daily cash question; tapping it opens Add expense with Cash picked.
const cashPayload = 'cash?';

/// The daily notifications for the next 14 days at the [times] picked in Profile, with their payloads: "Paid
/// anything in cash?" twice (banks text about UPI and cards, but nobody about cash), then the end of the day.
/// Today's say what [expenses] already has.
// ponytail: stops 14 days after the app was last opened, or added a payment by itself.
List<(Reminder, String?)> dailyChecks(DateTime now, List<Daily> times, Iterable<Expense> expenses) {
  final out = <(Reminder, String?)>[];
  for (var d = 0; d < 14; d++) {
    final day = DateTime(now.year, now.month, now.day + d);
    final spent = [
      for (final e in expenses)
        if ((e.date.year, e.date.month, e.date.day) == (day.year, day.month, day.day)) e
    ];
    double sum(Iterable<Expense> of) => of.fold(0.0, (s, e) => s + e.amount);
    final cash = sum(spent.where((e) => e.paymentMethod == 'Cash'));
    for (final (i, t) in times.indexed) {
      final at = DateTime(day.year, day.month, day.day, 0, t.at);
      if (!t.on || !at.isAfter(now)) continue;
      out.add(i < 2
          ? (
              (
                at: at,
                title: 'Paid anything in cash?',
                body: cash > 0
                    ? 'You\'ve added ${money(cash)} in cash so far. Tap to add more.'
                    : 'Tap to add it. Nothing in cash? Just swipe this away.',
              ),
              cashPayload
            )
          : (
              (
                at: at,
                title: 'That\'s the day. Is everything in?',
                body: spent.isEmpty
                    ? 'Tap to check today\'s payments and add what\'s missing.'
                    : '${money(sum(spent))} today in ${spent.length} ${spent.length == 1 ? 'payment' : 'payments'}. '
                        'Tap to check or add what\'s missing.',
              ),
              null
            ));
    }
  }
  return out;
}

/// A notification id for each reminder time, in order: its minute, so a new plan never reuses (and then cancels) the
/// id of one still on screen. Ids from [Notify.show] are far below these.
// ponytail: 32 reminders in one minute at most, and fits Android's 32-bit ids until 2097.
List<int> reminderIds(Iterable<DateTime> times) {
  final used = <int, int>{};
  return [
    for (final minute in times.map((t) => t.millisecondsSinceEpoch ~/ 60000))
      minute * 32 + (used[minute] = (used[minute] ?? -1) + 1) % 32
  ];
}

/// Every reminder to plan from [now]: the day before each coming payment (9 am, next 60 days; daily ones are
/// left out, they'd ping every day), or on its day when that has passed (scheduled this afternoon for
/// tomorrow); and the day to take back money lent (10 am). Soonest first, at most 50.
List<Reminder> reminders(DateTime now, List<RegularPayment> regular, List<Lend> lends) {
  final out = <Reminder>[];
  for (final r in regular) {
    if (r.every == 'day' && r.interval == 1 && r.times != 1) continue;
    for (var n = r.done; r.times == null || n < r.times!; n++) {
      final due = r.occurrence(n);
      if (due.isAfter(now.add(const Duration(days: 60)))) break;
      final before = DateTime(due.year, due.month, due.day - 1, 9), early = before.isAfter(now);
      final at = early ? before : DateTime(due.year, due.month, due.day, 9);
      if (at.isAfter(now)) {
        out.add((
          at: at,
          title: '${r.name} is due ${early ? 'tomorrow' : 'today'}',
          body: '${money(r.amount)} by ${r.paymentMethod} · ${r.label}'
        ));
      }
    }
  }
  for (final l in lends) {
    if (l.remindOn.isAfter(now)) {
      out.add((
        at: l.remindOn,
        title: 'Take back ${money(l.amount)} from ${l.person}',
        body: 'You lent it on ${DateFormat('d MMM').format(l.date)}. Got it? Mark it in Profile.',
      ));
    }
  }
  out.sort((a, b) => a.at.compareTo(b.at));
  return out.take(50).toList(); // Android keeps at most 500 alarms per app
}

/// Phone notifications: reminders planned ahead (re-planned whenever regular payments or lends change), and
/// ones shown at once, like "Sent ₹500 to Rahul. Lent it?" after an SMS import.
// ponytail: Android only, like the SMS import; iOS needs its own permission setup before this does anything there.
class Notify {
  static final _plugin = FlutterLocalNotificationsPlugin();
  static bool _ready = false;
  static Timer? _timer;

  /// The user's expenses as last loaded, for the daily notifications.
  static final expenses = ValueNotifier<List<Expense>>([]);

  /// Payload of the notification the user tapped, for the app to act on; set it back to null once handled.
  static final tapped = ValueNotifier<String?>(null);

  static const _details = NotificationDetails(
    android: AndroidNotificationDetails('reminders', 'Reminders',
        channelDescription: 'Payments due tomorrow, money to take back, transfers that may be loans',
        importance: Importance.high,
        priority: Priority.high,
        icon: 'ic_notify'),
  );
  // its own channel, so it can be silenced in the phone's settings without losing the reminders
  static const _addedDetails = NotificationDetails(
    android: AndroidNotificationDetails('added', 'Payments added from SMS',
        channelDescription: 'Each UPI or bank payment that was added by itself',
        importance: Importance.high,
        priority: Priority.high,
        icon: 'ic_notify'),
  );
  static final _android =
      _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();

  static Future<void> init() async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      await _plugin.initialize(const InitializationSettings(android: AndroidInitializationSettings('ic_notify')),
          onDidReceiveNotificationResponse: (r) => tapped.value = r.payload);
      final launch = await _plugin.getNotificationAppLaunchDetails();
      if (launch?.didNotificationLaunchApp ?? false) tapped.value = launch!.notificationResponse?.payload;
      _ready = true;
    } catch (e) {
      debugPrint('notifications off: $e');
      return;
    }
    RegularPayments.list.addListener(_planSoon);
    Lends.list.addListener(_planSoon);
    Prefs.currency.addListener(_planSoon); // amounts are in the text
    Prefs.daily.addListener(_planSoon);
    expenses.addListener(_planSoon);
    _planSoon();
  }

  /// Android 13+ asks the user the first time; false if notifications are off.
  static Future<bool> _allowed() async =>
      (await _android?.areNotificationsEnabled() ?? false) ||
      (await _android?.requestNotificationsPermission() ?? false);

  static const _native = MethodChannel('spendscape/native');

  /// Whether this phone keeps closed apps from notifying until they're switched on in its own list (Infinix, Tecno,
  /// itel). It doesn't say if this app is on.
  static Future<bool> phoneBlocksClosedApps() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return false;
    try {
      return await _native.invokeMethod<bool>('hasAutoStart') ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Opens that list.
  static Future<void> openAutoStart() => _native.invokeMethod('openAutoStart');

  /// Shows one now. [key] picks its id, so the same key replaces instead of stacking. [added]: it's about a
  /// payment that was added by itself.
  static Future<void> show(String key, String title, String body, {String? payload, bool added = false}) async {
    try {
      if (!_ready || !await _allowed()) return;
      await _plugin.show(key.hashCode.abs() % 100000, title, body, added ? _addedDetails : _details,
          payload: payload);
    } catch (e) {
      debugPrint('notification not shown: $e');
    }
  }

  // Waits a second so a burst of changes (adding several due payments) is planned once.
  static void _planSoon() {
    _timer?.cancel();
    _timer = Timer(const Duration(seconds: 1), plan);
  }

  /// Drops every planned reminder and plans them again from the current lists.
  static Future<void> plan() async {
    if (!_ready) return;
    _timer?.cancel();
    final now = DateTime.now();
    final plan = <(Reminder, String?)>[
      for (final r in reminders(now, RegularPayments.list.value, Lends.list.value)) (r, null),
      if (ApiService().isAuthenticated) ...dailyChecks(now, Prefs.daily.value, expenses.value),
    ];
    try {
      for (final p in await _plugin.pendingNotificationRequests()) {
        await _plugin.cancel(p.id);
      }
      if (plan.isEmpty || !await _allowed()) return;
      // On the minute where Android allows it (12 does by itself, 14 only if switched on in its settings);
      // otherwise within the hour.
      final exact = await _android?.canScheduleExactNotifications() ?? false;
      final ids = reminderIds(plan.map((p) => p.$1.at));
      for (final (i, (r, payload)) in plan.indexed) {
        await _plugin.zonedSchedule(ids[i], r.title, r.body, tz.TZDateTime.from(r.at, tz.UTC), _details,
            payload: payload,
            androidScheduleMode:
                exact ? AndroidScheduleMode.exactAllowWhileIdle : AndroidScheduleMode.inexactAllowWhileIdle,
            uiLocalNotificationDateInterpretation: UILocalNotificationDateInterpretation.absoluteTime);
      }
    } catch (e) {
      debugPrint('reminders not planned: $e');
    }
  }
}
