import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:memowe/app.dart';
import 'package:memowe/store.dart';

class _AgentStore extends MemoweStore {
  _AgentStore() {
    ready = true;
    token = 'agent-test';
  }
  String current = 'member-a';
  @override
  String agentName = 'AI';
  @override
  Future<void> setAgentName(String name) async {
    agentName = name;
    notifyListeners();
  }

  final edits = <({String id, String text, int version})>[];
  @override
  Future<void> editChatMessage(String id, String text, int version) async {
    edits.add((id: id, text: text, version: version));
    final message = messages.firstWhere((m) => m['id'] == id);
    message.addAll({
      'text': text,
      'edit_version': version + 1,
      'edited_at': '2026-12-03T01:00:00Z',
    });
    notifyListeners();
  }

  bool sameName = false;
  @override
  List<Json> get members => [
    {'id': 'member-a', 'name': '小满'},
    {'id': 'member-b', 'name': sameName ? '小满' : '海盐'},
  ];
  @override
  Json get me => members.firstWhere((m) => m['id'] == current);
  @override
  final messages = <Json>[];
  @override
  final npcEntities = <Json>[];
  final sends = <({String text, String? reply, String author})>[];
  final reviews = <({String id, String who, bool approve})>[];
  final retries = <String>[];
  final revisions = <int>[];
  Completer<void>? slow;
  @override
  Future<void> send(
    String text, {
    String? activityId,
    String? assetId,
    String? replyId,
    String? stickerId,
  }) async {
    sends.add((text: text, reply: replyId, author: current));
    messages.add({
      'id': 'message-${sends.length}',
      'seq': messages.length + 1,
      'author_id': current,
      'text': text,
      'reply_id': ?replyId,
    });
    notifyListeners();
  }

  @override
  Future<void> reviewAgentTurn(String id, bool approve, int revision) async {
    revisions.add(revision);
    reviews.add((id: id, who: current, approve: approve));
    if (slow != null) await slow!.future;
  }

  @override
  Future<void> retryAgentTurn(String id) async {
    retries.add(id);
  }

  void showCard(
    String status, {
    String tool = 'edit_plan',
    List<String> approved = const [],
    String? declinedBy,
    String text = '我拟好了新的时间。',
    int revision = 0,
    Json? proposal,
    String? resultId,
    List<Json> citations = const [],
  }) {
    messages.removeWhere((m) => m['id'] == 'turn');
    messages.add({
      'id': 'turn',
      'seq': 99,
      'author_id': null,
      'role': 'assistant',
      'text': text,
      'agent_card': {
        'id': 'turn',
        'revision': revision,
        'requester_id': 'member-a',
        'status': status,
        'approved_by': approved,
        'declined_by': declinedBy,
        'tool': tool,
        'proposed': proposal ?? {},
        'result_id': resultId,
        'citations': citations,
      },
    });
    notifyListeners();
  }

  void switchMember(String id) {
    current = id;
    notifyListeners();
  }
}

Finder _key(String s) => find.byKey(ValueKey(s));
final composer = _key('chat-composer');
const plan = {
  'title': '看电影',
  'date': '2026-12-06',
  'time_note': '下午',
  'before': {'title': '看电影', 'date': '2026-12-05', 'time_note': '晚上'},
};

Future<void> _tap(WidgetTester t, Finder f) async {
  await t.ensureVisible(f);
  await t.tap(f);
  await t.pumpAndSettle();
}

Future<void> _open(WidgetTester t, _AgentStore store) async {
  await t.binding.setSurfaceSize(const Size(393, 852));
  addTearDown(() => t.binding.setSurfaceSize(null));
  await t.pumpWidget(MemoweApp(store: store));
  await t.pumpAndSettle();
}

void main() {
  testWidgets(
    'NPC receipt opens the recorded object without approval prompts',
    (t) async {
      final store = _AgentStore()
        ..npcEntities.add({'id': 'camera', 'kind': 'object', 'name': '海鸥相机'})
        ..showCard(
          'applied',
          tool: 'maintain_npcs',
          text: '已整理 NPC 记录。',
          resultId: 'camera',
        );
      await _open(t, store);
      expect(find.text('已整理 NPC 记录。'), findsOneWidget);
      expect(find.text('两人已同意 · 已完成'), findsNothing);
      expect(_key('agent-approve-turn'), findsNothing);
      await _tap(t, find.text('查看 NPC'));
      expect(find.text('物件卡'), findsOneWidget);
      expect(find.text('海鸥相机'), findsOneWidget);
    },
  );

  testWidgets(
    'both members send @AI as ordinary authored chat; suggestions stay in the composer',
    (t) async {
      final store = _AgentStore();
      await _open(t, store);
      await t.enterText(composer, 'hello@example');
      await t.pump();
      expect(_key('chat-mention-ai'), findsNothing);
      await _tap(t, find.byTooltip('发送'));
      await t.enterText(composer, '＠');
      await t.pump();
      await _tap(t, _key('chat-mention-ai'));
      expect(t.widget<TextField>(composer).controller!.text, '@AI ');
      await t.enterText(composer, '@AI 周末适合做什么？');
      await _tap(t, find.byTooltip('发送'));
      store.switchMember('member-b');
      await t.pump();
      await t.enterText(composer, '＠AI，帮我们写手记');
      await _tap(t, find.byTooltip('发送'));
      expect(store.sends.map((s) => s.text), [
        'hello@example',
        '@AI 周末适合做什么？',
        '＠AI，帮我们写手记',
      ]);
      expect(store.sends.map((s) => s.author), [
        'member-a',
        'member-a',
        'member-b',
      ]);
      expect(store.reviews, isEmpty);
      await t.longPress(find.text('@AI 周末适合做什么？'));
      await t.pumpAndSettle();
      expect(find.text('交给 AI 助手'), findsNothing);
      expect(find.text('回应这条消息'), findsOneWidget);
      Navigator.of(t.element(find.text('回应这条消息'))).pop();
      await t.pumpAndSettle();
      await _tap(t, _key('settings-entry'));
      await _tap(t, _key('chat-plugins-entry'));
      expect(find.text('AI 助手'), findsNothing);
    },
  );

  testWidgets(
    'proposal shows exact changes and each member reviews from their own chat',
    (t) async {
      final store = _AgentStore()..showCard('review', proposal: plan);
      await _open(t, store);
      expect(find.text('AI'), findsOneWidget);
      expect(find.text('小满 发起'), findsOneWidget);
      expect(find.textContaining('2026-12-05 → 2026-12-06'), findsOneWidget);
      expect(find.textContaining('晚上 → 下午'), findsOneWidget);
      expect(find.text('海盐 · 待确认'), findsOneWidget);
      expect(store.reviews, isEmpty);
      final approve = _key('agent-approve-turn');
      store.slow = Completer<void>();
      await t.tap(approve);
      await t.pump();
      expect(t.widget<FilledButton>(approve).onPressed, isNull);
      store.slow!.complete();
      store.showCard('review', proposal: plan, approved: ['member-a']);
      await t.pumpAndSettle();
      expect(find.text('小满 · 已同意'), findsOneWidget);
      expect(approve, findsNothing);
      store.switchMember('member-b');
      await t.pumpAndSettle();
      await _tap(t, approve);
      store.showCard(
        'applied',
        approved: ['member-a', 'member-b'],
        proposal: plan,
        text: '约定已更新',
      );
      await t.pumpAndSettle();
      expect(find.text('两人已同意 · 已完成'), findsOneWidget);
      expect(approve, findsNothing);
      expect(store.reviews, [
        (id: 'turn', who: 'member-a', approve: true),
        (id: 'turn', who: 'member-b', approve: true),
      ]);
    },
  );

  testWidgets(
    'decline and stale cards have no action; errors can be retried only by requester',
    (t) async {
      final store = _AgentStore()
        ..switchMember('member-b')
        ..showCard('review', proposal: plan);
      await _open(t, store);
      await _tap(t, _key('agent-decline-turn'));
      store.showCard('declined', proposal: plan, declinedBy: 'member-b');
      await t.pumpAndSettle();
      expect(find.text('海盐不同意'), findsOneWidget);
      expect(find.text('同意'), findsNothing);
      store.showCard('stale', text: '原来那张约定已撤回');
      await t.pumpAndSettle();
      expect(find.text('提案已失效'), findsOneWidget);
      expect(_key('agent-approve-turn'), findsNothing);
      store.showCard('failed', text: 'AI 尚未连接');
      await t.pumpAndSettle();
      expect(_key('agent-retry-turn'), findsNothing);
      store.switchMember('member-a');
      await t.pump();
      await _tap(t, _key('agent-retry-turn'));
      expect(store.retries, ['turn']);
      expect(store.reviews.single, (
        id: 'turn',
        who: 'member-b',
        approve: false,
      ));
    },
  );

  testWidgets(
    'replying to a clarification keeps the draft and quotes the AI, not the initiating partner',
    (t) async {
      final store = _AgentStore()
        ..showCard('answered', tool: 'clarify', text: '你说的是哪天的约定？');
      await _open(t, store);
      await t.enterText(composer, '是周日那次。');
      await _tap(t, find.text('回复 AI'));
      expect(find.text('回应 AI'), findsOneWidget);
      expect(t.widget<TextField>(composer).controller!.text, '@AI 是周日那次。');
      await _tap(t, find.byTooltip('发送'));
      expect(store.sends.single, (
        text: '@AI 是周日那次。',
        reply: 'turn',
        author: 'member-a',
      ));
      expect(find.textContaining('↳ AI · 你说的是哪天的约定？'), findsOneWidget);
    },
  );
  testWidgets('an answer opens its cited shared source directly from chat', (
    t,
  ) async {
    final store = _AgentStore()
      ..showCard(
        'answered',
        tool: 'answer',
        text: '你们是在桂花面馆认识的。',
        citations: [
          {'kind': 'place', 'key': 'place/1', 'title': '桂花面馆'},
        ],
      );
    await _open(t, store);
    expect(_key('agent-approve-turn'), findsNothing);
    await _tap(t, _key('agent-citation-place/1'));
    expect(find.text('地点足迹'), findsOneWidget);
    expect(store.reviews, isEmpty);
  });

  testWidgets(
    'duplicate display names keep the sender and two reviewers distinct',
    (t) async {
      final store = _AgentStore()
        ..sameName = true
        ..showCard('review', proposal: plan, approved: ['member-a']);
      await _open(t, store);
      expect(find.text('小满（我） 发起'), findsOneWidget);
      expect(find.text('小满（对方） · 待确认'), findsOneWidget);
      store.switchMember('member-b');
      await t.pumpAndSettle();
      expect(find.text('小满（对方） · 已同意'), findsOneWidget);
      expect(find.text('小满（我） · 待确认'), findsOneWidget);
      expect(_key('agent-approve-turn'), findsOneWidget);
    },
  );

  testWidgets(
    'editing keeps the unsent draft, can be cancelled, and sends one revisioned edit when adding a mention',
    (t) async {
      final store = _AgentStore();
      store.messages.addAll([
        {
          'id': 'mine',
          'seq': 1,
          'text': '日落放到星期六吧',
          'author_id': 'member-a',
          'can_edit_text': true,
          'edit_version': 4,
        },
        {
          'id': 'theirs',
          'seq': 2,
          'text': '几点出发？',
          'author_id': 'member-b',
          'can_edit_text': false,
        },
      ]);
      await _open(t, store);
      await t.enterText(composer, '晚点再发的草稿');
      Future<void> edit() async {
        await t.longPress(find.text('日落放到星期六吧'));
        await t.pumpAndSettle();
        await _tap(t, find.text('编辑消息'));
      }

      await edit();
      expect(t.widget<TextField>(composer).controller!.text, '日落放到星期六吧');
      await t.enterText(composer, '要不要周六一起去');
      await _tap(t, _key('settings-entry'));
      await _tap(t, _key('settings-chat'));
      await _tap(t, find.byType(BackButton));
      await _tap(t, find.byType(BackButton));
      expect(t.widget<TextField>(composer).controller!.text, '要不要周六一起去');
      expect(find.byTooltip('保存编辑'), findsOneWidget);
      await _tap(t, find.byTooltip('取消编辑'));
      expect(t.widget<TextField>(composer).controller!.text, '晚点再发的草稿');
      expect(store.edits, isEmpty);
      await edit();
      await t.enterText(composer, '日落放到星期六吧 @AI');
      await _tap(t, find.byTooltip('保存编辑'));
      expect(store.edits, [(id: 'mine', text: '日落放到星期六吧 @AI', version: 4)]);
      expect(store.sends, isEmpty);
      expect(find.text('已编辑'), findsOneWidget);
      expect(t.widget<TextField>(composer).controller!.text, '晚点再发的草稿');
      await t.longPress(find.text('几点出发？'));
      await t.pumpAndSettle();
      expect(find.text('编辑消息'), findsNothing);
    },
  );

  testWidgets(
    'an edit conflict requires loading the newer text before saving',
    (t) async {
      final store = _AgentStore();
      final message = {
        'id': 'mine',
        'seq': 1,
        'text': '去公园吗',
        'author_id': 'member-a',
        'can_edit_text': true,
        'edit_version': 0,
      };
      store.messages.add(message);
      await _open(t, store);
      await t.longPress(find.text('去公园吗'));
      await t.pumpAndSettle();
      await _tap(t, find.text('编辑消息'));
      message.addAll({'text': '去公园看落日吗', 'edit_version': 1});
      store.switchMember('member-a');
      await t.pumpAndSettle();
      expect(
        t.widget<IconButton>(_key('chat-composer-submit')).onPressed,
        isNull,
      );
      await _tap(t, find.text('载入新版'));
      expect(t.widget<TextField>(composer).controller!.text, '去公园看落日吗');
      await t.enterText(composer, '@AI 去公园看落日吗');
      await _tap(t, find.byTooltip('保存编辑'));
      expect(store.edits.single.version, 1);
    },
  );

  testWidgets(
    'either member can rename the assistant in settings and use its name in chat',
    (t) async {
      final store = _AgentStore()
        ..showCard('answered', tool: 'clarify', text: '想约几点？');
      await _open(t, store);
      expect(find.byTooltip('给共同 AI 起名'), findsNothing);
      expect(_key('settings-agent-name'), findsNothing);
      await _tap(t, _key('settings-entry'));
      await _tap(t, _key('settings-chat'));
      await _tap(t, _key('settings-agent-name'));
      await t.enterText(_key('agent-name-input'), '桂 花');
      await _tap(t, _key('agent-name-save'));
      expect(store.agentName, '桂 花');
      expect(
        find.descendant(
          of: _key('settings-agent-name'),
          matching: find.text('桂 花'),
        ),
        findsOneWidget,
      );
      await _tap(t, find.byType(BackButton));
      await _tap(t, find.byType(BackButton));
      expect(find.text('桂 花'), findsOneWidget);
      await t.enterText(composer, '问一下＠桂 ');
      await t.pump();
      await _tap(t, _key('chat-mention-ai'));
      expect(t.widget<TextField>(composer).controller!.text, '问一下@桂 花 ');
      await t.enterText(composer, '七点可以吗？');
      await _tap(t, find.text('回复 桂 花'));
      expect(t.widget<TextField>(composer).controller!.text, '@桂 花 七点可以吗？');
      expect(find.text('回应 桂 花'), findsOneWidget);
      await _tap(t, find.byTooltip('发送'));
      expect(find.textContaining('↳ 桂 花 · 想约几点？'), findsOneWidget);
      store.switchMember('member-b');
      await t.pumpAndSettle();
      expect(find.byTooltip('给共同 AI 起名'), findsNothing);
      expect(_key('settings-agent-name'), findsNothing);
      await _tap(t, _key('settings-entry'));
      await _tap(t, _key('settings-chat'));
      await _tap(t, _key('settings-agent-name'));
      expect(
        t.widget<TextField>(_key('agent-name-input')).controller!.text,
        '桂 花',
      );
      await t.enterText(_key('agent-name-input'), '小熊');
      await _tap(t, _key('agent-name-save'));
      expect(store.agentName, '小熊');
      await _tap(t, find.byType(BackButton));
      await _tap(t, find.byType(BackButton));
      await t.enterText(composer, '@AI 再看一下');
      await _tap(t, find.byTooltip('发送'));
      expect(store.sends.last.text, '@AI 再看一下');
      await _tap(t, _key('chat-search-entry'));
      await _tap(t, find.widgetWithText(ChoiceChip, '聊天记录'));
      await t.enterText(_key('chat-search-query'), '想约几点');
      await t.pumpAndSettle();
      expect(
        find.descendant(
          of: _key('search-message-turn'),
          matching: find.textContaining('小熊'),
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets('each vote identifies the actual reviewed card revision', (
    t,
  ) async {
    final store = _AgentStore()
      ..showCard('review', proposal: plan, revision: 3);
    await _open(t, store);
    await _tap(t, _key('agent-approve-turn'));
    expect(store.revisions, [3]);
  });
}
