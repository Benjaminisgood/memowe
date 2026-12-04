import 'package:flutter/services.dart';

class MemoweNotifications {
  static const _channel = MethodChannel('app.memowe/notifications');

  static Future<Map<String, String>> enable([Map<String, String> config = const {}]) async {
    return await _channel.invokeMapMethod<String, String>('enable', config) ?? {};
  }

  static Future<void> revoke() => _channel.invokeMethod<void>('revoke');
}
