import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:memowe/app.dart';
import 'package:memowe/landmark_notes.dart';
import 'package:memowe/store.dart';

final picture = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAYAAABytg0kAAAAFUlEQVR4nGNk+M/0n4GBgYEJRIAwAB42AgTgeJyTAAAAAElFTkSuQmCC',
);

class _Store extends MemoweStore {
  List<Json> serverNotes = [];
  Completer<List<Json>>? delayed;
  int version = 0;
  @override
  String get contentVersion => '$version';
  @override
  Json get me => {'id': 'a', 'name': '甲'};
  @override
  List<Json> get members => [
    me,
    {'id': 'b', 'name': '乙'},
  ];

  @override
  Future<List<Json>> placeVoiceNotes(String id) async {
    final pending = delayed;
    delayed = null;
    return pending == null ? [...serverNotes] : pending.future;
  }

  @override
  Future<void> removePlaceVoice(String location, String id) async {
    serverNotes.removeWhere((n) => n['id'] == id);
    changed();
  }

  void changed() {
    version++;
    notifyListeners();
  }

  @override
  Future<Uint8List?> choosePlacePhoto() async => picture;
  @override
  Future<Uint8List> readPlaceMedia(
    String location,
    String id, {
    required bool photo,
  }) async => picture;
  @override
  Future<void> postPlaceNote(
    String location,
    Json fields,
    String kind, {
    String text = '',
    Uint8List? media,
  }) async {
    expect(location, 'park');
    if (kind == 'photo') expect(media, picture);
    serverNotes.add(
      note(fields['id'], kind)..addAll({...fields, 'text': text}),
    );
    changed();
  }
}

Json note(String id, String kind) => {
  'id': id,
  'kind': kind,
  'author_id': 'a',
  'anchor_x': .2,
  'anchor_y': .6,
  'anchor_z': .5,
  'text': '',
  'model_version': 0,
  'created_at': '2026-12-02T08:23:00Z',
};

Future<void> _show(
  WidgetTester t,
  _Store store,
  LandmarkNotes notes, {
  bool compose = false,
}) async {
  await t.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => showModalBottomSheet<void>(
              context: context,
              isScrollControlled: true,
              builder: (_) => PlaceNoteSheet(
                store: store,
                placeId: 'park',
                modelVersion: 0,
                notes: notes,
                anchor: compose
                    ? {'anchor_x': .2, 'anchor_y': .6, 'anchor_z': .5}
                    : null,
              ),
            ),
            child: const Text('物件留言'),
          ),
        ),
      ),
    ),
  );
  await t.tap(find.text('物件留言'));
  await t.pumpAndSettle();
}

void main() {
  test(
    'an obsolete read cannot repopulate a withdrawn pin; remaining partners replies keep their own IDs',
    () async {
      final store = _Store()
        ..serverNotes = [
          note('a1', 'audio'),
          note('b1', 'text')..addAll({'reply_to': 'a1', 'author_id': 'b'}),
        ];
      final notes = LandmarkNotes(store, 'park')..resume();
      await notes.refresh();
      expect(notes.markers(0).map((n) => n['id']), ['a1']);
      final old = List<Json>.from(store.serverNotes);
      final delayed = store.delayed = Completer<List<Json>>();
      final stale = notes.refresh();
      await notes.remove('a1');
      delayed.complete(old);
      await stale;
      expect(notes.markers(0).map((n) => n['id']), ['b1']);
      expect(notes.markers(0).single['kind'], 'text');
      expect(notes.markers(1), isEmpty);
      notes.dispose();
    },
  );

  testWidgets(
    'open landmark receives a deletion from the other phone, including an enlarged photo',
    (t) async {
      final store = _Store()
        ..serverNotes = [
          note('picture', 'photo')..addAll({'text': '长椅上的花', 'author_id': 'b'}),
        ];
      final notes = LandmarkNotes(store, 'park')..resume();
      await _show(t, store, notes);
      expect(find.text('长椅上的花'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('place-photo-picture')));
      await t.pumpAndSettle();
      expect(find.byType(InteractiveViewer), findsOneWidget);
      store.serverNotes.clear();
      store.changed();
      await t.pumpAndSettle();
      expect(find.text('图片已撤回'), findsOneWidget);
      expect(notes.markers(0), isEmpty);
      await t.tap(find.text('关闭'));
      await t.pumpAndSettle();
      expect(find.text('这里还没有留言。'), findsOneWidget);
      await t.pumpWidget(const SizedBox.shrink());
      notes.dispose();
    },
  );

  for (final kind in ['text', 'photo']) {
    testWidgets(
      'compose $kind on the selected object, then withdraw in the sheet',
      (t) async {
        final store = _Store();
        final notes = LandmarkNotes(store, 'park')..resume();
        await _show(t, store, notes, compose: true);
        if (kind == 'photo') {
          await t.tap(find.text('图片'));
          await t.pumpAndSettle();
          await t.tap(find.text('从相册选择'));
          await t.pumpAndSettle();
        }
        await t.enterText(
          find.byKey(const ValueKey('place-note-text')),
          '留给你的花',
        );
        await t.pump();
        final save = find.byKey(const ValueKey('place-note-save'));
        await t.ensureVisible(save);
        await t.tap(save);
        await t.pumpAndSettle();
        expect(store.serverNotes.single['kind'], kind);
        expect(notes.markers(0).single['x'], .2);
        await _show(t, store, notes);
        expect(find.text('留给你的花'), findsOneWidget);
        await t.tap(find.byTooltip('撤回留言'));
        await t.pumpAndSettle();
        await t.tap(find.text('确认'));
        await t.pumpAndSettle();
        expect(notes.markers(0), isEmpty);
        expect(find.text('留给你的花'), findsNothing);
        expect(find.text('这里还没有留言。'), findsOneWidget);
        await t.pumpWidget(const SizedBox.shrink());
        notes.dispose();
      },
    );
  }
}
