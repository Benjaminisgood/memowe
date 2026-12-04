import 'dart:convert';

// Compatible with the project's supported Flutter versions.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:integration_test/integration_test.dart';
import 'package:memowe/app.dart';
import 'package:memowe/store.dart';
import 'package:uuid/uuid.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  const server = String.fromEnvironment('MEMOWE_TEST_SERVER');
  const useSecondDevice = bool.fromEnvironment('MEMOWE_TEST_SECOND_DEVICE');

  testWidgets(
    'two members find the same outing from their chat and timeline',
    (tester) async {
      final store = MemoweStore();
      await store.initialize();
      expect(store.ready, isTrue, reason: store.error);
      expect(store.token, isEmpty, reason: 'Use a fresh disposable simulator.');
      await tester.pumpWidget(MemoweApp(store: store));
      final fields = find.byType(TextField);
      await tester.enterText(fields.at(0), server);
      await tester.enterText(fields.at(1), '海盐');
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      final create = find.text('创建并获取邀请码');
      await tester.scrollUntilVisible(
        create,
        180,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(create);
      await tester.tap(create);
      Future<void> until(bool Function() predicate, {int seconds = 35}) async {
        final limit = DateTime.now().add(Duration(seconds: seconds));
        while (!predicate() && DateTime.now().isBefore(limit)) {
          await tester.pump(const Duration(milliseconds: 200));
        }
        expect(predicate(), isTrue, reason: store.error);
      }

      await until(() => store.invite != null);
      expect(find.byKey(const ValueKey('chat-composer')), findsOneWidget);
      final client = http.Client();
      addTearDown(client.close);
      Future<Json> post(String path, Json body, [String? token]) async {
        final reply = await client.post(
          Uri.parse('$server/api/$path'),
          headers: {
            'Content-Type': 'application/json',
            if (token != null) 'Authorization': 'Bearer $token',
          },
          body: jsonEncode(body),
        );
        expect(reply.statusCode, inInclusiveRange(200, 299));
        return jsonDecode(utf8.decode(reply.bodyBytes)) as Json;
      }

      const title = '一起去河边看日落';
      final id = await store.saveActivity({
        'title': title,
        'places': ['河边公园'],
        'date': '2026-05-18',
        'status': 'done',
        'people': [
          {'name': '阿宁', 'role': '推荐'},
        ],
      });
      await store.contribute(id, '那天晚霞是粉色的');
      await store.send('河边的那次散步记好了', activityId: id);
      await store.refresh();
      expect(store.error, isEmpty);
      if (!useSecondDevice) {
        final peer = await post('join', {'name': '云朵', 'invite': store.invite});
        await post('activities/$id/contributions', {
          'id': const Uuid().v4(),
          'text': '散步回家时闻到了桂花。',
        }, peer['token'] as String);
      }
      // The second-device variant waits for a human or UI driver on the other OS.
      await until(
        () => store.members.length == 2,
        seconds: useSecondDevice ? 300 : 35,
      );
      await until(
        () => store.activities.any(
          (e) => e['id'] == id && (e['contributions'] as List).length >= 2,
        ),
        seconds: useSecondDevice ? 300 : 35,
      );
      await tester.tap(find.byType(NavigationDestination).at(2));
      await tester.pumpAndSettle();
      expect(find.text(title), findsOneWidget);
      await tester.tap(find.text(title));
      await tester.pumpAndSettle();
      expect(find.textContaining('那天晚霞是粉色的'), findsWidgets);
    },
    skip: server.isEmpty,
    timeout: const Timeout(Duration(minutes: 12)),
  );
}
