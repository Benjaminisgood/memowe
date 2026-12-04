// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:memowe/app.dart';
import 'package:memowe/store.dart';

class _CounterStore extends MemoweStore {
  _CounterStore() {
    ready = true;
    token = 'local-widget';
  }
  int coins = 5, growth = 6;
  final buyOperations = <String>[];
  Json? submitted;
  @override
  Json get me => {'id': 'me', 'name': '晴'};
  @override
  List<Json> get members => [
    me,
    {'id': 'peer', 'name': '安'},
  ];
  @override
  Json get wallet => {
    'coins': coins,
    'growth': growth,
    'balances': {'me': coins, 'peer': 7},
  };
  @override
  List<Json> get shopListings => [
    {
      'id': 'card',
      'author_id': 'peer',
      'title': '免打扫卫生卡',
      'description': '这次交给我',
      'price': 3,
      'growth': 2,
    },
  ];
  @override
  final shopInventory = <Json>[];
  @override
  final hallTasks = <Json>[
    {
      'id': 'walk',
      'author_id': 'peer',
      'title': '一起散步',
      'description': '晚饭后',
      'reward': 4,
      'status': 'open',
      'assignee_id': null,
    },
  ];
  @override
  final venueExhibits = <Json>[];
  @override
  final feelingChanges = <Json>[];
  @override
  final pairCards = <Json>[
    {
      'id': '2026-12-03-quiz',
      'kind': 'quiz',
      'title': '雨后散步，你想先去哪？',
      'round_date': '2026-12-03',
      'description': '先选自己的答案，再猜对方会选哪一个。',
      'status': 'available',
      'mine': <String, dynamic>{
        'joined': false,
        'answered': false,
        'answer': '',
        'guess': '',
      },
      'partner_joined': false,
      'answers': [],
      'replies': [],
      'options': ['旧书店', '河岸', '面馆'],
    },
  ];

  @override
  Future<void> teaAction(String id, String action, [Json? fields]) async {
    final card = pairCards.single, mine = card['mine'] as Json;
    expect(id, card['id']);
    switch (action) {
      case 'join':
        card['status'] = 'joined';
        mine['joined'] = true;
      case 'skip':
        card.addAll({'status': 'skipped', 'answers': [], 'replies': []});
        mine.addAll({
          'joined': false,
          'answered': false,
          'answer': '',
          'guess': '',
        });
      case 'answer':
        card['status'] = 'waiting';
        mine.addAll({'answered': true, ...fields!});
      case 'reply':
        card['replies'] = [
          {'author_id': 'me', 'text': fields!['text']},
        ];
    }
    notifyListeners();
  }

  void partnerAnswered() {
    final card = pairCards.single, mine = card['mine'] as Json;
    card.addAll({
      'status': 'revealed',
      'partner_joined': true,
      'answers': [
        {'author_id': 'me', 'answer': mine['answer'], 'guess': mine['guess']},
        {'author_id': 'peer', 'answer': '河岸', 'guess': '面馆'},
      ],
    });
    notifyListeners();
  }

  @override
  Future<void> buyShopItem(String listingId, String operationId) async {
    buyOperations.add(operationId);
    if (buyOperations.length == 1) throw StateError('连接中断，请重试');
    coins -= 3;
    shopInventory.add({
      'id': operationId,
      'listing_id': listingId,
      'owner_id': 'me',
      'title': '免打扫卫生卡',
      'price': 3,
      'growth': 2,
      'used_at': null,
    });
    notifyListeners();
  }

  @override
  Future<void> useShopItem(String id) async {
    final card = shopInventory.single;
    expect(id, card['id']);
    card['used_at'] = '2026-12-03T08:00:00Z';
    growth += 2;
    notifyListeners();
  }

  @override
  Future<void> acceptHallTask(String id) async {
    hallTasks.single.addAll({'assignee_id': 'me', 'status': 'accepted'});
    notifyListeners();
  }

  @override
  Future<void> completeHallTask(String id) async {
    hallTasks.single['status'] = 'done';
    coins += 4;
    notifyListeners();
  }

  @override
  Future<void> lowerFeelings(String id, int amount, String reason) async {
    growth -= amount;
    feelingChanges.add({
      'id': id,
      'author_id': 'me',
      'amount': -amount,
      'reason': reason,
      'created_at': '2026-12-03T08:00:00Z',
    });
    notifyListeners();
  }

  @override
  Future<void> listShopItem(Json fields) async {
    submitted = fields;
    notifyListeners();
  }

  @override
  Future<PickedVenueModel?> pickGlbFile() async =>
      (name: '蛋糕.glb', path: '/temporary/cake.glb');
  @override
  Future<void> putExhibit(Json fields, PickedVenueModel? model) async {
    expect(model?.name, '蛋糕.glb');
    submitted = fields;
    venueExhibits.add({
      ...fields,
      'author_id': 'me',
      'model': {'name': model!.name, 'sha256': 'synthetic', 'size': 37},
    });
    notifyListeners();
  }
}

Future<void> hit(WidgetTester t, Finder f) async {
  await t.pump();
  final target = f.last;
  await Scrollable.ensureVisible(t.element(target), alignment: .45);
  await t.pumpAndSettle();
  await t.tap(target);
  await t.pumpAndSettle();
}

Future<_CounterStore> _home(WidgetTester t) async {
  await t.binding.setSurfaceSize(const Size(393, 852));
  addTearDown(() => t.binding.setSurfaceSize(null));
  final store = _CounterStore();
  await t.pumpWidget(MemoweApp(store: store));
  await t.pumpAndSettle();
  return store;
}

Future<void> counter(WidgetTester t, String kind, String title) async {
  await hit(t, find.text('星球'));
  await hit(t, find.text(title));
  expect(find.byTooltip('去其他场馆'), findsNothing);
  final action = find.byKey(ValueKey('venue-counter-$kind'));
  if (kind == 'paired') {
    final button = t.getRect(action);
    final page = t.getRect(find.byType(Scaffold).last);
    expect(button.left - page.left, closeTo(page.right - button.right, 1));
  }
  await hit(t, action);
}

void main() {
  testWidgets(
    'tea quiz waits for consent and hides the partner answer until both submit',
    (t) async {
      final store = await _home(t);
      await counter(t, 'paired', '双人茶室');
      await hit(t, find.text('雨后散步，你想先去哪？'));
      expect(find.text('封存我的答案'), findsNothing);
      await hit(t, find.text('跳过这张卡'));
      expect(find.text('已跳过'), findsOneWidget);
      await hit(t, find.text('我愿意参加'));
      await hit(t, find.widgetWithText(ChoiceChip, '旧书店').first);
      await hit(t, find.widgetWithText(ChoiceChip, '河岸').last);
      await hit(t, find.text('封存我的答案'));
      expect(store.pairCards.single['mine']['guess'], '河岸');
      expect(find.text('我的封存答案'), findsOneWidget);
      expect(find.text('两人的答案'), findsNothing);
      store.partnerAnswered();
      await t.pumpAndSettle();
      expect(find.text('两人的答案'), findsOneWidget);
      expect(find.text('这次猜中了'), findsOneWidget);
      await t.enterText(find.byType(TextFormField), '我们下回一起去');
      await hit(t, find.text('保存我的留言'));
      expect(store.pairCards.single['replies'].single['text'], '我们下回一起去');
      await hit(t, find.text('退出这次互动'));
      await hit(t, find.text('退出并收回'));
      expect(find.text('已跳过'), findsOneWidget);
      expect(find.text('两人的答案'), findsNothing);
      expect(store.coins, 5);
      expect(store.growth, 6);
    },
  );
  testWidgets(
    'purchase retry uses the same id and using a card changes shared growth',
    (t) async {
      final store = await _home(t);
      await counter(t, 'shop', '星球商店');
      await hit(t, find.text('购买 · 3 恋爱币'));
      expect(find.textContaining('连接中断'), findsOneWidget);
      await hit(t, find.text('购买 · 3 恋爱币'));
      expect(store.buyOperations.toSet().length, 1);
      expect(find.text('我的恋爱币  2'), findsOneWidget);
      await hit(t, find.text('使用道具'));
      expect(find.text('共同情感值  8'), findsOneWidget);
      expect(find.text('使用道具'), findsNothing);
    },
  );
  testWidgets(
    'accepting and finishing a partner task rewards my coins and a feeling change needs only my submission',
    (t) async {
      final store = await _home(t);
      await counter(t, 'tasks', '任务大厅');
      await hit(t, find.text('接下任务'));
      expect(find.text('晴 进行中'), findsOneWidget);
      await hit(t, find.text('完成并领取奖励'));
      expect(store.coins, 9);
      expect(find.text('晴 已完成'), findsOneWidget);
      Navigator.of(t.element(find.text('任务板').first)).pop();
      await t.pumpAndSettle();
      await hit(t, find.byTooltip('我的钱包与共同情感值'));
      await hit(t, find.text('降低情感值'));
      await t.enterText(find.byType(TextFormField).at(0), '2');
      await t.enterText(find.byType(TextFormField).at(1), '今天想早点回家');
      await hit(t, find.text('确认降低'));
      expect(store.growth, 4);
      expect(find.textContaining('今天想早点回家'), findsOneWidget);
    },
  );
  testWidgets(
    'a new exhibit is published with the selected model and its original title',
    (t) async {
      final store = await _home(t);
      await counter(t, 'museum', '纪念馆');
      await hit(t, find.byKey(const ValueKey('publish-museum')));
      await t.enterText(find.byType(TextFormField).first, '第一次做生日蛋糕');
      await hit(t, find.text('从文件选择 3D 模型'));
      expect(find.textContaining('蛋糕.glb'), findsOneWidget);
      await hit(t, find.widgetWithText(FilledButton, '陈列展品'));
      expect(store.venueExhibits.single['title'], '第一次做生日蛋糕');
      expect(find.text('蛋糕.glb'), findsOneWidget);
    },
  );
}
