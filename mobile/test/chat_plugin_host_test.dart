// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:memowe/app.dart';
import 'package:memowe/plugins/child_visit/child_visit.dart';
import 'package:memowe/store.dart';

class _HostStore extends MemoweStore {
  _HostStore() {
    ready = true;
    token = 'local-test';
  }

  final pinned = {ChatPlugin.childVisit, ChatPlugin.memoryCard};
  final picked = <String>[];
  @override
  final messages = <Json>[];
  final pickedFiles = <String, Json>{};
  final fileActions = <({String action, String id, Json? metadata})>[];
  String? nextAsset;
  String? sentAsset;
  bool listening = false;
  int reads = 0;

  @override
  bool hasChatPlugin(ChatPlugin plugin) => pinned.contains(plugin);

  @override
  Future<void> setChatPlugin(ChatPlugin plugin, bool added) async {
    if (added) {
      pinned.add(plugin);
    } else {
      pinned.remove(plugin);
    }
    notifyListeners();
  }

  @override
  Future<String?> pickAsset(
    String kind, {
    required BuildContext context,
  }) async {
    picked.add(kind);
    return nextAsset;
  }

  @override
  Future<void> send(
    String text, {
    String? activityId,
    String? assetId,
    String? replyId,
    String? stickerId,
  }) async {
    sentAsset = assetId;
  }

  @override
  Json? chatFile(String id) => pickedFiles[id];

  @override
  Future<void> openChatFile(String id, {Json? metadata}) async {
    fileActions.add((action: 'open', id: id, metadata: metadata));
  }

  @override
  Future<void> saveChatFile(String id, {Json? metadata}) async {
    fileActions.add((action: 'save', id: id, metadata: metadata));
  }

  void withdrawOnlyMessage() {
    messages.single['withdrawn'] = true;
    notifyListeners();
  }

  @override
  bool listensToChatPlugin(ChatPlugin plugin) =>
      plugin == ChatPlugin.childVisit && listening;

  @override
  Future<void> setChatPluginListening(ChatPlugin plugin, bool enabled) async {
    if (enabled == listening) return;
    listening = enabled;
    notifyListeners();
  }

  @override
  ChildVisitRequest bindChatPlugin(String slug) {
    expect(slug, 'child-visit');
    return (method, action, body) async {
      expect(action, anyOf('state', 'presence'));
      reads++;
      return {
        'enabled': listening,
        'partner_enabled': false,
        'can_invite': false,
        'visit': null,
      };
    };
  }
}

void main() {
  const included =
      String.fromEnvironment('MEMOWE_CHILD_VISIT_PLUGIN', defaultValue: '1') ==
      '1';
  const playIncluded =
      String.fromEnvironment('MEMOWE_CHAT_PLAY_PLUGINS', defaultValue: '1') ==
      '1';
  testWidgets(
    'attachments, stickers and plugin pins work independently on a narrow phone',
    (t) async {
      await t.binding.setSurfaceSize(const Size(320, 690));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final store = _HostStore();
      await t.pumpWidget(MemoweApp(store: store));
      await t.pumpAndSettle();

      Future<void> tap(Finder finder) async {
        await t.ensureVisible(finder);
        await t.tap(finder);
        await t.pumpAndSettle();
      }

      final attach = find.byKey(const ValueKey('chat-attachment-entry'));
      final plugins = find.byKey(const ValueKey('chat-plugins-entry'));
      final composer = find.byKey(const ValueKey('chat-composer'));
      final stickers = find.byTooltip('双人表情');
      expect(attach.hitTestable(), findsOneWidget);
      expect(plugins, findsNothing);
      expect(composer.hitTestable(), findsOneWidget);
      expect(stickers.hitTestable(), findsOneWidget);
      expect(find.byTooltip('添加附件'), findsOneWidget);
      await t.enterText(composer, '一会儿见');
      await tap(attach);
      expect(find.text('照片'), findsOneWidget);
      expect(find.text('文件'), findsOneWidget);
      expect(find.text('聊天插件'), findsNothing);
      await tap(find.text('照片'));
      expect(store.picked, ['photo']);
      expect(find.byType(BottomSheet), findsNothing);
      expect(t.widget<TextField>(composer).controller!.text, '一会儿见');

      await tap(find.byKey(const ValueKey('settings-entry')));
      await tap(plugins);
      expect(find.text('真实照片'), findsNothing);
      expect(find.text('3D 模型'), findsNothing);
      expect(find.text('双人回忆卡'), findsOneWidget);
      expect(find.text('今晚吃什么'), playIncluded ? findsOneWidget : findsNothing);
      final appointment = find.text('发起约定');
      final more = find.text('更多插件');
      expect(t.getCenter(appointment).dy, greaterThan(t.getCenter(more).dy));
      await tap(find.byTooltip('添加发起约定'));
      expect(store.hasChatPlugin(ChatPlugin.appointment), isTrue);
      final catalogList = find.descendant(
        of: find.byType(BottomSheet),
        matching: find.byType(Scrollable),
      );
      t.state<ScrollableState>(catalogList).position.jumpTo(0);
      await t.pumpAndSettle();
      expect(
        t.getCenter(appointment).dy,
        greaterThan(t.getCenter(find.text('已添加')).dy),
      );
      if (more.evaluate().isNotEmpty) {
        expect(t.getCenter(appointment).dy, lessThan(t.getCenter(more).dy));
      }
      Navigator.of(t.element(appointment)).pop();
      await t.pumpAndSettle();
      await tap(plugins);
      await tap(find.byTooltip('移除发起约定'));
      expect(store.hasChatPlugin(ChatPlugin.appointment), isFalse);
      expect(t.getCenter(appointment).dy, greaterThan(t.getCenter(more).dy));
      Navigator.of(t.element(appointment)).pop();
      await t.pumpAndSettle();

      await tap(find.byType(BackButton));
      await tap(stickers);
      expect(find.text('自制表情'), findsOneWidget);
      Navigator.of(t.element(find.text('自制表情'))).pop();
      await t.pumpAndSettle();
      expect(t.widget<TextField>(composer).controller!.text, '一会儿见');
      store.nextAsset = 'shared-file';
      store.pickedFiles['shared-file'] = {
        'id': 'shared-file',
        'name': '旅行清单.txt',
        'size': 37,
        'mime_type': 'text/plain',
      };
      await tap(attach);
      await tap(find.text('文件'));
      expect(store.picked, ['photo', 'file']);
      expect(find.textContaining('旅行清单.txt'), findsOneWidget);
      expect(t.widget<TextField>(composer).controller!.text, '一会儿见');
      await tap(find.byTooltip('发送'));
      expect(store.sentAsset, 'shared-file');
    },
  );

  testWidgets(
    'a received file can be opened or saved until its message is withdrawn',
    (t) async {
      final store = _HostStore();
      final file = {
        'id': 'asset-19',
        'name': '一起旅行（最终版）.pdf',
        'size': 1234,
        'mime_type': 'application/pdf',
      };
      store.messages.add({
        'id': 'message-19',
        'seq': 1,
        'author_id': 'peer',
        'asset_id': file['id'],
        'file': file,
        'text': '',
      });
      await t.pumpWidget(MemoweApp(store: store));
      await t.pumpAndSettle();
      final card = find.byKey(const ValueKey('chat-file-asset-19'));
      final save = find.byTooltip('保存文件');
      expect(card.hitTestable(), findsOneWidget);
      expect(find.text('一起旅行（最终版）.pdf'), findsOneWidget);
      await t.tap(card);
      await t.pumpAndSettle();
      await t.tap(save);
      await t.pumpAndSettle();
      expect(store.fileActions.map((call) => (call.action, call.id)), [
        ('open', 'asset-19'),
        ('save', 'asset-19'),
      ]);
      for (final call in store.fileActions) {
        expect(call.metadata, file);
      }
      store.withdrawOnlyMessage();
      await t.pumpAndSettle();
      expect(card, findsNothing);
      expect(save, findsNothing);
      expect(find.text('一起旅行（最终版）.pdf'), findsNothing);
    },
  );

  testWidgets(
    'plugin pin and local activation are separate, only visible chat hosts visits',
    (t) async {
      final store = _HostStore();
      await t.pumpWidget(MemoweApp(store: store));
      await t.pumpAndSettle();
      expect(find.byType(ChildVisitSlot), findsNothing);
      await t.tap(find.byKey(const ValueKey('settings-entry')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('chat-plugins-entry')));
      await t.pumpAndSettle();
      expect(find.text('小孩来访'), included ? findsOneWidget : findsNothing);
      expect(store.reads, 0);
      if (included) {
        await t.tap(find.text('小孩来访'));
        await t.pumpAndSettle();
        expect(find.text('开启我的来访邀请'), findsOneWidget);
        expect(store.reads, 1);
        await t.tap(find.byType(BackButton));
      } else {
        Navigator.of(t.element(find.text('聊天插件').last)).pop();
        await t.pumpAndSettle();
        await t.tap(find.byType(BackButton));
      }
      await t.pumpAndSettle();
      await store.setChatPluginListening(ChatPlugin.childVisit, true);
      await t.pumpAndSettle();
      expect(
        find.byType(ChildVisitSlot),
        included ? findsOneWidget : findsNothing,
      );
      await t.tap(find.text('记恋').last);
      await t.pumpAndSettle();
      expect(find.byType(ChildVisitSlot, skipOffstage: false), findsNothing);
      final before = store.reads;
      await t.pump(const Duration(minutes: 1));
      expect(store.reads, before);
      await t.tap(find.text('聊天').last);
      await t.pumpAndSettle();
      expect(store.reads, included ? before + 1 : 0);
      await t.pumpWidget(const SizedBox.shrink());
    },
  );
}
