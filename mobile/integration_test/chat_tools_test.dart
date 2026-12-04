import 'dart:convert';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:integration_test/integration_test.dart';
import 'package:memowe/app.dart';
import 'package:memowe/store.dart';
import 'package:uuid/uuid.dart';
import 'package:webview_flutter/webview_flutter.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  const server = String.fromEnvironment('MEMOWE_TEST_CHAT_SERVER');
  testWidgets(
    'two members address one agent and review its actions in chat',
    (t) async {
      final store = MemoweStore();
      await store.initialize();
      expect(store.ready, isTrue, reason: store.error);
      expect(
        store.token.isEmpty,
        isTrue,
        reason: 'Use a disposable simulator.',
      );
      await store.pair(server, '海盐');
      final join = await http.post(
        Uri.parse('$server/api/join'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'name': '小满', 'invite': store.invite}),
      );
      expect(join.statusCode, 200);
      final headers = {
        'Authorization':
            'Bearer ${jsonDecode(utf8.decode(join.bodyBytes))['token']}',
        'Content-Type': 'application/json',
      };
      Future<Json> peer(String method, String path, [Json? body]) async {
        final req = http.Request(method, Uri.parse('$server/api/$path'))
          ..headers.addAll(headers);
        if (body != null) req.body = jsonEncode(body);
        final res = await http.Response.fromStream(await req.send());
        expect(res.statusCode, 200, reason: utf8.decode(res.bodyBytes));
        return jsonDecode(utf8.decode(res.bodyBytes)) as Json;
      }

      Future<Json> responseTo(String prompt, String status) async {
        final deadline = DateTime.now().add(const Duration(seconds: 90));
        String last = '';
        while (DateTime.now().isBefore(deadline)) {
          await store.refresh();
          await t.pump(const Duration(milliseconds: 100));
          final source = store.messages
              .where((m) => m['text'] == prompt)
              .firstOrNull;
          final row = store.messages
              .where(
                (m) =>
                    m['role'] == 'assistant' && m['reply_id'] == source?['id'],
              )
              .firstOrNull;
          if (row != null) {
            last = row['agent_card']['status'];
            if (last == status) return row;
            if (last == 'failed' || last == 'stale') {
              fail(row['text'].toString());
            }
          }
          await Future<void>.delayed(const Duration(milliseconds: 150));
        }
        throw StateError(
          'Expected $status, last state was $last. ${store.error}',
        );
      }

      Future<void> tap(Finder target) async {
        await t.ensureVisible(target);
        await t.tap(target);
        await t.pumpAndSettle();
      }

      Future<void> waitFor(bool Function() ready) async {
        final deadline = DateTime.now().add(const Duration(seconds: 15));
        while (!ready() && DateTime.now().isBefore(deadline)) {
          await t.pump(const Duration(milliseconds: 100));
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
        expect(ready(), isTrue, reason: store.error);
      }

      Future<void> sendText(String text) async {
        final composer = find.byKey(const ValueKey('chat-composer'));
        final submit = find.byKey(const ValueKey('chat-composer-submit'));
        await waitFor(() => t.widget<IconButton>(submit).onPressed != null);
        await t.tap(composer);
        await t.pumpAndSettle();
        await t.enterText(composer, text);
        expect(t.widget<TextField>(composer).controller!.text, text);
        await t.tap(submit);
        await t.pumpAndSettle();
        await waitFor(() => store.messages.any((m) => m['text'] == text));
        FocusManager.instance.primaryFocus?.unfocus();
        await t.pumpAndSettle();
      }

      Future<String> approve(Json msg) async {
        final id = msg['agent_card']['id'] as String;
        await tap(find.byKey(ValueKey('agent-approve-$id')));
        final before = await peer('GET', 'state');
        final single = (before['messages'] as List).singleWhere(
          (m) => m['id'] == id,
        )['agent_card'];
        expect(single['status'], 'review');
        expect(single['result_id'], isNull);
        expect(single['approved_by'], [store.me['id']]);
        await peer('POST', 'chat/agent/cards/$id/review', {
          'decision': 'approve',
          'revision': single['revision'],
        });
        await store.refresh();
        await t.pumpAndSettle();
        return store.messages.singleWhere(
              (m) => m['id'] == id,
            )['agent_card']['result_id']
            as String;
      }

      await store.refresh();
      final peerId = (await peer('GET', 'state'))['me']['id'];
      await t.pumpWidget(MemoweApp(store: store));
      await t.pumpAndSettle();
      await sendText('草莓蛋糕上还有两颗草莓。');
      await store.createSticker('碰个杯', 'cheer');
      final sticker = store.stickers.singleWhere((s) => s['caption'] == '碰个杯');
      await store.send('', stickerId: sticker['id']);
      await store.refresh();
      final ordinary = store.messages.singleWhere(
        (m) => m['text'] == '草莓蛋糕上还有两颗草莓。',
      );
      await store.setMessageReaction(ordinary['id'], sticker['id']);
      expect(store.messages.where((m) => m['role'] == 'assistant'), isEmpty);
      expect(find.byKey(const ValueKey('settings-agent-name')), findsNothing);
      await tap(find.byKey(const ValueKey('settings-entry')));
      await tap(find.byKey(const ValueKey('settings-chat')));
      await tap(find.byKey(const ValueKey('settings-agent-name')));
      await t.enterText(find.byKey(const ValueKey('agent-name-input')), '小芽');
      await tap(find.byKey(const ValueKey('agent-name-save')));
      await waitFor(() => store.agentName == '小芽');
      expect((await peer('GET', 'state'))['agent_name'], '小芽');
      await tap(find.byType(BackButton));
      await tap(find.byType(BackButton));

      const forgotten = '帮我们约好 12 月 6 日下午三点去银杏桥看日落。';
      const first = '@小芽 $forgotten';
      await sendText(forgotten);
      await waitFor(
        () => store.messages.any(
          (m) => m['text'] == forgotten && m['pending'] != true,
        ),
      );
      final source = store.messages.singleWhere((m) => m['text'] == forgotten);
      expect(store.messages.where((m) => m['role'] == 'assistant'), isEmpty);
      await t.ensureVisible(find.text(forgotten));
      await t.longPress(find.text(forgotten));
      await t.pumpAndSettle();
      await tap(find.text('编辑消息'));
      final composer = find.byKey(const ValueKey('chat-composer'));
      expect(t.widget<TextField>(composer).controller!.text, forgotten);
      await t.enterText(composer, first);
      FocusManager.instance.primaryFocus?.unfocus();
      await t.pumpAndSettle();
      await tap(find.byTooltip('保存编辑'));
      final proposal = await responseTo(first, 'review');
      final edited = store.messages.singleWhere((m) => m['id'] == source['id']);
      expect(edited['edit_version'], 1);
      expect(edited['created_at'], source['created_at']);
      expect(proposal['reply_id'], source['id']);
      expect(proposal['author_id'], isNull);
      expect(proposal['agent_card']['tool'], 'new_plan');
      expect(proposal['agent_card']['requester_id'], store.me['id']);
      expect(store.activities, isEmpty);
      final planId = await approve(proposal);
      expect(
        store.activities.singleWhere((a) => a['id'] == planId)['status'],
        'planned',
      );

      const change = '@AI 把银杏桥看日落的约定改成 12 月 7 日下午四点。';
      await peer('POST', 'messages', {'id': const Uuid().v4(), 'text': change});
      final edit = await responseTo(change, 'review');
      expect(edit['agent_card']['tool'], 'edit_plan');
      expect(edit['agent_card']['requester_id'], peerId);
      await tap(find.byKey(ValueKey("agent-decline-${edit['id']}")));
      final original = store.activities.singleWhere((a) => a['id'] == planId);
      expect(original['date'], endsWith('-12-06'));
      expect(
        store.messages.singleWhere(
          (m) => m['id'] == edit['id'],
        )['agent_card']['status'],
        'declined',
      );

      const journal = '@AI 把刚才关于草莓蛋糕的聊天写成一篇手记。';
      await sendText(journal);
      final journalId = await approve(await responseTo(journal, 'review'));
      expect(
        store.activities.singleWhere((a) => a['id'] == journalId)['status'],
        'journal',
      );
      final hits = await store.searchMemories('草莓');
      expect(hits, isNotEmpty);
      await store.shareMemorySource(hits.first);

      const exhibit = '@AI 请把那个草莓蛋糕做成模型，陈列在纪念馆。';
      await sendText(exhibit);
      final exhibitId = await approve(await responseTo(exhibit, 'review'));
      final model = store.venueExhibits.singleWhere(
        (e) => e['id'] == exhibitId,
      )['model'];
      final raw = await http.get(
        Uri.parse('$server/api/venues/exhibits/$exhibitId/model'),
        headers: headers,
      );
      expect(raw.statusCode, 200);
      expect(utf8.decode(raw.bodyBytes.take(4).toList()), 'glTF');
      await tap(find.text('查看展品').first);
      final view = t.widget<WebViewWidget>(find.byType(WebViewWidget));
      final controller = WebViewController.fromPlatform(
        view.platform.params.controller,
      );
      final deadline = DateTime.now().add(const Duration(seconds: 40));
      var loaded = false;
      while (!loaded && DateTime.now().isBefore(deadline)) {
        await t.pump(const Duration(milliseconds: 200));
        loaded =
            await controller.runJavaScriptReturningResult('''
        (() => { const scene = window.memoweVenueState?.();
          return Boolean(scene?.ready && scene.selected === ${jsonEncode(exhibitId)} &&
            scene.items.some(item => item.id === ${jsonEncode(exhibitId)} && item.modelLoaded &&
            item.modelKey === ${jsonEncode("exhibit-${model['sha256']}")})); })()
      ''') ==
            true;
      }
      expect(loaded, isTrue);
      await t.pumpWidget(const SizedBox.shrink());
      await store.logout();
      store.dispose();
    },
    skip: server.isEmpty,
    timeout: const Timeout(Duration(minutes: 8)),
  );
}
