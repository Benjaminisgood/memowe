import 'dart:convert';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:integration_test/integration_test.dart';
import 'package:memowe/app.dart';
import 'package:memowe/store.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  const server = String.fromEnvironment('MEMOWE_TEST_JOURNAL_SERVER');
  testWidgets(
    'write from 记恋 and verify each audience from a second account',
    (t) async {
      final store = MemoweStore();
      await store.initialize();
      expect(store.ready, isTrue, reason: store.error);
      expect(
        store.token,
        isEmpty,
        reason: 'Use a disposable simulator and an isolated server.',
      );
      await store.pair(server, '日记作者');
      final join = await http.post(
        Uri.parse('$server/api/join'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'name': '另一位居民', 'invite': store.invite}),
      );
      expect(join.statusCode, 200, reason: join.body);
      final peer =
          (jsonDecode(utf8.decode(join.bodyBytes)) as Json)['token'] as String;
      Future<http.Response> asMember(String path, String token) => http.get(
        Uri.parse('$server/api/$path'),
        headers: {'Authorization': 'Bearer $token'},
      );
      Future<Json> get(String path, String token) async {
        final result = await asMember(path, token);
        expect(result.statusCode, 200, reason: result.body);
        return jsonDecode(utf8.decode(result.bodyBytes)) as Json;
      }

      await store.refresh();
      await t.pumpWidget(MemoweApp(store: store));
      Future<void> until(Finder finder) async {
        final end = DateTime.now().add(const Duration(seconds: 25));
        while (finder.evaluate().isEmpty && DateTime.now().isBefore(end)) {
          await Future<void>.delayed(const Duration(milliseconds: 100));
          await t.pump();
        }
        expect(finder, findsAtLeastNWidgets(1));
      }

      Future<void> tap(Finder finder) async {
        await until(finder);
        await t.ensureVisible(finder.last);
        await t.tap(finder.last);
        await t.pumpAndSettle();
      }

      await tap(find.text('记恋'));
      final title = find.byKey(const ValueKey('journal-title')),
          body = find.byKey(const ValueKey('journal-body')),
          audience = find.byKey(const ValueKey('journal-visibility'));
      const privateTitle = '抽屉里的小纸条', privateBody = '秘密正文保存在我自己的手记里。';
      const sharedTitle = '雨后的河岸', sharedBody = '我们坐在长椅上等彩虹，多等了五分钟。';

      Future<void> write(
        String heading,
        String contents, {
        required bool share,
      }) async {
        await tap(find.byTooltip('写手记'));
        expect(
          find.descendant(of: audience, matching: find.text('仅自己可见')),
          findsOneWidget,
        );
        expect(find.text('已约定'), findsNothing);
        expect(find.text('同行'), findsNothing);
        await t.enterText(title, heading);
        await t.enterText(body, contents);
        if (share) {
          await tap(audience);
          await tap(find.widgetWithText(ListTile, '两人可见'));
        }
        await tap(find.byKey(const ValueKey('journal-save')));
        await until(find.byTooltip('写手记'));
        await until(find.text(heading));
      }

      await write(privateTitle, privateBody, share: false);
      final mine = await get('private-journals', store.token);
      final ownEntry = (mine['entries'] as List).cast<Json>().single;
      expect(ownEntry['body'], privateBody);
      expect((await get('private-journals', peer))['entries'], isEmpty);
      expect(
        (await asMember('private-journals/${ownEntry['id']}', peer)).statusCode,
        404,
      );
      final partnerBefore = jsonEncode(await get('state', peer));
      expect(partnerBefore, isNot(contains(privateTitle)));
      expect(partnerBefore, isNot(contains(privateBody)));
      await tap(find.text(privateTitle));
      await until(find.text(privateBody));
      await tap(find.byType(BackButton));

      await write(sharedTitle, sharedBody, share: true);
      await store.refresh();
      final partnerAfter = await get('state', peer);
      final shared = (partnerAfter['activities'] as List)
          .cast<Json>()
          .singleWhere((e) => e['title'] == sharedTitle);
      expect(shared['body'], sharedBody);
      expect(shared['status'], 'journal');
      expect(partnerAfter['messages'], isEmpty);
      expect(jsonEncode(partnerAfter), isNot(contains(privateBody)));
      expect((await get('private-journals', peer))['entries'], isEmpty);
    },
    skip: server.isEmpty,
    timeout: const Timeout(Duration(minutes: 5)),
  );
}
