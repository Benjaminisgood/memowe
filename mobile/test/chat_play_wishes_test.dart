import 'dart:typed_data';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:memowe/plugins/chat_play/play_api.dart';
import 'package:memowe/plugins/chat_play/wishes.dart';

void main() {
  final source = <String, dynamic>{
    'id': 'leaf',
    'text': '下次一起坐轮渡',
    'mine': false,
    'author_id': 'other',
  };
  final calls = <(String, PlayData)>[];

  Future<void> render(
    WidgetTester tester,
    String kind,
    PlayData state, {
    int slot = 1,
    List<PlayData>? messages,
    PlayData? selected,
  }) async {
    final play = PlayContext(
      kind: kind,
      state: state,
      slot: slot,
      busy: false,
      source: selected,
      messages: messages ?? [source],
      stickers: const [],
      start: (data) async => calls.add(('start', data)),
      act: (name, data) async => calls.add((name, data)),
      jumpToMessage: (id) async => calls.add(('jump', {'id': id})),
      plan: (_) async {},
      sticker: (_) => const SizedBox.shrink(),
      saveSticker: (_, _) async {},
      recordSound: () async => null,
      playSound: (_) async {},
      readSound: (_) async => Uint8List(0),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: SingleChildScrollView(child: wishesPanel(play))),
      ),
    );
    await tester.pumpAndSettle();
  }

  setUp(calls.clear);

  testWidgets(
    'only an explicit save adds an original; withdrawn lines disappear even with a stale panel response',
    (t) async {
      await render(t, 'wishes', {}, selected: source);
      expect(calls, isEmpty);
      await t.tap(find.text('收进愿望罐'));
      expect(calls.single.$1, 'start');
      expect(calls.single.$2, {'source_id': 'leaf'});

      final drawn = {
        'phase': 'active',
        'drawn_id': 'leaf',
        'items': [
          {
            'source_id': 'leaf',
            'text': source['text'],
            'author_name': '小夏',
            'fulfilled': false,
          },
        ],
      };
      await render(t, 'wishes', drawn);
      await t.tap(find.text('抽一个愿望'));
      await t.tap(find.text('小夏 · 待实现'));
      await t.tap(find.byTooltip('标记已实现'));
      expect(calls.map((row) => row.$1), ['start', 'draw', 'jump', 'fulfill']);
      expect(calls.last.$2, {'source_id': 'leaf'});
      await render(t, 'wishes', drawn, messages: []);
      expect(find.text(source['text']), findsNothing);
      expect(find.text('抽一个愿望'), findsNothing);
    },
  );

  testWidgets(
    'needs are chosen by the speaker; the other member can respond and only the speaker can close',
    (t) async {
      await render(t, 'listen', {}, selected: source);
      expect(calls, isEmpty);
      await t.tap(find.text('陪我发会儿呆'));
      expect(calls.single.$2, {'need': 'company'});
      final open = {
        'phase': 'active',
        'need': 'company',
        'initiator': 1,
        'acknowledged': false,
      };
      await render(t, 'listen', open, slot: 2);
      expect(find.text('收起陪伴卡'), findsNothing);
      await t.tap(find.text('我在'));
      expect(calls.last.$1, 'ack');
      await render(t, 'listen', {...open, 'acknowledged': true});
      expect(find.text('我在'), findsOneWidget);
      await t.tap(find.text('收起陪伴卡'));
      expect(calls.last.$1, 'end');
    },
  );
}
