import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:uuid/uuid.dart';

typedef PushApi =
    Future<void> Function(
      String server,
      String bearer,
      String method,
      String path,
      Map<String, dynamic> body,
    );

/// Only a device-scoped unsubscribe secret survives logout while a revoke is offline.
class DeviceCloudNotifications {
  DeviceCloudNotifications(this._send);
  final PushApi _send;
  static const _store = FlutterSecureStorage();
  static const _key = 'memowe.cloud-notifications.v1';
  static const _channel = MethodChannel('app.memowe/notifications');
  Map<String, dynamic>? _active;
  final _retired = <Map<String, dynamic>>[];
  bool _nativeCleanup = false;
  bool _loaded = false;
  String _owner = '';
  Future<void> _pending = Future.value();
  bool get enabled => _owner.isNotEmpty && _active?['owner'] == _owner;
  bool get cleanupPending => _retired.isNotEmpty || _nativeCleanup;
  bool get confirmed => enabled && _active?['confirmed'] == true;

  Future<void> _serial(Future<void> Function() fn) {
    final next = _pending.then((_) => fn());
    _pending = next.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return next;
  }

  Future<void> _save() => _store.write(
    key: _key,
    value: jsonEncode({
      'active': _active,
      'retired': _retired,
      'nativeCleanup': _nativeCleanup,
    }),
  );

  Map<String, dynamic> _proof(Map<String, dynamic> entry) => {
    'platform': entry['platform'],
    'provider': entry['provider'],
    'token': entry['token'],
    'revocation_key': entry['revocation_key'],
  };

  void _retire() {
    final active = _active;
    if (active == null) return;
    _retired.add({'server': active['server'], ..._proof(active)});
    _active = null;
    _nativeCleanup = true;
  }

  Future<void> _drain() async {
    if (_nativeCleanup && _active == null) {
      try {
        await _channel.invokeMethod<void>('revoke');
        _nativeCleanup = false;
      } catch (_) {
        // A platform or provider may be unavailable until the next launch.
      }
    }
    for (final old in _retired.toList()) {
      try {
        await _send(
          old['server'] as String,
          '',
          'POST',
          'devices/revoke',
          _proof(old),
        );
        _retired.remove(old);
      } catch (_) {
        // Keeping only this scoped proof makes offline logout recoverable.
      }
    }
    await _save();
  }

  Future<void> restore(String owner) {
    _owner = owner;
    return _serial(() async {
      if (!_loaded) {
        final encoded = await _store.read(key: _key);
        if (encoded != null) {
          final saved = jsonDecode(encoded) as Map<String, dynamic>;
          _active = saved['active'] as Map<String, dynamic>?;
          _retired.addAll(
            (saved['retired'] as List).cast<Map<String, dynamic>>(),
          );
          _nativeCleanup = saved['nativeCleanup'] == true;
        }
        _loaded = true;
      }
      if (_active != null && _active!['owner'] != _owner) {
        _retire();
        await _save();
      }
      if (cleanupPending) await _drain();
    });
  }

  Future<void> sync(
    String owner,
    String server,
    String bearer, {
    bool optIn = false,
  }) => _serial(() async {
    if (cleanupPending) await _drain();
    if (_owner != owner || owner.isEmpty || (!enabled && !optIn)) return;
    final device = await _channel.invokeMapMethod<String, String>('enable', {
      'requestPermission': optIn,
      'fcmAppId': const String.fromEnvironment('MEMOWE_FCM_APP_ID'),
      'fcmApiKey': const String.fromEnvironment('MEMOWE_FCM_API_KEY'),
      'fcmProjectId': const String.fromEnvironment('MEMOWE_FCM_PROJECT_ID'),
      'fcmSenderId': const String.fromEnvironment('MEMOWE_FCM_SENDER_ID'),
    });
    if (device == null || (device['token'] ?? '').isEmpty) {
      throw StateError('设备未取得推送令牌');
    }
    if (_owner != owner) {
      _nativeCleanup = true;
      await _save();
      return;
    }
    final same =
        _active?['token'] == device['token'] &&
        _active?['provider'] == device['provider'];
    if (same && confirmed) return;
    if (!same) {
      _retire();
      _active = {
        'owner': owner,
        'server': server,
        ...device,
        'confirmed': false,
        'revocation_key': const Uuid().v4(),
      };
      // The current native registration belongs to the new entry. Only retire the old server binding.
      _nativeCleanup = false;
      await _save();
    }
    final entry = _active!;
    await _send(server, bearer, 'POST', 'devices', _proof(entry));
    entry['confirmed'] = true;
    await _save();
    if (_retired.isNotEmpty) await _drain();
  });

  Future<void> disable({bool leave = false}) {
    if (leave) _owner = '';
    return _serial(() async {
      _retire();
      if (cleanupPending) {
        await _save();
        await _drain();
      }
    });
  }

  Future<void> retryCleanup() => _serial(() async {
    if (cleanupPending) await _drain();
  });
}
