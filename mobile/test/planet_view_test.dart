// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:memowe/app.dart';
import 'package:memowe/store.dart';

class _PlanetStore extends MemoweStore {
  _PlanetStore() {
    ready = true;
    token = 'test';
    server = 'https://example.test';
  }
  @override
  Json get me => {'id': 'a', 'name': '栗子'};
  @override
  List<Json> get members => [
    me,
    {'id': 'b', 'name': '雪团'},
  ];
  final additionalLocations = <Json>[];
  @override
  List<Json> get mapLocations => [
    ...additionalLocations,
    {
      'id': 'dining',
      'name': '街角面馆',
      'kind': 'dining',
      'latitude': 30.25,
      'longitude': 120.16,
      'unlocked': true,
      'first_memory_date': '2026-02-12',
      'memory_activity_ids': ['bowl', 'again'],
    },
    {
      'id': 'park',
      'name': '河边花园',
      'kind': 'park',
      'latitude': 30.251,
      'longitude': 120.165,
      'unlocked': true,
      'first_memory_date': '2026-02-10',
      'memory_activity_ids': [],
    },
    {
      'id': 'station',
      'name': '约在北站',
      'kind': 'station',
      'latitude': 31.2,
      'longitude': 121.46,
      'unlocked': false,
      'memory_activity_ids': [],
    },
  ];
  @override
  Json get state => {
    ...super.state,
    'planet': {'level': 2, 'locations': mapLocations},
  };
  @override
  List<Json> get activities => [
    {
      'id': 'bowl',
      'title': '雨停后去吃面',
      'date': '2026-02-12',
      'status': 'done',
      'places': ['街角面馆'],
      'locations': {'街角面馆': 'dining'},
      'people': [
        {'name': '阿姨'},
      ],
      'contributions': [
        {'text': '只剩最后一颗煎蛋', 'author_id': 'b'},
        {'text': '撤回的句子', 'withdrawn': true},
      ],
    },
    {
      'id': 'again',
      'title': '还是坐在窗边',
      'date': '2026-02-15',
      'status': 'done',
      'places': ['街角面馆'],
      'locations': {'街角面馆': 'dining'},
    },
    {
      'id': 'old',
      'title': '以前那次野餐',
      'date': '2026-02-05',
      'status': 'done',
      'places': ['老树下'],
    },
  ];
  @override
  Future<void> refreshPrivateJournals() async {}

  Json? bound;
  @override
  Future<void> bindMapPlace(String id, String name, Json? pin) async {
    bound = {'activity': id, 'place': name, ...?pin};
  }
}

Future<_PlanetStore> _open(WidgetTester t, {_PlanetStore? fixture}) async {
  await t.binding.setSurfaceSize(const Size(393, 850));
  addTearDown(() => t.binding.setSurfaceSize(null));
  final store = fixture ?? _PlanetStore();
  await t.pumpWidget(MemoweApp(store: store));
  await t.pumpAndSettle();
  await t.tap(find.text('星球').last);
  await t.pumpAndSettle();
  return store;
}

void main() {
  testWidgets('the globe explores mapped memories', (t) async {
    await _open(t);
    expect(find.text('还是坐在窗边'), findsOneWidget);
    expect(find.text('约在北站'), findsNothing);
    expect(find.text('进入街区'), findsOneWidget);
    await t.tap(find.bySemanticsLabel(RegExp('选择相邻地标')).last);
    await t.pumpAndSettle();
    expect(find.text('这里的地标'), findsOneWidget);
    expect(find.text('河边花园'), findsOneWidget);
    await t.tap(find.text('街角面馆').last);
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('下个地点'));
    await t.pumpAndSettle();
    expect(find.text('河边花园'), findsWidgets);
    await t.tap(find.byTooltip('上个地点'));
    await t.pumpAndSettle();
    await t.tap(find.text('这里的回忆'));
    await t.pumpAndSettle();
    expect(find.text('雨停后去吃面'), findsOneWidget);
    expect(find.text('还是坐在窗边'), findsOneWidget);
    expect(find.text('“只剩最后一颗煎蛋”'), findsOneWidget);
    expect(find.textContaining('撤回的句子'), findsNothing);
  });
  testWidgets(
    'pinch descends over the selected cluster and returns to the same globe',
    (t) async {
      await _open(t);
      final stage = find.byKey(const ValueKey('interactive-planet'));
      final bounds = t.getRect(stage);
      final focus = Offset(
        bounds.left + bounds.width * .515,
        bounds.top + bounds.height * .545,
      );
      final left = await t.startGesture(focus - const Offset(28, 0));
      final right = await t.startGesture(focus + const Offset(28, 0));
      for (var i = 1; i <= 14; i++) {
        final spread = 28 + i * 6.0;
        await left.moveTo(focus - Offset(spread, 0));
        await right.moveTo(focus + Offset(spread, 0));
        await t.pump(const Duration(milliseconds: 16));
      }
      await left.up();
      await right.up();
      await t.pump(const Duration(milliseconds: 500));
      await t.pump(const Duration(milliseconds: 500));
      final nav = t.state<NavigatorState>(find.byType(Navigator).first);
      expect(nav.canPop(), isTrue);
      nav.pop();
      await t.pumpAndSettle();
      expect(nav.canPop(), isFalse);
      expect(find.text('还是坐在窗边'), findsOneWidget);
      await t.tap(find.byTooltip('放大星球'));
      await t.pump();
      expect(nav.canPop(), isFalse);
      await t.tap(find.byTooltip('放大星球'));
      await t.pump(const Duration(milliseconds: 500));
      await t.pump(const Duration(milliseconds: 500));
      expect(nav.canPop(), isTrue);
    },
  );

  testWidgets(
    'unmapped legacy memory can save only a valid geographic pair without WebView or GPS',
    (t) async {
      final store = await _open(t);
      await t.tap(find.text('图鉴'));
      await t.pumpAndSettle();
      expect(find.text('约在北站'), findsNothing);
      expect(find.text('老树下'), findsNothing);
      expect(find.text('添加带地点的活动'), findsNothing);
      expect(find.text('河边花园'), findsOneWidget);
      t.state<NavigatorState>(find.byType(Navigator).first).pop();
      await t.pumpAndSettle();
      await t.tap(find.byType(NavigationDestination).at(2));
      await t.pumpAndSettle();
      await t.ensureVisible(find.text('以前那次野餐'));
      await t.tap(find.text('以前那次野餐'));
      await t.pumpAndSettle();
      await t.ensureVisible(find.text('把「老树下」放进星球'));
      await t.tap(find.text('把「老树下」放进星球'));
      await t.pumpAndSettle();
      final lat = find.byKey(const ValueKey('pin-latitude')),
          lng = find.byKey(const ValueKey('pin-longitude'));
      await t.enterText(lat, '91');
      await t.enterText(lng, '121.16');
      await t.tap(find.text('保存'));
      await t.pumpAndSettle();
      expect(store.bound, isNull);
      await t.enterText(lat, '31.25');
      await t.tap(find.text('保存'));
      await t.pumpAndSettle();
      expect(store.bound, {
        'activity': 'old',
        'place': '老树下',
        'latitude': 31.25,
        'longitude': 121.16,
        'kind': 'other',
      });
    },
  );

  testWidgets('same-name landmarks keep their own coordinates and memories', (
    t,
  ) async {
    final fixture = _PlanetStore();
    fixture.additionalLocations.add({
      'id': 'other-city',
      'name': '街角面馆',
      'kind': 'dining',
      'latitude': 40.1,
      'longitude': 116.1,
      'unlocked': true,
      'first_memory_date': '2026-01-05',
      'memory_activity_ids': [],
    });
    await _open(t, fixture: fixture);
    await t.tap(find.text('图鉴'));
    await t.pumpAndSettle();
    expect(find.text('街角面馆'), findsNWidgets(2));
    await t.tap(find.text('40.100°N   116.100°E'));
    await t.pumpAndSettle();
    await t.tap(find.text('这里的回忆'));
    await t.pumpAndSettle();
    expect(find.text('40.100°N   116.100°E'), findsOneWidget);
    expect(find.text('雨停后去吃面'), findsNothing);
    expect(find.text('还是坐在窗边'), findsNothing);
  });
}
