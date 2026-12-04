import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:memowe/app.dart';
import 'package:memowe/store.dart';

class _CalendarStore extends MemoweStore {
  _CalendarStore() {
    ready = true;
    token = 'simulated';
  }
  List<Json> dates = [];
  @override
  List<Json> get anniversaries => List.of(dates);
  @override
  Future<void> saveAnniversary(
    String title,
    String date,
    bool annual, {
    String? id,
  }) async {
    dates.removeWhere((e) => e['id'] == id);
    dates.add({
      'id': id ?? 'first',
      'title': title,
      'date': date,
      'annual': annual,
    });
    notifyListeners();
  }

  @override
  Future<void> removeAnniversary(String id) async {
    dates.removeWhere((e) => e['id'] == id);
    notifyListeners();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const bridge = MethodChannel('app.memowe/notifications');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));
  tearDown(() => messenger.setMockMethodCallHandler(bridge, null));

  test(
    'opt-in is device-local, edits replace scheduled dates, remote deletes clear them',
    () async {
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(bridge, (c) async {
        calls.add(c);
        return null;
      });
      final alarms = DeviceAnniversaryReminders();
      final row = {
        'id': 'one',
        'date': '2028-02-29',
        'annual': true,
        'title': '私人标题',
      };
      await alarms.restore('local-A');
      await alarms.apply('local-A', [row]);
      expect(calls.where((c) => c.method == 'scheduleAnniversaries'), isEmpty);
      await alarms.apply('local-A', [row], requestPermission: true);
      expect(alarms.enabled, isTrue);
      final entry =
          (calls.last.arguments['anniversaries'] as List).single as Map;
      expect(entry.keys, unorderedEquals(['id', 'date', 'annual']));
      expect(calls.last.arguments['requestPermission'], isTrue);
      final n = calls.length;
      await alarms.apply('local-A', [
        {...row, 'title': '新的私人标题'},
      ]);
      expect(calls.length, n);
      await alarms.apply('local-A', [
        {...row, 'date': '2029-10-09', 'annual': false},
      ]);
      expect(calls.last.arguments['requestPermission'], isFalse);
      await alarms.apply('local-A', []);
      expect(calls.last.arguments['anniversaries'], isEmpty);
      final relaunched = DeviceAnniversaryReminders();
      await relaunched.restore('local-A');
      expect(relaunched.enabled, isTrue);
      await relaunched.disable(leave: true);
      expect(calls.last.method, 'clearAnniversaries');
      await alarms.restore('different-person');
      expect(alarms.enabled, isFalse);
    },
  );

  test(
    'logout behind a pending OS prompt cannot restore old-session notifications',
    () async {
      final started = Completer<void>(), release = Completer<void>();
      final calls = <String>[];
      messenger.setMockMethodCallHandler(bridge, (c) async {
        calls.add(c.method);
        if (c.method == 'scheduleAnniversaries') {
          started.complete();
          await release.future;
        }
        return null;
      });
      final alarms = DeviceAnniversaryReminders();
      await alarms.restore('old');
      final request = alarms.apply('old', [], requestPermission: true);
      await started.future;
      final revoke = alarms.disable(leave: true);
      release.complete();
      await request;
      await revoke;
      expect(calls.last, 'clearAnniversaries');
      await alarms.restore('old');
      expect(alarms.enabled, isFalse);
    },
  );

  testWidgets(
    'shared anniversary create edit and delete through the timeline',
    (t) async {
      await t.binding.setSurfaceSize(const Size(480, 920));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final store = _CalendarStore();
      await t.pumpWidget(MemoweApp(store: store));
      await t.pumpAndSettle();
      await t.tap(find.text('记恋').last);
      await t.pumpAndSettle();
      await t.tap(find.text('纪念日'));
      await t.pumpAndSettle();
      await t.tap(find.text('添加第一个纪念日'));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField), '搬进小屋');
      await t.pumpAndSettle();
      await t.tap(find.text('保存纪念日'));
      await t.pumpAndSettle();
      expect(find.text('搬进小屋'), findsOneWidget);
      expect(store.dates.single['annual'], true);
      await t.tap(find.text('搬进小屋'));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField), '搬家纪念日');
      await t.tap(find.text('每年重复'));
      await t.pumpAndSettle();
      await t.tap(find.text('保存纪念日'));
      await t.pumpAndSettle();
      expect(store.dates.single['annual'], false);
      await t.tap(find.byTooltip('纪念日操作'));
      await t.pumpAndSettle();
      await t.tap(find.text('删除'));
      await t.pumpAndSettle();
      await t.tap(find.widgetWithText(FilledButton, '删除'));
      await t.pumpAndSettle();
      expect(store.dates, isEmpty);
      expect(find.text('添加第一个纪念日'), findsOneWidget);
    },
  );
}
