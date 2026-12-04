import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:memowe/cloud_notifications.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('app.memowe/notifications');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test(
    'opt-in persists, startup refresh can rotate a token without prompting, and logout drops bearer',
    () async {
      var device = 'original';
      final native = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        native.add(call);
        if (call.method == 'enable') {
          return {'platform': 'android', 'provider': 'fcm', 'token': device};
        }
        return null;
      });
      final calls = <List<dynamic>>[];
      var offline = false;
      Future<void> send(
        String server,
        String bearer,
        String method,
        String path,
        Map<String, dynamic> body,
      ) async {
        calls.add([bearer, path, Map.of(body)]);
        if (offline) throw StateError('offline');
      }

      final initial = DeviceCloudNotifications(send);
      await initial.restore('A');
      await initial.sync('A', 'https://m.test', 'login-a');
      expect(native, isEmpty);
      await initial.sync('A', 'https://m.test', 'login-a', optIn: true);
      expect(initial.confirmed, isTrue);
      final firstKey = calls.last[2]['revocation_key'];
      final reloaded = DeviceCloudNotifications(send);
      await reloaded.restore('A');
      device = 'rotated';
      await reloaded.sync('A', 'https://m.test', 'login-a');
      expect(native.last.arguments['requestPermission'], isFalse);
      expect(calls.last[0], '');
      expect(calls.last[1], 'devices/revoke');
      expect(calls.last[2]['revocation_key'], firstKey);
      final secondKey = calls[calls.length - 2][2]['revocation_key'];
      expect(secondKey, isNot(firstKey));
      offline = true;
      await reloaded.disable(leave: true);
      expect(reloaded.enabled, isFalse);
      expect(reloaded.cleanupPending, isTrue);
      expect(native.last.method, 'revoke');
      final storage = await const FlutterSecureStorage().readAll();
      expect(storage.values.join(' '), isNot(contains('login-a')));
      offline = false;
      final reopened = DeviceCloudNotifications(send);
      await reopened.restore('');
      expect(reopened.cleanupPending, isFalse);
      expect(calls.last[0], '');
      expect(calls.last[2]['revocation_key'], secondKey);
      await reopened.restore('B');
      await reopened.sync('B', 'https://m.test', 'other-login');
      expect(reopened.enabled, isFalse);
    },
  );

  test(
    'logout with a pending system prompt cannot bind the token to the next member',
    () async {
      final started = Completer<void>();
      final finish = Completer<void>();
      final methods = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        methods.add(call.method);
        if (call.method == 'enable') {
          started.complete();
          await finish.future;
          return {'platform': 'ios', 'provider': 'apns', 'token': 'one'};
        }
        return null;
      });
      final calls = <String>[];
      final cloud = DeviceCloudNotifications(
        (server, bearer, method, path, body) async => calls.add(path),
      );
      await cloud.restore('old');
      final attempt = cloud.sync(
        'old',
        'https://m.test',
        'old-token',
        optIn: true,
      );
      await started.future;
      final leave = cloud.disable(leave: true);
      finish.complete();
      await Future.wait([attempt, leave]);
      expect(calls, isEmpty);
      expect(methods, ['enable', 'revoke']);
      expect(cloud.enabled, isFalse);
    },
  );

  test(
    'uncertain registration outcome still has a usable deletion proof',
    () async {
      messenger.setMockMethodCallHandler(
        channel,
        (call) async => call.method == 'enable'
            ? {'platform': 'android', 'provider': 'fcm', 'token': 'token'}
            : null,
      );
      final proofs = <String>[];
      final cloud = DeviceCloudNotifications((
        server,
        bearer,
        method,
        path,
        body,
      ) async {
        proofs.add(body['revocation_key']);
        if (path == 'devices') throw StateError('server response lost');
      });
      await cloud.restore('a');
      await expectLater(
        cloud.sync('a', 'https://m.test', 'login', optIn: true),
        throwsStateError,
      );
      expect(cloud.confirmed, isFalse);
      await cloud.disable();
      expect(proofs.length, 2);
      expect(proofs[0], proofs[1]);
    },
  );
}
