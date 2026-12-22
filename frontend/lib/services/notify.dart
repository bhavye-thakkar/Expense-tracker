import 'dart:async';
import 'dart:io' show Platform;
import 'dart:math' show Random;

import 'package:flutter/foundation.dart';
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

/// "Spent any cash today?", once a day for the next 14 days, each at its own random time from 5 to 9:30 pm:
/// late enough that most of the day's cash is spent. Banks text about UPI and cards, but nobody about cash.
/// Today's says what [expenses] already has in cash.
// ponytail: the random time comes from the date, so planning again (it happens often) can't move today's and ask
// twice. Stops 14 days after the app was last opened.
List<Reminder> cashChecks(DateTime now, Iterable<Expense> expenses) {
  final out = <Reminder>[];
  for (var d = 0; d < 14; d++) {
    final day = DateTime(now.year, now.month, now.day + d);
    final at = DateTime(day.year, day.month, day.day, 17,
        Random(day.year * 10000 + day.month * 100 + day.day).nextInt(271));
    if (!at.isAfter(now)) continue;
    final cash = expenses
        .where((e) =>
            e.paymentMethod == 'Cash' &&
            (e.date.year, e.date.month, e.date.day) == (day.year, day.month, day.day))
        .fold(0.0, (s, e) => s + e.amount);
    out.add((
      at: at,
      title: 'Spent any cash today?',
      body: cash > 0
          ? 'You\'ve added ${money(cash)} in cash so far. Tap to add more.'
          : 'Tap to add it. Nothing in cash? Just swipe this away.',
    ));
  }
  return out;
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

  /// The user's expenses as last loaded, for the daily cash question.
  static final expenses = ValueNotifier<List<Expense>>([]);
  static const _planned = 100000; // ids of planned reminders; ids below this are for ones shown at once

  /// Payload of the notification the user tapped, for the app to act on; set it back to null once handled.
  static final tapped = ValueNotifier<String?>(null);

  static const _details = NotificationDetails(
    android: AndroidNotificationDetails('reminders', 'Reminders',
        channelDescription: 'Payments due tomorrow, money to take back, transfers that may be loans',
        importance: Importance.high,
        priority: Priority.high,
        icon: 'ic_notify'),
  );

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
    Prefs.cashCheck.addListener(_planSoon);
    expenses.addListener(_planSoon);
    _planSoon();
  }

  /// Android 13+ asks the user the first time; false if notifications are off.
  static Future<bool> _allowed() async =>
      await _plugin
          .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
          ?.requestNotificationsPermission() ??
      false;

  /// Shows one now. [key] picks its id, so the same key replaces instead of stacking.
  static Future<void> show(String key, String title, String body, {String? payload}) async {
    if (!_ready || !await _allowed()) return;
    await _plugin.show(key.hashCode.abs() % _planned, title, body, _details, payload: payload);
  }

  // Waits a second so a burst of changes (adding several due payments) is planned once.
  static void _planSoon() {
    _timer?.cancel();
    _timer = Timer(const Duration(seconds: 1), _plan);
  }

  /// Drops every planned reminder and plans them again from the current lists.
  static Future<void> _plan() async {
    final now = DateTime.now();
    final plan = <(Reminder, String?)>[
      for (final r in reminders(now, RegularPayments.list.value, Lends.list.value)) (r, null),
      if (Prefs.cashCheck.value && ApiService().isAuthenticated)
        for (final r in cashChecks(now, expenses.value)) (r, cashPayload),
    ];
    try {
      for (final p in await _plugin.pendingNotificationRequests()) {
        await _plugin.cancel(p.id);
      }
      if (plan.isEmpty || !await _allowed()) return;
      for (final (i, (r, payload)) in plan.indexed) {
        await _plugin.zonedSchedule(_planned + i, r.title, r.body, tz.TZDateTime.from(r.at, tz.UTC), _details,
            payload: payload,
            androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle, // no exact-alarm permission needed
            uiLocalNotificationDateInterpretation: UILocalNotificationDateInterpretation.absoluteTime);
      }
    } catch (e) {
      debugPrint('reminders not planned: $e');
    }
  }
}
