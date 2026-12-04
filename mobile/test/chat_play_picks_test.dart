import 'dart:typed_data';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:memowe/plugins/chat_play/picks.dart';
import 'package:memowe/plugins/chat_play/play_api.dart';

class _Table {
  final starts = <PlayData>[];
  final actions = <(String, PlayData)>[];
  final plans = <String>[];
  final row = {'id': 'message', 'text': '我喜欢星星形状的饼干', 'mine': true};

  Future<void> show(
    WidgetTester t,
    String kind,
    PlayData state, {
    bool selected = false,
  }) async {
    final play = PlayContext(
      kind: kind,
      state: state,
      slot: 1,
      busy: false,
      source: selected ? row : null,
      messages: [row],
      stickers: [],
      start: (data) async => starts.add(data),
      act: (action, data) async => actions.add((action, data)),
      plan: (title) async => plans.add(title),
      jumpToMessage: (_) async {},
      sticker: (_) => const SizedBox(),
      saveSticker: (_, _) async {},
      recordSound: () async => null,
      playSound: (_) async {},
      readSound: (_) async => Uint8List(0),
    );
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(body: SingleChildScrollView(child: picksPanel(play))),
      ),
    );
    await t.pumpAndSettle();
  }
}

void main() {
  testWidgets(
    'dinner nominations, veto chips and appointment draft use the chosen dish',
    (t) async {
      final table = _Table();
      await table.show(t, 'dinner', {});
      await t.tap(find.text('一起选晚餐'));
      expect(table.starts, [{}]);
      await table.show(t, 'dinner', {
        'phase': 'picking',
        'my_options': [],
        'partner_picked': true,
      });
      await t.enterText(find.byType(TextField).at(0), '米线');
      await t.enterText(find.byType(TextField).at(1), '豆腐');
      await t.pump();
      await t.tap(find.text('交出我的两个候选'));
      expect(table.actions.single.$1, 'pick');
      expect(table.actions.single.$2, {
        'options': ['米线', '豆腐'],
      });
      await table.show(t, 'dinner', {
        'phase': 'voting',
        'options': ['米线', '豆腐'],
        'my_veto': null,
      });
      await t.tap(find.widgetWithText(ActionChip, '豆腐'));
      expect(table.actions.last.$2, {'option': '豆腐'});
      await table.show(t, 'dinner', {
        'phase': 'done',
        'winner': '米线',
        'eliminated': ['豆腐'],
      });
      await t.tap(find.text('约个时间去吃'));
      expect(table.plans, ['一起吃米线']);
    },
  );

  testWidgets(
    'source sentence becomes a visible prefix before guessing; old result disappears on withdrawal',
    (t) async {
      final table = _Table();
      await table.show(t, 'guess', {}, selected: true);
      await t.tap(find.text('确认题面，发给对方猜'));
      final preview = table.starts.single;
      expect(preview.keys, unorderedEquals(['source_id', 'prefix']));
      expect(preview['source_id'], 'message');
      final prefix = preview['prefix'] as String;
      expect((table.row['text'] as String).startsWith(prefix), isTrue);
      await table.show(t, 'guess', {
        'phase': 'guessing',
        'mine': false,
        'prefix': prefix,
      });
      expect(find.text(table.row['text'] as String), findsNothing);
      await t.enterText(find.byType(TextField), '小汽车');
      await t.pump();
      await t.tap(find.text('猜好，揭晓原话'));
      expect(table.actions.single.$2, {'answer': '小汽车'});
      await table.show(t, 'guess', {
        'phase': 'done',
        'mine': false,
        'original': table.row['text'],
        'answer': '小汽车',
      });
      expect(find.text('小汽车'), findsOneWidget);
      expect(find.text(table.row['text'] as String), findsOneWidget);
      await table.show(t, 'guess', {'phase': 'done', 'withdrawn': true});
      expect(find.text('小汽车'), findsNothing);
      expect(find.text(table.row['text'] as String), findsNothing);
    },
  );
}
