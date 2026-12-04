import 'package:flutter/widgets.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart' show NavigationDestination;
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:memowe/app.dart';
import 'package:memowe/store.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  const enabled = bool.fromEnvironment('MEMOWE_TEST_ART_GALLERY');
  testWidgets('the paired simulator displays its generated gallery image', (
    tester,
  ) async {
    final store = MemoweStore();
    await store.initialize();
    expect(store.ready, isTrue, reason: store.error);
    expect(store.token, isNotEmpty, reason: 'Pair this test simulator first.');
    await store.refresh();
    final scene = store.art.firstWhere(
      (art) => art['kind'] == 'scene' && art['status'] == 'ready',
      orElse: () => throw StateError('This test space needs a finished scene.'),
    );
    final url = store.assetUrl(scene['asset_id'] as String).toString();
    await tester.pumpWidget(MemoweApp(store: store));
    await tester.tap(find.byType(NavigationDestination).at(1));
    await tester.pumpAndSettle();
    final gallery = find.text('纪念馆');
    await tester.ensureVisible(gallery);
    await tester.tap(gallery);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('venue-counter-museum')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('纪念章与纪念画'));
    await tester.tap(find.text('纪念章与纪念画'));
    await tester.pumpAndSettle();
    final frame = find.byWidgetPredicate(
      (widget) =>
          widget is Image &&
          widget.image is NetworkImage &&
          (widget.image as NetworkImage).url == url,
    );
    await tester.scrollUntilVisible(
      frame,
      180,
      scrollable: find.byType(Scrollable).first,
    );
    final decoded = find.descendant(
      of: frame,
      matching: find.byWidgetPredicate(
        (widget) => widget is RawImage && (widget.image?.width ?? 0) > 1,
      ),
    );
    final limit = DateTime.now().add(const Duration(seconds: 30));
    while (decoded.evaluate().isEmpty && DateTime.now().isBefore(limit)) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(decoded, findsOneWidget);
  }, skip: !enabled);
}
