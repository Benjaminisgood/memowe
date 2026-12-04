import 'dart:io';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:memowe/app.dart';
import 'package:memowe/store.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'support/webview_state.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  const placeName = String.fromEnvironment('MEMOWE_TEST_PLACE');
  const parkName = String.fromEnvironment('MEMOWE_TEST_PARK');
  const npcName = String.fromEnvironment('MEMOWE_TEST_NPC');
  const captureHost = String.fromEnvironment('MEMOWE_CAPTURE_HOST');
  testWidgets(
    'paired residents can enter a landmark and walk to their shared memory',
    (tester) async {
      final store = MemoweStore();
      await store.initialize();
      expect(
        store.token,
        isNotEmpty,
        reason: 'Use a paired simulator with the demo landmarks.',
      );
      await store.refresh();
      await tester.pumpWidget(MemoweApp(store: store));
      Future<void> settle() async {
        await tester.pumpAndSettle(const Duration(milliseconds: 120));
      }

      Future<void> shot(String key) async {
        if (captureHost.isEmpty) return;
        await tester.pump(const Duration(milliseconds: 350));
        final http = HttpClient();
        try {
          final req = await http.postUrl(Uri.parse('$captureHost/$key'));
          final res = await req.close();
          expect(res.statusCode, 200);
          await res.drain<void>();
        } finally {
          http.close(force: true);
        }
      }

      Future<void> tap(Finder f) async {
        await tester.ensureVisible(f.first);
        await tester.tap(f.first);
        await settle();
      }

      Future<void> choose(String label) async {
        await tap(find.text('图鉴'));
        final row = find.text(label);
        if (row.evaluate().isEmpty) {
          await tester.scrollUntilVisible(
            row,
            150,
            scrollable: find.byType(Scrollable).last,
          );
        }
        await tap(row);
      }

      Future<WebViewController> enter() async {
        await tap(find.text('进入地点'));
        final deadline = DateTime.now().add(const Duration(seconds: 65));
        while (DateTime.now().isBefore(deadline)) {
          await tester.pump(const Duration(milliseconds: 160));
          final web = find.byType(WebViewWidget);
          if (web.evaluate().isEmpty) continue;
          final controller = WebViewController.fromPlatform(
            tester.widget<WebViewWidget>(web).platform.params.controller,
          );
          try {
            if (await controller.runJavaScriptReturningResult(
                  'Boolean(window.memoweWorldState?.().ready)',
                ) ==
                true) {
              return controller;
            }
          } catch (_) {}
          if (find.text('重新进入').evaluate().isNotEmpty) {
            fail(
              tester
                  .widgetList<Text>(find.byType(Text))
                  .map((t) => t.data)
                  .whereType<String>()
                  .join(' / '),
            );
          }
        }
        throw StateError('The place never rendered.');
      }

      Future<Map<String, dynamic>> world(WebViewController c) async {
        final raw = await c.runJavaScriptReturningResult(
          'JSON.stringify(window.memoweWorldState())',
        );
        return decodeWebViewState(raw);
      }

      await tap(find.byType(NavigationDestination).at(1));
      if (find.text(placeName).evaluate().isEmpty) await choose(placeName);
      await shot('planet');
      if (const bool.fromEnvironment('MEMOWE_TEST_ATLAS')) {
        await tap(find.text('实地地图'));
        final deadline = DateTime.now().add(const Duration(seconds: 35));
        var roads = 0;
        var status = 'waiting for the native view';
        while (DateTime.now().isBefore(deadline) && roads == 0) {
          await tester.pump(const Duration(milliseconds: 180));
          final widget = find.byType(WebViewWidget);
          if (widget.evaluate().isEmpty) continue;
          final map = WebViewController.fromPlatform(
            tester.widget<WebViewWidget>(widget).platform.params.controller,
          );
          try {
            final count = await map.runJavaScriptReturningResult(
              "JSON.stringify(window.atlasState?.() || {url:location.href,doc:document.title})",
            );
            status = count.toString();
            roads = (decodeWebViewState(count)['roads'] as num?)?.toInt() ?? 0;
          } catch (error) {
            status = error.toString();
          }
        }
        await shot('map');
        expect(
          roads,
          greaterThan(0),
          reason: 'The native map should draw real street geometry. $status',
        );
        tester.state<NavigatorState>(find.byType(Navigator).first).pop();
        await settle();
      }
      final view = await enter();
      await shot('noodle');
      await view.runJavaScript("document.getElementById('camera').click()");
      await tester.pump(const Duration(milliseconds: 300));
      await shot('room');
      await view.runJavaScript("document.getElementById('camera').click()");
      await tap(find.byTooltip('地点模型'));
      await shot('model');
      tester.state<NavigatorState>(find.byType(Navigator).first).pop();
      await settle();
      Future<void> walk(
        String key,
        bool Function(Map<String, dynamic>) reached,
      ) async {
        await view.runJavaScript(
          "window.dispatchEvent(new KeyboardEvent('keydown',{code:'$key'}))",
        );
        final until = DateTime.now().add(const Duration(seconds: 18));
        try {
          while (DateTime.now().isBefore(until)) {
            await Future<void>.delayed(const Duration(milliseconds: 95));
            if (reached(await world(view))) return;
          }
          fail('Walk $key stopped at ${await world(view)}');
        } finally {
          await view.runJavaScript(
            "window.dispatchEvent(new KeyboardEvent('keyup',{code:'$key'}))",
          );
        }
      }

      final spawn = await world(view);
      await walk('KeyW', (p) => (p['z'] as num) < -.27);
      expect(
        (spawn['z'] as num) - ((await world(view))['z'] as num),
        greaterThan(1.5),
      );
      if ((await world(view))['near'] != true) {
        await walk('KeyA', (p) => p['near'] == true);
      }
      await shot('receipt');
      await view.runJavaScript("document.getElementById('memory').click()");
      await settle();
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text('这里的回忆'), findsOneWidget);
      expect(find.text('再约一次'), findsOneWidget);
      tester.state<NavigatorState>(find.byType(Navigator).first).pop();
      await settle();
      tester.state<NavigatorState>(find.byType(Navigator).first).pop();
      await settle();
      if (parkName.isNotEmpty) {
        await choose(parkName);
        await enter();
        await shot('park');
        tester.state<NavigatorState>(find.byType(Navigator).first).pop();
        await settle();
      }
      if (npcName.isNotEmpty) {
        await tap(find.byType(NavigationDestination).at(3));
        final list = find.byKey(const ValueKey('npc-directory'));
        final person = find.descendant(of: list, matching: find.text(npcName));
        await tester.scrollUntilVisible(
          person,
          180,
          scrollable: find
              .descendant(of: list, matching: find.byType(Scrollable))
              .first,
        );
        await tap(person);
        final notes = find.byKey(const ValueKey('npc-legacy-notes'));
        await tester.scrollUntilVisible(
          notes,
          180,
          scrollable: find.byType(Scrollable).first,
        );
        expect(
          find.descendant(of: notes, matching: find.byType(SelectableText)),
          findsNWidgets(2),
        );
        expect(find.text('编辑我的备注'), findsNothing);
        await shot('npc');
      }
    },
    skip: placeName.isEmpty,
  );
}
