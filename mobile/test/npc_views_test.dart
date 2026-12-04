import 'dart:convert';
import 'dart:typed_data';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:memowe/app.dart';
import 'package:memowe/store.dart';

class _NpcStore extends MemoweStore {
  _NpcStore() {
    ready = true;
    token = 'npc-test';
  }
  @override
  Json get me => {'id': 'me', 'name': '晴'};
  @override
  List<Json> get members => [
    me,
    {'id': 'other', 'name': '安'},
  ];
  @override
  List<Json> get npcEntities => [
    {'id': 'a', 'kind': 'person', 'name': '阿宁', 'bio': '我的大学同学'},
    {'id': 'b', 'kind': 'person', 'name': '小林'},
    {
      'id': 'c',
      'kind': 'object',
      'name': '蓝杯子',
      'media': [
        {'id': 'photo', 'kind': 'photo', 'name': '杯子照片'},
        {'id': 'model', 'kind': 'model', 'name': '杯子模型'},
      ],
    },
  ];
  @override
  List<Json> get npcRelations => [
    {'id': 'r1', 'source_id': 'me', 'target_id': 'a', 'label': '同学'},
    {'id': 'r2', 'source_id': 'a', 'target_id': 'c', 'label': '送了'},
    {'id': 'r3', 'source_id': 'a', 'target_id': 'b', 'label': '姐姐'},
  ];
  @override
  List<Json> get activities => [
    {
      'id': 'event',
      'title': '湖边喝茶',
      'people': [
        {'id': 'a', 'name': '阿宁'},
        {'id': 'me', 'name': '晴'},
        {'name': '老同学'},
      ],
    },
  ];
  @override
  List<Json> notesFor(String id) => id == 'a'
      ? [
          {'author_id': 'other', 'text': '爱喝绿茶'},
        ]
      : [];
  final reads = <String>[];
  bool withdrawn = false;
  @override
  List<Json> get messages => withdrawn
      ? [
          {'id': 'photo', 'withdrawn': true},
        ]
      : [];
  void withdrawPhoto() {
    withdrawn = true;
    notifyListeners();
  }

  @override
  Future<Uint8List> readNpcMedia(String id) async {
    reads.add(id);
    return base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGP4//UZAAXRAtsAfypHAAAAAElFTkSuQmCC',
    );
  }
}

Future<void> tapText(WidgetTester t, String label) async {
  final found = find.text(label).last;
  await t.ensureVisible(found);
  await t.tap(found);
  await t.pumpAndSettle();
}

void main() {
  testWidgets(
    'members have no NPC cards but remain named in a third party relationship',
    (t) async {
      await t.binding.setSurfaceSize(const Size(420, 900));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final store = _NpcStore();
      await t.pumpWidget(MemoweApp(store: store));
      await t.pumpAndSettle();
      await tapText(t, 'NPC');
      expect(find.text('我们两个人'), findsNothing);
      expect(find.text('晴'), findsNothing);
      expect(find.text('安'), findsNothing);
      expect(find.text('阿宁'), findsOneWidget);
      expect(find.text('老同学'), findsOneWidget);
      expect(find.text('蓝杯子'), findsOneWidget);
      await tapText(t, '阿宁');
      final memberLink = t.widget<ListTile>(
        find.widgetWithText(ListTile, '晴 · 同学 · 阿宁'),
      );
      expect(memberLink.onTap, isNull);
      expect(memberLink.trailing, isNull);
      expect(find.text('爱喝绿茶'), findsOneWidget);
      expect(find.text('湖边喝茶'), findsOneWidget);
      expect(find.text('阿宁 · 姐姐 · 小林'), findsOneWidget);
      expect(find.text('编辑我的备注'), findsNothing);
      await tapText(t, '阿宁 · 送了 · 蓝杯子');
      expect(find.text('阿宁 · 送了 · 蓝杯子'), findsOneWidget);
      expect(find.text('杯子模型'), findsOneWidget);
      await tapText(t, '杯子照片');
      expect(store.reads, ['photo']);
      expect(find.byType(InteractiveViewer), findsOneWidget);
      expect(t.takeException(), isNull);
      store.withdrawPhoto();
      await t.pumpAndSettle();
      expect(find.text('这份附件已撤回或移除。'), findsOneWidget);
      expect(find.byType(InteractiveViewer), findsNothing);
    },
  );
  testWidgets('existing model attachments remain readable in chat history', (
    t,
  ) async {
    await t.pumpWidget(MemoweApp(store: _PastAttachmentStore()));
    await t.pumpAndSettle();
    expect(find.widgetWithText(TextButton, '蓝杯子.glb'), findsOneWidget);
    expect(find.text('这个蓝杯子留个纪念吧'), findsOneWidget);
  });
}

class _PastAttachmentStore extends _NpcStore {
  @override
  List<Json> get messages => [
    {
      'id': 'old-model',
      'author_id': 'other',
      'text': '这个蓝杯子留个纪念吧',
      'npc_media': {'id': 'old-model', 'kind': 'model', 'name': '蓝杯子.glb'},
    },
  ];
}
