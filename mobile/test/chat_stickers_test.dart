// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:memowe/app.dart';
import 'package:memowe/store.dart';

class _PairChatStore extends MemoweStore {
  _PairChatStore() {
    ready = true;
    token = 'widget';
  }

  @override
  Json get me => {'id': 'a', 'name': '青'};

  @override
  List<Json> get members => [
    me,
    {'id': 'b', 'name': '冬'},
  ];

  @override
  final stickers = <Json>[
    {'id': 'hug', 'caption': '抱抱充电', 'style': 'hug'},
  ];

  @override
  final messages = <Json>[];

  @override
  Future<void> setMessageReaction(String messageId, String? stickerId) async {
    final message = messages.singleWhere((m) => m['id'] == messageId);
    final reactions = List<Json>.from(message['reactions'] ?? [])
      ..removeWhere((r) => r['author_id'] == me['id']);
    if (stickerId != null) {
      reactions.add({'author_id': me['id'], 'sticker_id': stickerId});
    }
    message['reactions'] = reactions;
    notifyListeners();
  }

  @override
  Future<void> createSticker(
    String caption,
    String style, {
    String? assetId,
  }) async {
    stickers.add({
      'id': 'new',
      'style': style,
      'caption': caption,
      'asset_id': assetId,
      'author_id': 'a',
    });
    notifyListeners();
  }

  @override
  Future<void> send(
    String text, {
    String? activityId,
    String? assetId,
    String? replyId,
    String? stickerId,
  }) async {
    messages.add({
      'id': 'message',
      'sticker_id': stickerId,
      'text': text,
      'created_at': '2026-05-01T14:05:00Z',
      'author_id': 'a',
    });
    notifyListeners();
  }
}

void main() {
  testWidgets('长按在原消息贴表情，点自己的回应可换或收回，对方的回应保留', (t) async {
    await t.binding.setSurfaceSize(const Size(393, 852));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final store = _PairChatStore();
    store.stickers.add({
      'id': 'ours',
      'caption': '碰个杯',
      'style': 'cheer',
      'author_id': 'b',
    });
    store.messages.add({
      'id': 'm',
      'author_id': 'b',
      'text': '终于下班了',
      'reactions': [
        {'author_id': 'b', 'sticker_id': 'hug'},
      ],
    });
    await t.pumpWidget(MemoweApp(store: store));
    await t.pumpAndSettle();

    Future<void> tap(String label) async {
      await t.tap(find.text(label));
      await t.pumpAndSettle();
    }

    await t.longPress(find.text('终于下班了'));
    await t.pumpAndSettle();
    await tap('贴表情回应');
    await tap('碰个杯');
    expect(find.text('我 · 碰个杯'), findsOneWidget);
    expect(find.text('冬 · 抱抱充电'), findsOneWidget);
    await tap('我 · 碰个杯');
    await t.tap(find.bySemanticsLabel('贴上表情，抱抱充电'));
    await t.pumpAndSettle();
    expect(find.text('我 · 碰个杯'), findsNothing);
    await tap('我 · 抱抱充电');
    await tap('收回我的表情');
    expect(find.text('我 · 抱抱充电'), findsNothing);
    expect(find.text('冬 · 抱抱充电'), findsOneWidget);
    expect(store.messages, hasLength(1));
  });

  testWidgets('自制表情存入共同收藏，点选单独发送并保留文字草稿', (tester) async {
    await tester.binding.setSurfaceSize(const Size(393, 852));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final store = _PairChatStore();
    await tester.pumpWidget(MemoweApp(store: store));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '草稿还在');
    await tester.tap(find.byTooltip('双人表情'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('自制表情'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, '加入双人表情'))
          .onPressed,
      isNull,
    );
    await tester.tap(find.text('晚安'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '月亮给我们留灯');
    await tester.pump();
    await tester.tap(find.text('加入双人表情'));
    await tester.pumpAndSettle();
    expect(store.stickers.length, 2);
    expect(store.stickers.last['style'], 'night');
    expect(store.messages, isEmpty);
    await tester.tap(find.text('月亮给我们留灯'));
    await tester.pumpAndSettle();
    expect(store.messages.single['sticker_id'], 'new');
    expect(store.messages.single['text'], '');
    expect(find.text('月亮给我们留灯'), findsOneWidget);
    expect(find.text('草稿还在'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
