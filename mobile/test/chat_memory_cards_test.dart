// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:memowe/app.dart';
import 'package:memowe/store.dart';

class _CardStore extends MemoweStore {
  _CardStore() {
    ready = true;
    token = 'local-test';
  }
  @override
  Json get me => {'id': 'a', 'name': '小青'};
  @override
  List<Json> get members => [
    me,
    {'id': 'b', 'name': '小橘'},
  ];
  @override
  final messages = <Json>[];
  @override
  final activities = <Json>[];
  Json get card => messages.single['memory_card'] as Json;
  final lines = <Json>[];
  @override
  Future<String> createMemoryCard(
    String id,
    String prompt,
    String date, {
    String? activityId,
  }) async {
    messages.add({
      'id': id,
      'text': prompt,
      'author_id': 'a',
      'memory_card': {
        'id': id,
        'prompt': prompt,
        'date': date,
        'count': 0,
        'answers': lines,
      },
    });
    notifyListeners();
    return id;
  }

  @override
  Future<void> answerMemoryCard(String id, String text) async {
    lines.add({'author_id': 'a', 'text': text});
    card['count'] = lines.length;
    notifyListeners();
  }

  @override
  Future<void> withdrawMemoryCardAnswer(String id) async {
    lines.removeWhere((row) => row['author_id'] == 'a');
    card['count'] = lines.length;
    notifyListeners();
  }

  void partnerReplies() {
    lines.add({'author_id': 'b', 'text': '你帮我拿着风筝。'});
    card['count'] = lines.length;
    notifyListeners();
  }

  @override
  Future<String> collectMemoryCard(String id, String title) async {
    card['journal_id'] = 'journal';
    activities.add({
      'id': 'journal',
      'title': title,
      'status': 'journal',
      'date': '2026-05-04',
      'author_id': 'a',
      'contributions': lines,
    });
    notifyListeners();
    return 'journal';
  }
}

void main() {
  testWidgets(
    'chat card waits for both signatures and accepts a hand-written title',
    (t) async {
      await t.binding.setSurfaceSize(const Size(393, 852));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final store = _CardStore();
      await t.pumpWidget(MemoweApp(store: store));
      await t.pumpAndSettle();
      Future<void> tap(Finder finder) async {
        await t.ensureVisible(finder);
        await t.tap(finder);
        await t.pumpAndSettle();
      }

      await tap(find.byType(NavigationDestination).at(3));
      await tap(find.byKey(const ValueKey('settings-entry')));
      await tap(find.byKey(const ValueKey('chat-plugins-entry')));
      await tap(find.text('双人回忆卡'));
      await t.enterText(find.byType(TextField), '风最大的那天，你记得什么？');
      await tap(find.text('发到聊天'));
      await t.enterText(find.byType(TextField), '那只风筝打了个转。');
      await t.pump();
      await tap(find.text('封存我的一句话'));
      expect(find.text('你的回忆已封存，等对方写好就能揭晓。'), findsOneWidget);
      expect(find.text('把这两句发给 AI 起名'), findsNothing);
      await tap(find.byType(BackButton));
      expect(
        t.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
        0,
      );
      await tap(find.text('双人回忆卡'));
      store.partnerReplies();
      await t.pumpAndSettle();
      expect(find.text('你帮我拿着风筝。'), findsOneWidget);
      expect(find.text('那只风筝打了个转。'), findsOneWidget);
      expect(find.text('把这两句发给 AI 起名'), findsNothing);
      await t.enterText(find.byType(TextField).last, '风筝飞起来的下午');
      await t.pump();
      expect(store.activities, isEmpty);
      await tap(find.text('把两句原话收藏到记恋'));
      expect(store.activities.single['title'], '风筝飞起来的下午');
      await tap(find.text('打开双人手记'));
      expect(find.text('手记'), findsOneWidget);
      expect(find.text('你帮我拿着风筝。'), findsOneWidget);
      expect(find.text('那只风筝打了个转。'), findsOneWidget);
      await tap(find.byType(BackButton));
      await tap(find.text('收回我的一句话'));
      await tap(find.text('确认'));
      expect(find.text('那只风筝打了个转。'), findsNothing);
      expect(find.text('你帮我拿着风筝。'), findsOneWidget);
      expect(find.text('封存我的一句话'), findsNothing);
      await tap(find.text('打开双人手记'));
      expect(find.text('那只风筝打了个转。'), findsNothing);
      expect(find.text('你帮我拿着风筝。'), findsOneWidget);
    },
  );
}
