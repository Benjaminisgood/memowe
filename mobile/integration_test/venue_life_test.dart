import 'dart:convert';
import 'dart:io';

// Retain compatibility with Flutter versions before the Material package split.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:memowe/app.dart';
import 'package:memowe/store.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'support/webview_state.dart';

typedef _Row = Map<String, dynamic>;

// On a paired test device, set MEMOWE_VENUE_E2E=true after the partner
// records a one-point deduction and publishes the three named objects below.
// The optional localhost scenario service prepares the same records for filming.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  const enabled = bool.fromEnvironment('MEMOWE_VENUE_E2E');
  const scenario = String.fromEnvironment('MEMOWE_VENUE_SCENARIO');
  const captureHost = String.fromEnvironment('MEMOWE_CAPTURE_HOST');

  testWidgets(
    'visit venues, earn personal coins and use a partner’s voucher',
    (tester) async {
      Future<String> post(String address) async {
        final http = HttpClient()
          ..connectionTimeout = const Duration(seconds: 5);
        try {
          final request = await http.postUrl(Uri.parse(address));
          final response = await request.close();
          expect(response.statusCode, 200);
          return await response.transform(utf8.decoder).join();
        } finally {
          http.close(force: true);
        }
      }

      Future<void> pause([int milliseconds = 150]) async {
        await Future<void>.delayed(Duration(milliseconds: milliseconds));
        await tester.pump();
      }

      Future<void> capture(String name) async {
        if (captureHost.isNotEmpty) await post('$captureHost/$name');
      }

      Future<void> still(String name) async {
        for (var frame = 0; frame < 8; frame++) {
          await pause(200);
        }
        await capture(name);
        await pause(650);
      }

      Future<void> waitFor(
        bool Function() predicate,
        String description,
      ) async {
        final deadline = DateTime.now().add(const Duration(seconds: 45));
        while (!predicate() && DateTime.now().isBefore(deadline)) {
          await pause();
        }
        expect(predicate(), true, reason: description);
      }

      Future<void> tap(Finder finder) async {
        await waitFor(() => finder.evaluate().isNotEmpty, finder.toString());
        await tester.ensureVisible(finder.first);
        await tester.tap(finder.first);
        await pause(400);
      }

      Future<(WebViewController, _Row)> scene(
        String function, [
        String? kind,
      ]) async {
        final deadline = DateTime.now().add(const Duration(seconds: 75));
        while (DateTime.now().isBefore(deadline)) {
          await pause();
          for (final w in tester.widgetList<WebViewWidget>(
            find.byType(WebViewWidget),
          )) {
            final controller = WebViewController.fromPlatform(
              w.platform.params.controller,
            );
            try {
              final raw = await controller.runJavaScriptReturningResult(
                'JSON.stringify(window.$function?.() ?? {})',
              );
              final state = decodeWebViewState(raw);
              if (state['ready'] == true &&
                  (kind == null || state['kind'] == kind)) {
                return (controller, state);
              }
            } catch (_) {}
          }
        }
        final labels = tester
            .widgetList<Text>(find.byType(Text))
            .map((t) => t.data)
            .join(' / ');
        throw StateError('No visible $function $kind scene. $labels');
      }

      Future<void> click(WebViewController controller, String selector) async {
        final css = jsonEncode(selector);
        final clicked = await controller.runJavaScriptReturningResult(
          '''(() => {
        const e=document.querySelector($css);
        if(!e || e.hidden || e.disabled || !e.getClientRects().length || getComputedStyle(e).visibility==='hidden')return false;
        e.click();return true;
      })()''',
        );
        expect(clicked, true, reason: 'Player should be able to tap $selector');
        await pause(550);
      }

      Future<void> dismissDetails() async {
        await tap(find.byType(BackButton));
        await pause(350);
      }

      Future<(WebViewController, _Row)> enterFromSquare(
        String kind, {
        bool leaveCurrentRoom = false,
      }) async {
        if (leaveCurrentRoom) await tap(find.byType(BackButton));
        final (street, _) = await scene('memoweDistrictState');
        await click(street, '#destinationsToggle');
        await click(street, '#venueList button[data-place-id="venue:$kind"]');
        final room = await scene('memoweVenueState', kind);
        expect(
          await room.$1.runJavaScriptReturningResult(
            'document.querySelector("#doors, button.door") === null',
          ),
          true,
        );
        expect(find.byTooltip('去其他场馆'), findsNothing);
        return room;
      }

      final store = MemoweStore();
      await store.initialize();
      expect(store.token, isNotEmpty, reason: 'Use a paired simulator.');
      final prepared = scenario.isNotEmpty
          ? jsonDecode(await post(scenario)) as _Row
          : null;
      await store.refresh();
      final myId = store.me['id'];
      final peerId = store.members.singleWhere((m) => m['id'] != myId)['id'];
      final exhibit = store.venueExhibits.firstWhere(
        (item) =>
            item['author_id'] == peerId &&
            item['title'] == '我们做的草莓生日蛋糕' &&
            item['model'] != null,
      );
      final task = store.hallTasks.firstWhere(
        (item) =>
            item['author_id'] == peerId &&
            item['title'] == '一起收好晚餐后的厨房' &&
            item['status'] != 'done' &&
            item['reward'] == 3,
      );
      final listing = store.shopListings.firstWhere(
        (item) =>
            item['author_id'] == peerId &&
            item['title'] == '免打扫卫生卡' &&
            item['price'] == 3 &&
            item['growth'] == 2,
      );
      final start = store.wallet['coins'] as int;
      final peerStart = store.wallet['balances'][peerId] as int;
      final growth = store.wallet['growth'] as int;
      void balances(int own, int peer, int shared) {
        expect(store.wallet['coins'], own);
        expect(store.wallet['balances'][myId], own);
        expect(store.wallet['balances'][peerId], peer);
        expect(store.wallet['growth'], shared);
      }

      balances(start, peerStart, growth);
      if (prepared != null) {
        expect(exhibit['model']['sha256'], prepared['sha256']);
        expect(task['id'], prepared['task']);
        expect(listing['id'], prepared['listing']);
        expect(
          [myId, peerId, start, peerStart, growth],
          [
            prepared['me'],
            prepared['peer'],
            prepared['myCoins'],
            prepared['peerCoins'],
            prepared['growth'],
          ],
        );
      }
      expect(
        store.feelingChanges.any(
          (r) => r['author_id'] == peerId && r['amount'] == -1,
        ),
        isTrue,
      );
      await tester.pumpWidget(MemoweApp(store: store));
      await tap(find.byType(NavigationDestination).at(1));
      await tap(find.byKey(const ValueKey('enter-district')));
      final (_, district) = await scene('memoweDistrictState');
      final places = (district['places'] as List).cast<_Row>();
      for (final kind in ['museum', 'tasks', 'shop']) {
        expect(
          places.singleWhere((p) => p['id'] == 'venue:$kind')['modelLoaded'],
          true,
        );
      }
      await capture('start');
      try {
        await still('street');
        final (museum, room) = await enterFromSquare('museum');
        final cakeId = exhibit['id'];
        final cake = (room['items'] as List).cast<_Row>().singleWhere(
          (i) => i['id'] == cakeId,
        );
        expect(cake['modelLoaded'], isTrue);
        expect(cake['modelKey'], 'exhibit-${exhibit['model']['sha256']}');
        debugPrint('VENUE_IMPORTED_MODEL ${cake['modelKey']}');
        await waitFor(
          () => find.text('正在开门…').evaluate().isEmpty,
          'Museum front door open',
        );
        await still('museum');
        await click(museum, 'button.item[data-item-id="$cakeId"]');
        await tap(find.text('近看模型'));
        await scene('memoweVenueState', 'museum');
        await still('cake');
        final (hall, _) = await enterFromSquare(
          'tasks',
          leaveCurrentRoom: true,
        );
        await still('taskHall');
        final taskId = task['id'];
        await click(hall, 'button.item[data-item-id="$taskId"]');
        _Row currentTask() =>
            store.hallTasks.singleWhere((r) => r['id'] == taskId);
        if (currentTask()['status'] == 'open') {
          await tap(find.text('接下任务'));
          await waitFor(
            () => currentTask()['status'] == 'accepted',
            'Partner’s task accepted',
          );
        }
        expect(currentTask()['assignee_id'], myId);
        await still('accepted');
        await tap(find.text('完成并领取奖励'));
        await waitFor(
          () => currentTask()['status'] == 'done',
          'Task completed',
        );
        balances(start + 3, peerStart, growth);
        await still('reward');
        await dismissDetails();
        final (shop, _) = await enterFromSquare('shop', leaveCurrentRoom: true);
        await still('shop');
        final listingId = listing['id'];
        final previous = store.shopInventory.map((i) => i['id']).toSet();
        await click(shop, 'button.item[data-item-id="$listingId"]');
        await still('voucher');
        await tap(find.text('购买 · 3 恋爱币'));
        await waitFor(
          () => store.shopInventory.any((i) => !previous.contains(i['id'])),
          'Voucher purchase',
        );
        final purchased = store.shopInventory.singleWhere(
          (i) => !previous.contains(i['id']),
        );
        expect(purchased['listing_id'], listingId);
        expect(purchased['owner_id'], myId);
        expect(purchased['used_at'], isNull);
        balances(start, peerStart + 3, growth);
        await tap(find.text('使用道具'));
        await waitFor(
          () =>
              store.shopInventory.singleWhere(
                (i) => i['id'] == purchased['id'],
              )['used_at'] !=
              null,
          'Voucher used',
        );
        await store.refresh();
        balances(start, peerStart + 3, growth + 2);
        expect(find.text('使用记录'), findsWidgets);
        await still('used');
        debugPrint(
          'VENUE_BALANCES own=$start→${start + 3}→$start peer=$peerStart→${peerStart + 3} shared=$growth→${growth + 2}',
        );
        await dismissDetails();
        final (_, last) = await enterFromSquare(
          'museum',
          leaveCurrentRoom: true,
        );
        expect(
          (last['items'] as List).cast<_Row>().singleWhere(
            (i) => i['id'] == cakeId,
          )['modelLoaded'],
          isTrue,
        );
        await still('final');
      } finally {
        await capture('stop');
      }
      await enterFromSquare('paired', leaveCurrentRoom: true);
      expect(
        find.byKey(const ValueKey('venue-counter-paired')),
        findsOneWidget,
      );
      expect(find.text('今天的互动'), findsOneWidget);
    },
    skip: !enabled && scenario.isEmpty,
    timeout: const Timeout(Duration(minutes: 9)),
  );
}
