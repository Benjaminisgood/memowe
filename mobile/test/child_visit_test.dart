import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:memowe/plugins/child_visit/child_visit.dart';

Map<String, dynamic> _visit({bool mine = false, bool theirs = false}) => {
  'id': 'visit-1',
  'status': mine && theirs ? 'active' : 'invited',
  'my_accepted': mine,
  'partner_accepted': theirs,
  'expires_at': DateTime.now()
      .toUtc()
      .add(const Duration(hours: 1))
      .toIso8601String(),
  'messages': [
    if (mine && theirs)
      {'id': 'opening', 'speaker': 'child', 'text': '看！我的积木有一扇小门。'},
  ],
};

class _VisitService {
  bool enabled = false, partnerEnabled = true;
  Map<String, dynamic>? visit;
  final actions = <String>[];
  final messageIds = <String>[];
  bool loseFirstReply = false;
  Completer<Map<String, dynamic>>? slowMessage, slowRead;

  Map<String, dynamic> get state => {
    'enabled': enabled,
    'partner_enabled': partnerEnabled,
    'can_invite': enabled && partnerEnabled && visit == null,
    'visit': visit,
  };

  Future<Map<String, dynamic>> call(
    String method,
    String action,
    Map<String, dynamic>? body,
  ) async {
    actions.add(action);
    if (method == 'GET') {
      if (slowRead != null) return slowRead!.future;
      return action == 'presence' && visit != null
          ? {
              ...state,
              'visit': {...visit!, 'messages': <Map<String, dynamic>>[]},
            }
          : state;
    }
    switch (action) {
      case 'preferences':
        enabled = body!['enabled'];
        if (!enabled) visit = null;
      case 'invite':
        visit = _visit();
      case 'decision':
        visit = body!['accept'] == true ? _visit(mine: true) : null;
      case 'message':
        messageIds.add(body!['id']);
        if (loseFirstReply && messageIds.length == 1) {
          throw Exception('这次回复暂未送达');
        }
        if (slowMessage != null) return slowMessage!.future;
        visit = {
          ...visit!,
          'messages': [
            ...visit!['messages'],
            {'id': body['id'], 'speaker': 'me', 'text': body['text']},
            {'id': 'answer', 'speaker': 'child', 'text': '给门口的小蜗牛也留一块吧。'},
          ],
        };
      case 'end':
        visit = null;
    }
    return state;
  }
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  await tester.ensureVisible(target);
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'enabling and asking for a visit require separate decisions; failed sends retain their id',
    (t) async {
      final service = _VisitService()..loseFirstReply = true;
      final preferences = <bool>[];
      await t.pumpWidget(
        MaterialApp(
          home: ChildVisitPage(
            request: service.call,
            onEnabledChanged: preferences.add,
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('开启我的来访邀请'), findsOneWidget);
      expect(service.actions, ['state']);
      expect(find.byType(TextField), findsNothing);
      await _tap(t, find.text('开启我的来访邀请'));
      expect(preferences.last, true);
      await _tap(t, find.text('现在发起邀请'));
      expect(find.text('同意这次来访'), findsOneWidget);
      expect(find.text('AI 小孩'), findsNothing);
      await _tap(t, find.text('同意这次来访'));
      expect(find.text('对方 · 待回应'), findsOneWidget);
      expect(find.byType(TextField), findsNothing);
      service.visit = _visit(mine: true, theirs: true);
      await t.pump(const Duration(seconds: 5));
      await t.pumpAndSettle();
      expect(find.text('看！我的积木有一扇小门。'), findsOneWidget);
      expect(find.text('AI 小孩'), findsOneWidget);

      await t.enterText(find.byType(TextField), '门口还有什么呀？');
      await t.pump();
      await _tap(t, find.byTooltip('发送到来访房间'));
      expect(find.text('门口还有什么呀？'), findsOneWidget);
      await _tap(t, find.byTooltip('发送到来访房间'));
      expect(service.messageIds.length, 2);
      expect(service.messageIds.toSet().length, 1);
      expect(find.text('给门口的小蜗牛也留一块吧。'), findsOneWidget);
      await _tap(t, find.text('结束来访'));
      expect(find.byType(TextField), findsNothing);
      await _tap(t, find.byTooltip('关闭插件'));
      expect(preferences.last, false);
    },
  );

  testWidgets(
    'a quiet slot only surfaces invitations in foreground and hides them on background',
    (t) async {
      final service = _VisitService()..enabled = true;
      var opened = 0;
      final preferences = <bool>[];
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ChildVisitSlot(
              request: service.call,
              onEnabledChanged: preferences.add,
              onOpen: () => opened++,
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.byType(ListTile), findsNothing);
      service.visit = _visit();
      await t.pump(const Duration(seconds: 30));
      await t.pumpAndSettle();
      expect(find.text('查看这次邀请'), findsOneWidget);
      await _tap(t, find.text('小孩想来串个门'));
      expect(opened, 1);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await t.pump();
      expect(find.byType(ListTile), findsNothing);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      final reads = service.actions.length;
      await t.pump(const Duration(minutes: 2));
      expect(service.actions.length, reads);
      service.enabled = false;
      service.visit = null;
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await t.pumpAndSettle();
      expect(find.byType(ListTile), findsNothing);
      expect(preferences, [false]);
    },
  );

  testWidgets(
    'ending an active visit discards even an already in-flight child reply',
    (t) async {
      final service = _VisitService()
        ..enabled = true
        ..visit = _visit(mine: true, theirs: true);
      final responseBeforeEnding = service.state;
      service.slowMessage = Completer();
      await t.pumpWidget(
        MaterialApp(
          home: ChildVisitPage(request: service.call, onEnabledChanged: (_) {}),
        ),
      );
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField), '给蜗牛的积木');
      await t.pump();
      await t.tap(find.byTooltip('发送到来访房间'));
      await t.pump();
      expect(find.text('小孩正在想怎么回……'), findsOneWidget);
      await _tap(t, find.text('结束来访'));
      service.slowMessage!.complete(responseBeforeEnding);
      await t.pumpAndSettle();
      expect(find.text('下次敲门时见'), findsOneWidget);
      expect(find.byType(TextField), findsNothing);
      expect(find.text('看！我的积木有一扇小门。'), findsNothing);
    },
  );

  testWidgets(
    'rebuilding the chat leaves polling alone, a covered chat discards a late invitation',
    (t) async {
      final service = _VisitService()..enabled = true;
      final prefs = <bool>[];
      final navigator = GlobalKey<NavigatorState>();
      Widget app() => MaterialApp(
        navigatorKey: navigator,
        home: Scaffold(
          body: ChildVisitSlot(
            request: (method, action, body) =>
                service.call(method, action, body),
            onEnabledChanged: prefs.add,
            onOpen: () {},
          ),
        ),
      );
      await t.pumpWidget(app());
      await t.pumpAndSettle();
      await t.pumpWidget(app());
      await t.pumpAndSettle();
      expect(service.actions, ['presence']);
      final delayed = Completer<Map<String, dynamic>>();
      service.slowRead = delayed;
      await t.pump(const Duration(seconds: 30));
      expect(service.actions, ['presence', 'presence']);
      navigator.currentState!.push<void>(
        MaterialPageRoute(builder: (_) => const Scaffold(body: Text('另一页'))),
      );
      await t.pumpAndSettle();
      delayed.complete({...service.state, 'visit': _visit()});
      service.slowRead = null;
      service.enabled = false;
      await t.pump(const Duration(minutes: 2));
      expect(service.actions.length, 2);
      navigator.currentState!.pop();
      await t.pumpAndSettle();
      expect(service.actions.length, 3);
      expect(find.text('小孩想来串个门'), findsNothing);
      expect(prefs, [false]);
    },
  );
}
