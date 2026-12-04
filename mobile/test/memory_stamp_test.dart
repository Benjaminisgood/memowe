// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:memowe/app.dart';
import 'package:memowe/store.dart';

const _reason = '那是我们第一次带彼此见家人。';
Json _record(
  String id,
  String title, {
  String status = 'journal',
  String? date = '2024-02-10',
}) => {
  'id': id,
  'title': title,
  'author_id': 'a',
  'status': status,
  'date': date,
};
Json _proposal(Json entry, String id, String reason, {bool awarded = false}) =>
    {
      'id': id,
      'reason': reason,
      'date': entry['actual_date'] ?? entry['date'],
      'title': entry['title'],
      'proposer_id': 'a',
      'confirmed_by_id': awarded ? 'b' : null,
      'status': awarded ? 'awarded' : 'proposed',
    };

class _StampStore extends MemoweStore {
  _StampStore() {
    ready = true;
    token = 'local';
    server = 'https://example.test';
  }
  String member = 'a';
  String? openedAsset;
  final events = <Json>[], secrets = <Json>[];
  final requests =
      <
        ({
          String member,
          String entry,
          String action,
          String id,
          String? reason,
        })
      >[];
  @override
  List<Json> get members => [
    {'id': 'a', 'name': '小蓝'},
    {'id': 'b', 'name': '小橙'},
  ];
  @override
  Json get me => members.singleWhere((item) => item['id'] == member);
  @override
  List<Json> get activities => events;
  @override
  List<Json> get privateJournals => secrets;
  @override
  Future<void> refreshPrivateJournals() async {}
  @override
  List<Json> get messages => [
    {'id': 'chat-1', 'author_id': 'a', 'text': '那就周二见', 'withdrawn': false},
    {'id': 'unlinked', 'author_id': 'b', 'text': '别的活动里的话'},
  ];
  @override
  Future<void> openAsset(
    String id, {
    required BuildContext context,
    bool privateOriginal = false,
  }) async {
    openedAsset = id;
    expect(privateOriginal, isFalse);
  }

  @override
  Future<void> updateMilestone(
    String activityId,
    String action,
    String proposalId, {
    String? reason,
    Json? source,
    String? expectedStatus,
  }) async {
    final entry = events.singleWhere((e) => e['id'] == activityId);
    requests.add((
      member: member,
      entry: activityId,
      action: action,
      id: proposalId,
      reason: reason,
    ));
    switch (action) {
      case 'propose':
        expect(source, {
          'title': entry['title'],
          'date': entry['actual_date'] ?? entry['date'],
          'status': entry['status'],
        });
        entry['milestone'] = _proposal(entry, proposalId, reason!)
          ..['proposer_id'] = member;
      case 'confirm':
        expect(source, isNull);
        final existing = entry['milestone'] as Json;
        expect(existing['id'], proposalId);
        expect(member, isNot(existing['proposer_id']));
        entry['milestone'] = {
          ...existing,
          'status': 'awarded',
          'confirmed_by_id': member,
        };
      case 'remove':
        expect(source, isNull);
        expect(entry['milestone']['id'], proposalId);
        expect(entry['milestone']['status'], expectedStatus);
        entry['milestone'] = null;
      default:
        fail('Unexpected action: $action');
    }
    notifyListeners();
  }

  void clearSources(Json entry) {
    entry['source_id'] = null;
    entry['contributions'] = [];
    notifyListeners();
  }

  void withdraw(Json entry) {
    events.remove(entry);
    notifyListeners();
  }
}

Json _sharedMeal() {
  final entry = {
    ..._record('one', '去老街那顿面', status: 'done', date: '2024-02-09'),
    'actual_date': '2024-02-10',
    'places': ['待选车站'],
    'visits': [
      {'place': '老街面馆', 'member_id': 'a'},
    ],
    'source_id': 'chat-1',
    'contributions': [
      {
        'id': 'a1',
        'author_id': 'a',
        'text': '我还记得你那句话',
        'asset_id': 'shared-receipt',
      },
      {'id': 'b1', 'author_id': 'b', 'text': '那天我也很开心'},
      {'id': 'b2', 'author_id': 'b', 'text': '已撤回的内容', 'withdrawn': true},
      {'id': 'a3', 'author_id': 'a', 'text': '尚未同步的内容', 'pending': true},
    ],
  };
  entry['milestone'] = _proposal(
    entry,
    'meal-proposal',
    _reason,
    awarded: true,
  );
  return entry;
}

Future<void> _load(WidgetTester t, _StampStore s) async {
  await t.binding.setSurfaceSize(const Size(520, 1000));
  addTearDown(() => t.binding.setSurfaceSize(null));
  await t.pumpWidget(MemoweApp(store: s));
  await t.pumpAndSettle();
}

Future<void> _tap(WidgetTester t, Finder widget) async {
  await t.ensureVisible(widget);
  await t.tap(widget);
  await t.pumpAndSettle();
}

Future<void> _museum(WidgetTester t) async {
  await _tap(t, find.text('星球').last);
  await _tap(t, find.text('纪念馆'));
  await _tap(t, find.byKey(const ValueKey('venue-counter-museum')));
  await _tap(t, find.text('纪念章与纪念画'));
}

Future<void> _recordDetail(WidgetTester t, Json entry) async {
  await _tap(t, find.text('记恋').last);
  await _tap(t, find.text(entry['title'] as String).first);
}

Future<void> _switchTo(WidgetTester t, _StampStore s, String member) async {
  await t.pumpWidget(const SizedBox.shrink());
  await t.pumpAndSettle();
  s.member = member;
  await t.pumpWidget(MemoweApp(store: s));
  await t.pumpAndSettle();
}

Finder _face(String id) => find.byKey(ValueKey('stamp-face-$id'));

void main() {
  testWidgets(
    'only an awarded milestone gets a medal and keeps its original evidence',
    (t) async {
      final store = _StampStore(), meal = _sharedMeal();
      final pending = _record('invited', '交房那天');
      pending['milestone'] = _proposal(pending, 'proposal-b', '这是我们第一个家。');
      store.events.addAll([
        meal,
        pending,
        {
          ..._sharedMeal(),
          'id': 'ordinary',
          'title': '日常午饭',
          'milestone': null,
        },
        _record('plan', '正在计划的旅程', status: 'planned'),
        _record('cancelled', '取消的计划', status: 'cancelled'),
      ]);
      await _load(t, store);
      await _museum(t);
      final stamp = _face('one');
      expect(stamp, findsOneWidget);
      expect(find.text('待确认的里程碑'), findsOneWidget);
      expect(find.text('交房那天'), findsOneWidget);
      for (final id in ['invited', 'ordinary', 'plan', 'cancelled']) {
        expect(_face(id), findsNothing);
      }
      for (final text in ['2024年2月10日', '活动地点 · 老街面馆', _reason]) {
        expect(
          find.descendant(of: stamp, matching: find.textContaining(text)),
          findsOneWidget,
        );
      }
      expect(
        find.descendant(of: stamp, matching: find.textContaining('待选车站')),
        findsNothing,
      );
      CustomPainter painter() => t
          .widget<CustomPaint>(
            find
                .descendant(of: stamp, matching: find.byType(CustomPaint))
                .first,
          )
          .painter!;
      final small = painter();
      await _tap(t, stamp);
      expect(painter().shouldRepaint(small), isFalse);
      await _tap(t, find.text('翻看票背'));
      for (final text in [
        _reason,
        '小蓝 · 收藏的聊天',
        '那就周二见',
        '我还记得你那句话',
        '那天我也很开心',
      ]) {
        expect(find.textContaining(text), findsOneWidget);
      }
      for (final text in ['已撤回的内容', '尚未同步的内容', '别的活动里的话']) {
        expect(find.text(text), findsNothing);
      }
      final receipt = find.byWidgetPredicate(
        (w) =>
            w is Image &&
            w.image is NetworkImage &&
            (w.image as NetworkImage).url.endsWith(
              '/api/assets/shared-receipt',
            ),
      );
      await _tap(t, receipt);
      expect(store.openedAsset, 'shared-receipt');
      store.clearSources(meal);
      await t.pumpAndSettle();
      expect(find.textContaining(_reason), findsOneWidget);
      expect(find.text('还没有补记'), findsOneWidget);
      store.withdraw(meal);
      await t.pumpAndSettle();
      expect(find.text('这枚纪念章已不在展墙上。'), findsOneWidget);
      await _tap(t, find.byType(BackButton));
      expect(stamp, findsNothing);
      expect(_face('invited'), findsNothing);
    },
  );

  testWidgets(
    'a proposal from a shared journal requires the other member to award it',
    (t) async {
      final store = _StampStore(), journal = _record('new-home', '搬进新家的第一天');
      store.events.add(journal);
      await _load(t, store);
      await _recordDetail(t, journal);
      await _tap(t, find.text('提议为里程碑'));
      const reason = '第一次拿到属于我们两个人的家门钥匙。';
      final submit = find.text('发给对方确认');
      await _tap(t, submit);
      expect(store.requests, isEmpty);
      await t.enterText(find.byKey(const ValueKey('milestone-reason')), reason);
      await t.pump();
      await _tap(t, submit);
      final proposal = store.requests.single;
      expect(proposal.member, 'a');
      expect(proposal.entry, 'new-home');
      expect(proposal.action, 'propose');
      expect(proposal.reason, reason);
      expect(proposal.id, isNotEmpty);
      expect(find.text('等对方确认'), findsOneWidget);
      expect(find.text('确认里程碑'), findsNothing);
      expect(_face('new-home'), findsNothing);

      await _switchTo(t, store, 'b');
      await _museum(t);
      expect(find.text('待确认的里程碑'), findsOneWidget);
      expect(find.text('等你确认'), findsOneWidget);
      expect(_face('new-home'), findsNothing);
      await _tap(t, find.text('确认里程碑'));
      expect(store.requests.last, (
        member: 'b',
        entry: 'new-home',
        action: 'confirm',
        id: proposal.id,
        reason: null,
      ));
      expect(find.text('待确认的里程碑'), findsNothing);
      await _tap(t, _face('new-home'));
      expect(find.textContaining(reason), findsOneWidget);
      await _tap(t, find.byTooltip('撤下纪念章'));
      expect(store.requests.last.action, 'confirm');
      await _tap(t, find.widgetWithText(FilledButton, '确认'));
      expect(store.requests.last, (
        member: 'b',
        entry: 'new-home',
        action: 'remove',
        id: proposal.id,
        reason: null,
      ));
      expect(_face('new-home'), findsNothing);
    },
  );

  for (final author in [true, false]) {
    testWidgets(
      author
          ? 'an appointment proposal can be withdrawn before award'
          : 'the other member may decline a proposal',
      (t) async {
        final store = _StampStore()..member = author ? 'a' : 'b';
        final event = _record('outing', '一起完成了第一次长途骑行', status: 'done');
        const reason = '我们一起骑完了全程。';
        if (!author) event['milestone'] = _proposal(event, 'bike-ride', reason);
        store.events.add(event);
        await _load(t, store);
        await _recordDetail(t, event);
        if (author) {
          await _tap(t, find.text('提议为里程碑'));
          await t.enterText(
            find.byKey(const ValueKey('milestone-reason')),
            reason,
          );
          await t.pump();
          await _tap(t, find.text('发给对方确认'));
          expect(store.requests.single.action, 'propose');
        }
        final proposalId = event['milestone']['id'];
        expect(_face('outing'), findsNothing);
        expect(find.text(author ? '婉拒' : '撤回提议'), findsNothing);
        await _tap(t, find.text(author ? '撤回提议' : '婉拒'));
        expect(store.requests.last, (
          member: store.member,
          entry: 'outing',
          action: 'remove',
          id: proposalId,
          reason: null,
        ));
        expect(find.text('提议为里程碑'), findsOneWidget);
        expect(_face('outing'), findsNothing);
      },
    );
  }
  testWidgets(
    'private, undated, future, unsynced and planned records do not offer a proposal',
    (t) async {
      final store = _StampStore();
      await _load(t, store);
      final excluded = [
        {..._record('private', '只有自己知道的日子'), 'visibility': 'private'},
        _record('future', '未来的庆祝', date: '2999-01-01'),
        _record('undated', '还不知道日期', date: null),
        {..._record('local', '等待同步的记录'), 'pending': true},
        _record('plan', '没有出发的计划', status: 'planned'),
        _record('cancelled', '已经取消的计划', status: 'cancelled'),
      ];
      for (final entry in excluded) {
        await t.pumpWidget(const SizedBox.shrink());
        await t.pumpAndSettle();
        store.events.clear();
        store.secrets.clear();
        final rows = entry['visibility'] == 'private'
            ? store.secrets
            : store.events;
        rows.add(entry);
        await t.pumpWidget(MemoweApp(store: store));
        await t.pumpAndSettle();
        await _recordDetail(t, entry);
        expect(find.text(entry['title'] as String), findsOneWidget);
        expect(
          find.text('提议为里程碑'),
          findsNothing,
          reason: entry['title'] as String,
        );
        expect(_face(entry['id'] as String), findsNothing);
      }
      expect(store.requests, isEmpty);
    },
  );
}
