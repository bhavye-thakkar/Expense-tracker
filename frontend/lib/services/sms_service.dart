import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';

class SmsMessage {
  final String id;
  final String address;
  final String body;
  final DateTime date;

  const SmsMessage({required this.id, required this.address, required this.body, required this.date});
}

/// Thin wrapper over the SMS calls of the `spendscape/native` channel in MainActivity.kt (Android only).
class SmsService {
  static const _channel = MethodChannel('spendscape/native');

  static bool get _supported => !kIsWeb && Platform.isAndroid;

  static Future<bool> hasPermission() async =>
      _supported && (await _channel.invokeMethod<bool>('hasPermission') ?? false);

  static Future<bool> requestPermission() async =>
      _supported && (await _channel.invokeMethod<bool>('requestPermission') ?? false);

  /// Inbox messages newer than [since], newest first. Throws PlatformException
  /// (code PERMISSION_DENIED) on Android if READ_SMS isn't granted.
  static Future<List<SmsMessage>> readInbox({DateTime? since, int limit = 300}) async {
    if (!_supported) return const [];
    final rows = await _channel.invokeListMethod<Map>('readInbox', {
      'sinceMillis': since?.millisecondsSinceEpoch ?? 0,
      'limit': limit,
    });
    return [
      for (final r in rows ?? const <Map>[])
        SmsMessage(
          id: r['id'].toString(),
          address: (r['address'] as String?) ?? '',
          body: (r['body'] as String?) ?? '',
          date: DateTime.fromMillisecondsSinceEpoch((r['date'] as num).toInt()),
        ),
    ];
  }
}
