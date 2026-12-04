import 'dart:typed_data';
import 'dart:ui' as ui;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:memowe/plugins/chat_play/art.dart';
import 'package:memowe/plugins/chat_play/play_api.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'shared strokes export as a square PNG cropped around actual ink',
    () async {
      final png = await drawingSticker([
        {
          'color': 'berry',
          'points': [
            [800, 800],
            [820, 820],
          ],
        },
        {
          'color': 'blue',
          'points': [
            [820, 820],
            [850, 810],
          ],
        },
      ]);
      expect(png.take(8), [137, 80, 78, 71, 13, 10, 26, 10]);
      final codec = await ui.instantiateImageCodec(png);
      final frame = await codec.getNextFrame();
      try {
        expect([frame.image.width, frame.image.height], [320, 320]);
        final data = (await frame.image.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        ))!.buffer.asUint8List();
        expect(data[3], 0);
        // Verify the two colors survive a crop well away from the canvas origin.
        bool berry = false, blue = false;
        for (var i = 0; i < data.length; i += 4) {
          if (data[i + 3] < 250) continue;
          if (data[i] > data[i + 2] + 40) berry = true;
          if (data[i + 2] > data[i] + 40) blue = true;
        }
        expect(berry && blue, isTrue);
      } finally {
        frame.image.dispose();
        codec.dispose();
      }
    },
  );

  testWidgets('one canvas stroke hands the drawing to the other partner', (
    t,
  ) async {
    const start = {'phase': 'drawing', 'turn_slot': 1, 'strokes': []};
    final calls = <PlayData>[];
    late StateSetter rebuild;
    PlayData state = start;
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (ctx, setState) {
              rebuild = setState;
              return artPanel(
                _play(
                  kind: 'draw',
                  state: state,
                  onAction: (action, data) async {
                    calls.add({'action': action, ...data});
                    rebuild(
                      () => state = {
                        'phase': 'drawing',
                        'turn_slot': 2,
                        'strokes': [
                          {'slot': 1, ...data},
                        ],
                      },
                    );
                  },
                ),
              );
            },
          ),
        ),
      ),
    );
    final canvas = find.byKey(const ValueKey('chat-play-canvas'));
    await t.tap(canvas);
    await t.pumpAndSettle();
    expect(calls.single['action'], 'stroke');
    expect(calls.single['points'], [
      [500, 500],
    ]);
    expect(find.text('轮到对方添一笔'), findsOneWidget);
    await t.tap(canvas);
    await t.pumpAndSettle();
    expect(calls.length, 1);
  });

  testWidgets(
    'exact code tap links the real message and reads its sound on demand',
    (t) async {
      final calls = <PlayData>[];
      final sounded = <int>[];
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: artPanel(
              _play(
                kind: 'code',
                state: {
                  'phase': 'ready',
                  'rules': [
                    {
                      'id': 'code-id',
                      'phrase': '月球下班了',
                      'sticker_id': 'night',
                      'owner_slot': 2,
                      'has_sound': true,
                    },
                  ],
                  'event': null,
                },
                source: {'id': 'source-id', 'text': '月球下班了'},
                onAction: (action, data) async {
                  calls.add({'action': action, ...data});
                },
                readSound: (id) async {
                  expect(id, 'code-id');
                  return Uint8List.fromList([17]);
                },
                playSound: (bytes) async {
                  sounded.addAll(bytes);
                },
              ),
            ),
          ),
        ),
      );
      expect(calls, isEmpty);
      expect(sounded, isEmpty);
      await t.tap(find.bySemanticsLabel(RegExp('回应暗号，月球下班了')));
      await t.pumpAndSettle();
      expect(calls, [
        {'action': 'tap', 'id': 'code-id', 'source_id': 'source-id'},
      ]);
      expect(sounded, [17]);
    },
  );
}

PlayContext _play({
  required String kind,
  required PlayData state,
  PlayData? source,
  required Future<void> Function(String, PlayData) onAction,
  Future<Uint8List> Function(String)? readSound,
  Future<void> Function(Uint8List)? playSound,
}) => PlayContext(
  kind: kind,
  state: state,
  slot: 1,
  busy: false,
  source: source,
  messages: [],
  start: (_) async {},
  act: onAction,
  plan: (_) async {},
  jumpToMessage: (_) async {},
  stickers: [],
  sticker: (id) => Text(id),
  saveSticker: (_, _) async {},
  recordSound: () async => null,
  playSound: playSound ?? (_) async {},
  readSound: readSound ?? (_) async => Uint8List(0),
);
