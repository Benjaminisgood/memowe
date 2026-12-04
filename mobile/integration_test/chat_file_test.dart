import 'dart:convert';
import 'dart:io';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:memowe/app.dart';
import 'package:memowe/store.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  const server = String.fromEnvironment('MEMOWE_TEST_CHAT_SERVER');
  testWidgets(
    'two members send and save the original bytes of a named document',
    (t) async {
      final store = MemoweStore();
      await store.initialize();
      expect(store.ready, isTrue, reason: store.error);
      expect(
        store.token,
        isEmpty,
        reason: 'Use an isolated simulator and server.',
      );
      await store.pair(server, '附件发送者');
      final invite = store.invite!;
      final workspace = await Directory.systemTemp.createTemp('chat-file-');
      const name = '两人的旅行清单.txt';
      final original = File('${workspace.path}/$name');
      final saved = File('${workspace.path}/received.txt');
      final content = utf8.encode('火车票\n两张入场券\n');
      await original.writeAsBytes(content);
      String? receivedName;

      // Supply a file and a save destination at the OS document-dialog boundary.
      // The normal iOS picker adapter reads the file, and Memowe handles both
      // members' local storage, outgoing queue, upload, sync and download.
      const channel = MethodChannel('miguelruivo.flutter.plugins.filepicker');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'any':
            return [
              {'name': name, 'path': original.path, 'size': content.length},
            ];
          case 'save':
            final arguments = call.arguments as Map;
            receivedName = arguments['fileName'] as String;
            await saved.writeAsBytes(arguments['bytes'] as Uint8List);
            return saved.path;
          default:
            throw UnimplementedError(call.method);
        }
      });
      addTearDown(() async {
        messenger.setMockMethodCallHandler(channel, null);
        if (await workspace.exists()) await workspace.delete(recursive: true);
      });

      Future<void> waitFor(bool Function() predicate) async {
        final until = DateTime.now().add(const Duration(seconds: 25));
        while (!predicate() && DateTime.now().isBefore(until)) {
          await t.pump(const Duration(milliseconds: 50));
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
        expect(predicate(), isTrue, reason: store.error);
      }

      Future<void> tap(Finder finder) async {
        await t.ensureVisible(finder);
        await t.tap(finder);
        await t.pumpAndSettle();
      }

      await t.pumpWidget(MemoweApp(store: store));
      await t.pumpAndSettle();
      await tap(find.byTooltip('添加附件'));
      await tap(find.text('文件'));
      await waitFor(() => find.textContaining(name).evaluate().isNotEmpty);
      expect(store.messages, isEmpty);
      await tap(find.byTooltip('发送'));
      await waitFor(
        () => store.messages.any(
          (m) => m['file']?['name'] == name && m['pending'] != true,
        ),
      );
      final outgoing = store.messages.singleWhere(
        (m) => m['file']?['name'] == name,
      );
      final asset = outgoing['asset_id'] as String;
      final sender = store.me['id'];

      // Logging in as the second member retires the sender's local staging data.
      await store.pair(server, '附件接收者', invite: invite);
      await t.pumpAndSettle();
      expect(store.me['id'], isNot(sender));
      final incoming = store.messages.singleWhere(
        (m) => m['id'] == outgoing['id'],
      );
      expect(incoming['author_id'], sender);
      expect(incoming['file'], {
        'id': asset,
        'name': name,
        'size': content.length,
        'mime_type': 'application/octet-stream',
      });
      final card = find.byKey(ValueKey('chat-file-$asset'));
      expect(card.hitTestable(), findsOneWidget);
      await tap(find.descendant(of: card, matching: find.byTooltip('保存文件')));
      await waitFor(saved.existsSync);
      expect(receivedName, name);
      expect(await saved.readAsBytes(), content);
      await t.pumpWidget(const SizedBox.shrink());
      await store.logout();
      store.dispose();
    },
    skip: server.isEmpty || !Platform.isIOS,
    timeout: const Timeout(Duration(minutes: 5)),
  );
}
