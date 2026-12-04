// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:memowe/app.dart';
import 'package:memowe/store.dart';

class _JournalStore extends MemoweStore {
  _JournalStore() {
    ready = true;
    token = 'journal-session';
  }

  bool fail = false;
  final entries = <Json>[];
  final shared = <Json>[];
  final writes = <({Json fields, bool private, String? editing})>[];
  @override
  Json get me => {'id': 'writer', 'name': '我'};
  @override
  List<Json> get members => [
    me,
    {'id': 'partner', 'name': '对方'},
  ];
  @override
  List<Json> get privateJournals => entries;
  @override
  List<Json> get activities => shared;
  @override
  Future<void> refreshPrivateJournals() async {}
  @override
  Future<String> saveJournalEntry(
    Json fields, {
    required bool isPrivate,
    String? entryId,
  }) async {
    writes.add((fields: {...fields}, private: isPrivate, editing: entryId));
    if (fail) throw const ApiFailure(503, '暂时连不上服务器');
    final id = entryId ?? fields['id'] as String;
    final rows = isPrivate ? entries : shared;
    rows.removeWhere((item) => item['id'] == id);
    rows.add({
      ...fields,
      'id': id,
      'status': 'journal',
      'visibility': isPrivate ? 'private' : 'shared',
      'author_id': 'writer',
      if (isPrivate) 'revision': 1,
    });
    notifyListeners();
    return id;
  }
}

const _title = ValueKey('journal-title'),
    _body = ValueKey('journal-body'),
    _save = ValueKey('journal-save');
Future<void> _tap(WidgetTester t, Finder finder) async {
  await t.ensureVisible(finder);
  await t.tap(finder);
  await t.pumpAndSettle();
}

Future<_JournalStore> _home(WidgetTester t) async {
  await t.binding.setSurfaceSize(const Size(393, 852));
  addTearDown(() => t.binding.setSurfaceSize(null));
  final store = _JournalStore();
  await t.pumpWidget(MemoweApp(store: store));
  await t.pumpAndSettle();
  await _tap(t, find.text('记恋').last);
  await _tap(t, find.byTooltip('写手记'));
  return store;
}

void main() {
  testWidgets(
    'a private entry accepts body alone and preserves its draft and id on retry',
    (t) async {
      final store = await _home(t);
      expect(find.text('仅自己可见'), findsOneWidget);
      expect(find.text('活动名称'), findsNothing);
      expect(find.byType(ChoiceChip), findsNothing);
      await t.enterText(find.byKey(_body), '走到海边\n第二行还在这里。');
      await t.pumpAndSettle();
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(find.text('放弃这次修改？'), findsOneWidget);
      await _tap(t, find.text('继续写'));
      store.fail = true;
      await _tap(t, find.byKey(_save));
      expect(find.text('暂时连不上服务器'), findsOneWidget);
      expect(
        t.widget<TextField>(find.byKey(_body)).controller!.text,
        contains('第二行'),
      );
      store.fail = false;
      await _tap(t, find.byKey(_save));
      expect(store.writes.length, 2);
      expect(store.writes.first.fields['id'], store.writes.last.fields['id']);
      expect(store.entries.single['title'], '走到海边');
      expect(store.entries.single['body'], '走到海边\n第二行还在这里。');
      expect(store.writes.last.private, isTrue);
      expect(store.activities, isEmpty);
      expect(store.messages, isEmpty);
    },
  );

  testWidgets(
    'shared writing requires a deliberate visibility choice and keeps people name-only',
    (t) async {
      final store = await _home(t);
      await _tap(t, find.byKey(const ValueKey('journal-visibility')));
      await _tap(t, find.text('两人可见').last);
      await t.enterText(find.byKey(_title), '下午的雨');
      await t.enterText(find.byKey(_body), '我们在屋檐下等了五分钟。');
      await _tap(t, find.text('人物'));
      await t.enterText(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(TextField),
        ),
        '小楠',
      );
      await _tap(t, find.widgetWithText(TextButton, '添加'));
      expect(find.text('小楠'), findsOneWidget);
      await _tap(t, find.byKey(_save));
      expect(store.writes.single.private, isFalse);
      expect(store.shared.single['people'], [
        {'name': '小楠'},
      ]);
      expect(store.shared.single['title'], '下午的雨');
      expect(store.shared.single['body'], contains('屋檐'));
      expect(store.messages, isEmpty);
    },
  );
  testWidgets(
    'editing an existing secret keeps its visibility and carries the version opened',
    (t) async {
      final store = await _home(t);
      await t.enterText(find.byKey(_title), '旧手记');
      await t.enterText(find.byKey(_body), '最初的文字。');
      await _tap(t, find.byKey(_save));
      final id = store.entries.single['id'];
      await _tap(t, find.text('旧手记').first);
      await _tap(t, find.byTooltip('编辑手记'));
      expect(find.byKey(const ValueKey('journal-visibility')), findsNothing);
      expect(find.text('仅自己可见'), findsOneWidget);
      await t.enterText(find.byKey(_body), '补写一段。');
      await _tap(t, find.byKey(_save));
      expect(store.writes.last.editing, id);
      expect(store.writes.last.fields['revision'], 1);
      expect(store.entries.single['body'], '补写一段。');
      expect(store.activities, isEmpty);
    },
  );
}
