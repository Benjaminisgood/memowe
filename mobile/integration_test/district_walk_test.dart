import 'dart:convert';
import 'dart:io';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:memowe/app.dart';
import 'package:memowe/store.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'support/webview_state.dart';

typedef _State = Map<String, dynamic>;

/// An opt-in test against two real geolocated memories in a paired space.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  const origin = String.fromEnvironment('MEMOWE_DISTRICT_FROM');
  const destination = String.fromEnvironment('MEMOWE_DISTRICT_TO');
  const captureHost = String.fromEnvironment('MEMOWE_CAPTURE_HOST');

  testWidgets('pinch to street and enter both saved landmarks from their doors', (
    tester,
  ) async {
    final store = MemoweStore();
    await store.initialize();
    expect(store.token, isNotEmpty, reason: 'Use a paired simulator.');
    await store.refresh();
    final start = store.mapLocations.singleWhere((p) => p['name'] == origin);
    final finish = store.mapLocations.singleWhere(
      (p) => p['name'] == destination,
    );
    final originId = start['id'].toString();
    final destinationId = finish['id'].toString();
    expect(originId, isNot(equals(destinationId)));
    await tester.pumpWidget(MemoweApp(store: store));

    Future<void> pause(Duration duration) async {
      await Future<void>.delayed(duration);
      await tester.pump();
    }

    Future<void> capture(String tag) async {
      if (captureHost.isEmpty) return;
      final http = HttpClient()..connectionTimeout = const Duration(seconds: 4);
      try {
        final request = await http.postUrl(Uri.parse('$captureHost/$tag'));
        final response = await request.close();
        expect(response.statusCode, 200);
        await response.drain<void>();
      } finally {
        http.close(force: true);
      }
    }

    Future<void> tap(Finder locator) async {
      await tester.ensureVisible(locator.first);
      await tester.tap(locator.first);
      await tester.pumpAndSettle();
    }

    Future<WebViewController> renderedView(String stateFunction) async {
      final deadline = DateTime.now().add(const Duration(seconds: 85));
      while (DateTime.now().isBefore(deadline)) {
        await pause(const Duration(milliseconds: 110));
        for (final element in find.byType(WebViewWidget).evaluate()) {
          final w = element.widget as WebViewWidget;
          final c = WebViewController.fromPlatform(
            w.platform.params.controller,
          );
          try {
            if (await c.runJavaScriptReturningResult(
                  'Boolean(window.$stateFunction?.().ready)',
                ) ==
                true) {
              return c;
            }
          } catch (_) {}
        }
      }
      final visibleText = tester
          .widgetList<Text>(find.byType(Text))
          .map((t) => t.data)
          .whereType<String>()
          .join(' / ');
      throw StateError('No rendered $stateFunction scene. $visibleText');
    }

    Future<_State> state(WebViewController c) async {
      final raw = await c.runJavaScriptReturningResult(
        'JSON.stringify(window.memoweDistrictState())',
      );
      return decodeWebViewState(raw);
    }

    Future<void> clickVisible(WebViewController c, String selector) async {
      final queried = jsonEncode(selector);
      final clicked = await c.runJavaScriptReturningResult('''(() => {
        const e=document.querySelector($queried);
        if(!e || e.hidden || e.disabled || !e.getClientRects().length)return false;
        e.scrollIntoView({block:'nearest'});e.click();return true;
      })()''');
      expect(
        clicked,
        true,
        reason: 'Control must be visible to a player: $selector.',
      );
    }

    await tap(find.byType(NavigationDestination).at(1));
    if (find.text(origin).evaluate().isEmpty) {
      await tap(find.text('图鉴'));
      await tap(find.text(origin));
    }
    await pause(const Duration(milliseconds: 550));
    await capture('start');
    try {
      await capture('planet');
      await pause(const Duration(milliseconds: 850));
      final stage = tester.getRect(
        find.byKey(const ValueKey('interactive-planet')),
      );
      final center =
          stage.topLeft + Offset(stage.width * .515, stage.height * .545);
      final left = await tester.startGesture(
        center - const Offset(28, 0),
        pointer: 1,
      );
      final right = await tester.startGesture(
        center + const Offset(28, 0),
        pointer: 2,
      );
      await capture('zoom');
      for (var i = 1; i <= 14; i++) {
        final span = 28.0 + 6.0 * i;
        await left.moveTo(center - Offset(span, 0));
        await right.moveTo(center + Offset(span, 0));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await left.up();
      await right.up();
      final street = await renderedView('memoweDistrictState');
      var s = await state(street);
      expect(
        s['nearId'] ?? s['near'],
        originId,
        reason: 'The avatar should start at $origin.',
      );
      final landmarks = s['places'] as List;
      final target = landmarks.cast<_State>().singleWhere(
        (p) => p['id'] == destinationId,
      );
      final departureModel = landmarks.cast<_State>().singleWhere(
        (p) => p['id'] == originId,
      );
      for (final pair in [(start, departureModel), (finish, target)]) {
        final (saved, rendered) = pair;
        final metadata = saved['miniature'];
        if (metadata is Map && metadata['sha256'] is String) {
          expect(rendered['modelKey'], 'miniature-${metadata['sha256']}');
        } else if (saved['kind'] == 'park') {
          expect(rendered['modelKey'], 'riverside_park');
        }
        expect(
          rendered['modelLoaded'],
          isTrue,
          reason: '${saved['name']} should have decoded its scene model.',
        );
      }
      debugPrint(
        'DISTRICT_MODELS $origin=${departureModel['modelKey']} $destination=${target['modelKey']}',
      );
      expect(
        (s['loadedModels'] is List
            ? (s['loadedModels'] as List).length
            : s['loadedModels'] as int),
        greaterThanOrEqualTo(2),
      );
      Future<void> visit(String id, String title) async {
        await clickVisible(street, '#destinationsToggle');
        await clickVisible(street, '#chooser button[data-place-id="$id"]');
        final room = await renderedView('memoweWorldState');
        expect(find.text(title), findsWidgets);
        await pause(const Duration(milliseconds: 600));
        await capture(id == originId ? 'departure' : 'interior');
        await clickVisible(room, '#street');
        await renderedView('memoweDistrictState');
        expect((await state(street))['nearId'], id);
      }

      await visit(originId, origin);
      await clickVisible(street, '#overview');
      await pause(const Duration(milliseconds: 600));
      await capture('overview');
      await visit(destinationId, destination);
      await capture('return');
    } finally {
      await capture('stop');
    }
  }, skip: origin.isEmpty || destination.isEmpty);
}
