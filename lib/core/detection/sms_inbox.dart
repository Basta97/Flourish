import 'dart:io' show Platform;

import 'package:flutter/services.dart';

import 'detection_bridge.dart';
import 'parsed_payment.dart';

/// What the person answered when asked to let Flourish read messages.
enum SmsAccess {
  granted,
  denied,

  /// Turned off for good ("Don't ask again"); only app settings can allow it.
  blocked,
}

/// Past text messages on an Android phone. The native side returns only
/// messages that look like payments (an amount next to a currency, no
/// one-time code), never chats.
abstract class SmsInbox {
  /// Whether this device can read messages at all (Android only).
  bool get supported;
  Future<bool> granted();
  Future<SmsAccess> request();

  /// Payment-like messages received since [since], oldest first.
  Future<List<RawMessage>> read(DateTime since);
  Future<void> openAppSettings();
}

class MethodChannelSmsInbox implements SmsInbox {
  static const _channel = MethodChannel('flourish/detection');

  @override
  bool get supported => Platform.isAndroid;

  @override
  Future<bool> granted() async =>
      supported && (await _channel.invokeMethod<bool>('smsGranted') ?? false);

  @override
  Future<SmsAccess> request() async {
    if (!supported) return SmsAccess.denied;
    final answer = await _channel.invokeMethod<String>('requestSms');
    return SmsAccess.values.firstWhere(
      (a) => a.name == answer,
      orElse: () => SmsAccess.denied,
    );
  }

  @override
  Future<List<RawMessage>> read(DateTime since) async {
    if (!supported) return const [];
    final rows =
        await _channel.invokeMethod<List<Object?>>(
          'readSms',
          since.millisecondsSinceEpoch,
        ) ??
        const [];
    return [
      for (final r in rows)
        if (r is Map) QueuedMessage.fromMap(r).message,
    ];
  }

  @override
  Future<void> openAppSettings() => _channel.invokeMethod('openAppSettings');
}
