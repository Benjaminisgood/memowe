import 'dart:convert';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:integration_test/integration_test.dart';
import 'package:memowe/app.dart';
import 'package:memowe/store.dart';
import 'package:uuid/uuid.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'support/webview_state.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  const server = String.fromEnvironment('MEMOWE_TEST_LANDMARK_SERVER');
  const recording = String.fromEnvironment('MEMOWE_TEST_AAC_BASE64');
  const capture = String.fromEnvironment('MEMOWE_CAPTURE_HOST');

  testWidgets(
    'the two model slots, atlas and live object notes work together',
    (t) async {
      final store = MemoweStore();
      await store.initialize();
      expect(store.ready, isTrue);
      expect(
        store.token.isEmpty,
        isTrue,
        reason: 'Use a fresh test app identity.',
      );
      await store.pair(server, '栗子');
      Uri uri(String path) => Uri.parse('$server/api/$path');
      final jsonHeaders = {
        'Content-Type': 'application/json',
        ...store.authHeaders,
      };
      final peer = await http.post(
        uri('join'),
        headers: jsonHeaders,
        body: jsonEncode({'name': '雪团', 'invite': store.invite}),
      );
      expect(peer.statusCode, 200);
      final peerToken = jsonDecode(utf8.decode(peer.bodyBytes))['token'];
      for (final (name, status) in [
        ('河边的旧画室', 'done'),
        ('下周去的车站', 'planned'),
      ]) {
        final result = await http.post(
          uri('activities'),
          headers: jsonHeaders,
          body: jsonEncode({
            'id': const Uuid().v4(),
            'title': name,
            'date': '2026-12-03',
            'status': status,
            'places': [name],
            'location_pins': [
              {
                'place': name,
                'latitude': 30.25,
                'longitude': 120.16,
                'kind': 'other',
              },
            ],
          }),
        );
        expect(result.statusCode, 200, reason: utf8.decode(result.bodyBytes));
      }
      await store.refresh();
      final location = store.mapLocations.singleWhere(
        (m) => m['unlocked'] == true,
      );
      final id = location['id'] as String, path = 'planet/locations/$id';
      Future<void> upload(String slot, String name) async {
        final bytes = (await rootBundle.load(
          'assets/explorer_models/$name.glb',
        )).buffer.asUint8List();
        final req = http.MultipartRequest('POST', uri('$path/$slot'))
          ..headers.addAll(store.authHeaders)
          ..fields['expected_version'] = '0'
          ..files.add(
            http.MultipartFile.fromBytes('file', bytes, filename: '$name.glb'),
          );
        final result = await http.Response.fromStream(await req.send());
        expect(result.statusCode, 200, reason: utf8.decode(result.bodyBytes));
      }

      await upload('miniature', 'street_museum');
      await upload('model', 'cozy_noodle_house');
      await store.refresh();
      final place = store.mapLocations.singleWhere((m) => m['id'] == id);
      expect(place['model']['sha256'], isNot(place['miniature']['sha256']));
      final portrait = await store.readPlaceMiniaturePreview(id);
      expect(portrait.take(4).toList(), [137, 80, 78, 71]);

      final audio = const Uuid().v4(),
          note = const Uuid().v4(),
          photo = const Uuid().v4();
      Json fields(String key) => {
        'id': key,
        'model_version': place['model_version'],
        'anchor_x': .48,
        'anchor_y': .48,
        'anchor_z': .68,
      };
      expect(
        recording.isNotEmpty,
        isTrue,
        reason: 'Pass the short AAC fixture from server/core/testdata.',
      );
      await store.postPlaceNote(
        id,
        fields(audio),
        'audio',
        media: base64Decode(recording),
      );
      await store.postPlaceNote(
        id,
        fields(photo),
        'photo',
        text: '画室的缩景',
        media: portrait,
      );
      final written = await http.post(
        uri('$path/notes'),
        headers: {...jsonHeaders, 'Authorization': 'Bearer $peerToken'},
        body: jsonEncode({
          ...fields(note),
          'kind': 'text',
          'text': '等你一起画完这幅画。',
        }),
      );
      expect(written.statusCode, 200, reason: utf8.decode(written.bodyBytes));

      Future<void> settle() =>
          t.pumpAndSettle(const Duration(milliseconds: 100));
      Future<void> tap(Finder f) async {
        await t.ensureVisible(f.first);
        await t.tap(f.first);
        await settle();
      }

      Future<void> shot(String name) async {
        if (capture.isNotEmpty) {
          final result = await http.post(Uri.parse('$capture/$name'));
          expect(result.statusCode, 200);
        }
      }

      Future<void> until(Future<bool> Function() ready) async {
        final end = DateTime.now().add(const Duration(seconds: 60));
        while (DateTime.now().isBefore(end)) {
          await t.pump(const Duration(milliseconds: 90));
          if (await ready()) return;
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
        fail('Timed out waiting for the landmark to update.');
      }

      await t.pumpWidget(MemoweApp(store: store));
      await settle();
      await tap(find.byType(NavigationDestination).at(1));
      await tap(find.text('图鉴'));
      expect(find.text('河边的旧画室'), findsOneWidget);
      expect(find.text('下周去的车站'), findsNothing);
      expect(find.text('添加带地点的活动'), findsNothing);
      await until(
        () async => find
            .descendant(
              of: find.byKey(ValueKey('catalog-$id')),
              matching: find.byWidgetPredicate(
                (w) => w is Image && w.image is MemoryImage,
              ),
            )
            .evaluate()
            .isNotEmpty,
      );
      await shot('atlas');
      await tap(find.text('河边的旧画室'));
      await tap(find.text('定制地标'));
      expect(find.text('street_museum.glb'), findsOneWidget);
      expect(find.text('cozy_noodle_house.glb'), findsOneWidget);
      await shot('models');
      t.state<NavigatorState>(find.byType(Navigator).first).pop();
      await settle();
      await tap(find.text('进入地点'));
      late WebViewController view;
      Future<Json> state() async {
        final value = await view.runJavaScriptReturningResult(
          'JSON.stringify(window.memoweWorldState?.() ?? {})',
        );
        return decodeWebViewState(value);
      }

      await until(() async {
        final web = find.byType(WebViewWidget);
        if (web.evaluate().isEmpty) return false;
        view = WebViewController.fromPlatform(
          t.widget<WebViewWidget>(web.first).platform.params.controller,
        );
        try {
          return (await state())['ready'] == true;
        } catch (_) {
          return false;
        }
      });
      Future<List> markers() async => (await state())['voiceIds'] as List;
      await until(() async => (await markers()).contains(audio));
      final start = await state();
      await view.runJavaScript(
        "window.dispatchEvent(new KeyboardEvent('keydown',{code:'KeyW'}))",
      );
      try {
        await until(() async => ((await state())['z'] - start['z']).abs() > .4);
      } finally {
        await view.runJavaScript(
          "window.dispatchEvent(new KeyboardEvent('keyup',{code:'KeyW'}))",
        );
      }
      await shot('interior');
      await tap(find.text('物件留言'));
      await until(() async => find.text('雪团的文字').evaluate().isNotEmpty);
      expect(find.byTooltip('播放留声'), findsOneWidget);
      await shot('notes');
      final audioTile = find
          .ancestor(of: find.byTooltip('播放留声'), matching: find.byType(ListTile))
          .first;
      await tap(
        find.descendant(of: audioTile, matching: find.byTooltip('撤回留言')),
      );
      await tap(find.text('确认'));
      await until(
        () async =>
            find.byTooltip('播放留声').evaluate().isEmpty &&
            !(await markers()).contains(audio),
      );
      final removed = await http.delete(
        uri('$path/notes/$note'),
        headers: {'Authorization': 'Bearer $peerToken'},
      );
      expect(removed.statusCode, 200);
      await until(
        () async =>
            find.text('雪团的文字').evaluate().isEmpty &&
            !(await markers()).contains(note),
      );
      expect((await store.placeVoiceNotes(id)).map((r) => r['id']).toList(), [
        photo,
      ]);
      expect(await markers(), [photo]);
      await t.pumpWidget(const SizedBox.shrink());
      await store.logout();
      store.dispose();
    },
    skip: server.isEmpty,
    timeout: const Timeout(Duration(minutes: 6)),
  );
}
