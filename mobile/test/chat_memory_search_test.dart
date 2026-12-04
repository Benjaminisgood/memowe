import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:memowe/app.dart';
import 'package:memowe/store.dart';

class _MemoryStore extends MemoweStore {
  _MemoryStore() {
    ready = true;
    token = 'widget';
  }

  final history = <Json>[];
  final queries = <String>[];
  final pluginReads = <String>[];

  @override
  Future<Json> Function(String, String, Json?) bindChatPlugin(String slug) =>
      (method, action, body) async {
        pluginReads.add('$slug/$action/${body?['kind']}');
        return {'enabled': true, 'partner_enabled': true};
      };

  int revision = 1;
  bool withdrawn = false, offline = false;
  String? sharedKey;
  Completer<List<Json>>? slowSearch;

  @override
  String get snapshotVersion => revision.toString();
  @override
  Json get me => {'id': 'a', 'name': '阿蓝'};
  @override
  List<Json> get members => [
    me,
    {'id': 'b', 'name': '阿橙'},
  ];
  @override
  List<Json> get messages => history;
  @override
  List<Json> get npcEntities => [
    {'id': 'ning', 'kind': 'person', 'name': '阿宁'},
  ];

  @override
  Future<void> refreshPrivateJournals() async {}

  @override
  Future<List<Json>> searchMemories(String question) async {
    queries.add(question);
    if (offline) throw const ApiFailure(503, '无法连接');
    if (slowSearch != null) return slowSearch!.future;
    if (withdrawn || !question.contains('面馆')) return [];
    return [
      {
        'kind': 'place',
        'key': 'place/1',
        'title': '桂花面馆',
        'excerpt': '那天是阿宁推荐的。',
        'version': 'v1',
      },
    ];
  }

  @override
  Future<void> shareMemorySource(Json source) async =>
      sharedKey = source['key'];

  void changed({bool retractSource = false}) {
    withdrawn = retractSource;
    revision++;
    notifyListeners();
  }
}

Json _message(int seq, String text) => {
  'id': 'm$seq',
  'seq': seq,
  'author_id': seq.isOdd ? 'b' : 'a',
  'created_at': DateTime.utc(2026, 6, 1, 12, seq).toIso8601String(),
  'text': text,
};

Future<void> _launch(
  WidgetTester t,
  _MemoryStore store, {
  Size size = const Size(393, 852),
}) async {
  await t.binding.setSurfaceSize(size);
  addTearDown(() => t.binding.setSurfaceSize(null));
  await t.pumpWidget(MemoweApp(store: store));
  await t.pumpAndSettle();
}

Finder _key(String key) => find.byKey(ValueKey(key));

Future<void> _tap(WidgetTester t, Finder target) async {
  await t.ensureVisible(target);
  await t.tap(target);
  await t.pumpAndSettle();
}

Future<void> _open(WidgetTester t) => _tap(t, _key('chat-search-entry'));

Future<void> _query(WidgetTester t, String words, {bool settle = true}) async {
  await t.enterText(_key('chat-search-query'), words);
  await t.pump();
  await t.tap(_key('chat-search-submit'));
  if (settle) {
    await t.pumpAndSettle();
  } else {
    await t.pump();
  }
}

void main() {
  testWidgets(
    'one top search opens from every tab and settings on a small phone',
    (t) async {
      await _launch(t, _MemoryStore(), size: const Size(320, 690));
      expect(find.text('Memowe'), findsNothing);
      expect(find.text('阿橙'), findsNothing);
      expect(find.byTooltip('新建约定'), findsNothing);
      final entry = _key('chat-search-entry');
      final tabs = find.byType(NavigationDestination);
      expect(tabs, findsNWidgets(4));
      expect(find.byTooltip('成员与服务器'), findsNothing);
      expect(find.text('设置'), findsNothing);
      final top = t.getCenter(entry).dy;
      for (var tab = 0; tab < 4; tab++) {
        await _tap(t, tabs.at(tab));
        expect(find.byTooltip('搜索').hitTestable(), findsOneWidget);
        expect(t.getCenter(entry).dy, closeTo(top, 2));
        expect(_key('chat-plugins-entry'), findsNothing);
        expect(_key('settings-entry').hitTestable(), findsOneWidget);
        await _open(t);
        expect(_key('chat-search-query').hitTestable(), findsOneWidget);
        expect(entry, findsNothing);
        await _tap(t, find.byType(BackButton));
        expect(
          t.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
          tab,
        );
      }
      await _tap(t, _key('settings-entry'));
      expect(_key('chat-plugins-entry'), findsOneWidget);
      await _open(t);
      await _tap(t, find.byType(BackButton));
      final sections = [
        ('settings-pair', '两人资料', find.text('阿橙')),
        ('settings-chat', '聊天与通知', _key('settings-agent-name')),
        ('settings-account', '账号与数据', find.text('退出本机登录')),
      ];
      expect(_key('settings-agent-name'), findsNothing);
      for (final (key, label, content) in sections) {
        expect(
          find.descendant(of: _key(key), matching: find.text(label)),
          findsOneWidget,
        );
        await _tap(t, _key(key));
        expect(content, findsOneWidget);
        await _open(t);
        expect(_key('chat-search-query').hitTestable(), findsOneWidget);
        await _tap(t, find.byType(BackButton));
        expect(content, findsOneWidget);
        await _tap(t, find.byType(BackButton));
        expect(_key(key), findsOneWidget);
      }
    },
  );

  testWidgets('search from an NPC opens sources and can jump to a chat hit', (
    t,
  ) async {
    final store = _MemoryStore()..history.add(_message(1, '面馆的二楼还有空位。'));
    await _launch(t, store);
    final composer = _key('chat-composer');
    await t.enterText(composer, '等我选个位置');
    await _tap(t, find.byType(NavigationDestination).at(3));
    await _tap(t, find.text('阿宁'));
    expect(find.text('人物关系'), findsOneWidget);
    await _open(t);
    await _tap(t, find.byType(BackButton));
    expect(find.text('人物关系'), findsOneWidget);
    await _open(t);
    await _query(t, '面馆');
    await _tap(t, find.text('桂花面馆'));
    expect(find.text('地点足迹'), findsOneWidget);
    await _tap(t, find.byType(BackButton));
    expect(
      t.widget<TextField>(_key('chat-search-query')).controller!.text,
      '面馆',
    );
    await _tap(t, _key('search-message-m1'));
    final hit = _key('chat-message-m1').hitTestable();
    expect(hit, findsOneWidget);
    expect(t.widget<Semantics>(hit).properties.selected, isTrue);
    expect(t.widget<TextField>(composer).controller!.text, '等我选个位置');
    expect(_key('chat-plugins-entry'), findsNothing);
    await _tap(t, _key('settings-entry'));
    await _tap(t, _key('chat-plugins-entry'));
    if (const String.fromEnvironment(
          'MEMOWE_CHAT_PLAY_PLUGINS',
          defaultValue: '1',
        ) ==
        '1') {
      await _tap(t, find.text('今晚吃什么'));
      expect(store.pluginReads, contains('chat-play/state/dinner'));
      await _tap(t, find.text('在聊天中打开面板'));
    } else {
      Navigator.of(t.element(find.text('聊天插件').last)).pop();
      await t.pumpAndSettle();
      await _tap(t, find.byType(BackButton));
    }
    expect(hit, findsOneWidget);
    await t.enterText(composer, '想坐靠窗的位置');
    await _tap(t, find.byType(BackButton));
    expect(_key('search-message-m1'), findsOneWidget);
    await _tap(t, find.byType(BackButton));
    expect(find.text('人物关系'), findsOneWidget);
    await _tap(t, find.byType(BackButton));
    await _tap(t, find.byType(NavigationDestination).first);
    expect(t.widget<TextField>(composer).controller!.text, '想坐靠窗的位置');
  });

  testWidgets('opening a chat match preserves a private journal in progress', (
    t,
  ) async {
    final store = _MemoryStore()..history.add(_message(1, '明天去面馆见面'));
    await _launch(t, store);
    await _tap(t, find.byType(NavigationDestination).at(2));
    await _tap(t, find.byTooltip('写手记'));
    final body = _key('journal-body');
    await t.enterText(body, '今天想起一起吃面的事');
    await _open(t);
    await _query(t, '面馆');
    await _tap(t, _key('search-message-m1'));
    expect(_key('chat-message-m1').hitTestable(), findsOneWidget);
    await _tap(t, find.byType(BackButton));
    expect(_key('search-message-m1'), findsOneWidget);
    await _tap(t, find.byType(BackButton));
    expect(t.widget<TextField>(body).controller!.text, '今天想起一起吃面的事');
    expect(store.privateJournals, isEmpty);
  });

  testWidgets(
    'shared sources open, share to chat and disappear when withdrawn',
    (t) async {
      final store = _MemoryStore();
      await _launch(t, store);
      await _open(t);
      await _query(t, '阿宁推荐的面馆？');
      await _tap(t, find.text('桂花面馆'));
      expect(find.text('地点足迹'), findsOneWidget);
      await _tap(t, find.byType(BackButton));
      await _tap(t, find.text('发到聊天'));
      expect(store.sharedKey, 'place/1');
      expect(find.byType(Checkbox), findsNothing);
      store.changed(retractSource: true);
      await t.pumpAndSettle();
      expect(find.text('桂花面馆'), findsNothing);
    },
  );

  testWidgets(
    'chat header searches both kinds and opens a deep hit in the editable conversation',
    (t) async {
      final store = _MemoryStore();
      for (int i = 1; i <= 1200; i++) {
        store.history.add(_message(i, i == 31 ? '面馆的二楼还有空位。' : '第 $i 条对话'));
      }
      await _launch(t, store);
      expect(_key('chat-message-m31'), findsNothing);
      await t.enterText(find.byType(TextField), '还没发出的草稿');
      await _open(t);
      await _query(t, '面馆');
      expect(_key('search-message-m31'), findsOneWidget);
      expect(find.text('桂花面馆'), findsOneWidget);

      await _tap(t, _key('search-message-m31'));
      final selected = _key('chat-message-m31');
      expect(selected.hitTestable(), findsOneWidget);
      expect(t.widget<Semantics>(selected).properties.selected, isTrue);
      expect(_key('chat-message-m30'), findsOneWidget);
      expect(_key('chat-message-m32'), findsOneWidget);
      expect(_key('chat-message-m1200'), findsNothing);
      expect(
        t.widget<TextField>(find.byType(TextField)).controller!.text,
        '还没发出的草稿',
      );
      await _tap(t, _key('chat-search-latest'));
      expect(_key('chat-message-m1200').hitTestable(), findsOneWidget);
      expect(_key('chat-message-m31'), findsNothing);
    },
  );

  testWidgets(
    'cached messages stay searchable offline and withdrawals disappear',
    (t) async {
      final store = _MemoryStore()..offline = true;
      store.history.addAll([
        _message(1, '等你到家再说'),
        {..._message(2, '到家了'), 'withdrawn': true},
      ]);
      await _launch(t, store);
      await _open(t);
      await _query(t, '到家');
      expect(_key('search-message-m1'), findsOneWidget);
      expect(_key('search-message-m2'), findsNothing);
      expect(find.text('共同回忆暂时无法加载'), findsOneWidget);
      store.history[0] = {...store.history[0], 'text': '', 'withdrawn': true};
      store.offline = false;
      store.changed();
      await t.pumpAndSettle();
      expect(_key('search-message-m1'), findsNothing);
      expect(find.text('没有找到相关记录'), findsOneWidget);
    },
  );

  testWidgets('chat history remains usable while remote memories load', (
    t,
  ) async {
    final store = _MemoryStore()..slowSearch = Completer<List<Json>>();
    store.history.addAll([for (var i = 1; i <= 9; i++) _message(i, '夜航日志 $i')]);
    await _launch(t, store);
    await _open(t);
    await _query(t, '夜航', settle: false);
    expect(_key('search-message-m9'), findsOneWidget);
    final chatOnly = find.widgetWithText(ChoiceChip, '聊天记录');
    await t.tap(chatOnly);
    await t.pump();
    final oldest = _key('search-message-m1');
    final list = find
        .ancestor(
          of: _key('search-message-m9'),
          matching: find.byType(Scrollable),
        )
        .first;
    await t.scrollUntilVisible(oldest, 250, scrollable: list);
    expect(oldest, findsOneWidget);
    store.slowSearch!.complete([]);
    await t.pumpAndSettle();
    await _tap(t, oldest);
    expect(_key('chat-message-m1').hitTestable(), findsOneWidget);
  });

  testWidgets(
    'typing a new query immediately replaces hits and ignores older server results',
    (t) async {
      final store = _MemoryStore()..slowSearch = Completer<List<Json>>();
      store.history.addAll([
        _message(1, '行李箱放在家里'),
        _message(2, '记得把 Camera 装进行李箱'),
        _message(3, '只有 CAMERA 在桌上'),
      ]);
      await _launch(t, store);
      await _open(t);
      await _query(t, '旧照片', settle: false);
      await t.pump(const Duration(milliseconds: 400));
      expect(store.queries, contains('旧照片'));
      final old = store.slowSearch!;
      store.slowSearch = null;
      await _query(t, '  行李箱  camera ');
      expect(_key('search-message-m2'), findsOneWidget);
      expect(_key('search-message-m1'), findsNothing);
      expect(_key('search-message-m3'), findsNothing);
      old.complete([
        {
          'key': 'place/9',
          'kind': 'place',
          'title': '旧查询的结果',
          'version': 'old',
        },
      ]);
      await t.pumpAndSettle();
      expect(find.text('旧查询的结果'), findsNothing);
      await t.enterText(_key('chat-search-query'), '');
      await t.pumpAndSettle();
      expect(_key('search-message-m2'), findsNothing);
    },
  );

  testWidgets(
    'search is always available and cannot be removed from a plugin list',
    (t) async {
      await _launch(t, _MemoryStore());
      expect(find.byTooltip('搜索'), findsOneWidget);
      await _tap(t, _key('settings-entry'));
      await _tap(t, _key('chat-plugins-entry'));
      expect(find.text('发起约定'), findsOneWidget);
      expect(find.text('找回共同回忆'), findsNothing);
      expect(find.text('搜索'), findsNothing);
    },
  );
}
