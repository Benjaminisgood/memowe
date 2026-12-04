import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'play_api.dart';

const _colors = {
  'ink': ('墨色', Color(0xff2d3142)),
  'blue': ('湖蓝', Color(0xff397bb5)),
  'berry': ('莓红', Color(0xffcc4d69)),
  'leaf': ('叶绿', Color(0xff3f8060)),
  'sun': ('金黄', Color(0xffd49325)),
  'grape': ('葡萄紫', Color(0xff8065ad)),
};

typedef _Row = Map<String, dynamic>;

List<_Row> _rows(Object? value) => value is List
    ? value.whereType<Map>().map((row) => _Row.from(row)).toList()
    : [];

void _error(BuildContext context, Object error) {
  if (context.mounted) {
    ScaffoldMessenger.maybeOf(
      context,
    )?.showSnackBar(SnackBar(content: Text(error.toString())));
  }
}

Widget artPanel(PlayContext play) {
  if (play.state.isEmpty) {
    return FilledButton.icon(
      onPressed: play.busy ? null : () => play.start({}),
      icon: Icon(
        play.kind == 'draw' ? Icons.draw_outlined : Icons.auto_awesome_outlined,
      ),
      label: Text(play.kind == 'draw' ? '铺开一张画布' : '打开我们的暗号簿'),
    );
  }
  return play.kind == 'draw' ? _Drawing(play: play) : _Codes(play: play);
}

class _Ink extends CustomPainter {
  _Ink(this.strokes, [this.draft]);
  final List<_Row> strokes;
  final _Row? draft;

  static Iterable<Offset> points(_Row stroke, Size size) sync* {
    for (final pair in stroke['points'] as List) {
      yield Offset(
        (pair[0] as num) * size.width / 1000,
        (pair[1] as num) * size.height / 1000,
      );
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    for (final stroke in [...strokes, ?draft]) {
      final coords = points(stroke, size).toList();
      if (coords.isEmpty) continue;
      final ink = Paint()
        ..color = _colors[stroke['color']]?.$2 ?? _colors['ink']!.$2
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..strokeWidth = size.height / 65;
      if (coords.length == 1) {
        canvas.drawCircle(coords.single, ink.strokeWidth / 2, ink);
      } else {
        canvas.drawPath(
          Path()..addPolygon(coords, false),
          ink..style = PaintingStyle.stroke,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_Ink oldDelegate) =>
      oldDelegate.strokes != strokes || oldDelegate.draft != draft;
}

/// Rasterize just the painted area. Both the chat canvas and PNG use the same painter.
Future<Uint8List> drawingSticker(List<Map<String, dynamic>> strokes) async {
  const size = Size(576, 320);
  final points = strokes.expand((s) => _Ink.points(s, size)).toList();
  if (points.isEmpty) throw StateError('画板还是空的');
  var left = points.first.dx, right = left, top = points.first.dy, bottom = top;
  for (final point in points) {
    left = math.min(left, point.dx);
    right = math.max(right, point.dx);
    top = math.min(top, point.dy);
    bottom = math.max(bottom, point.dy);
  }
  final extent =
      math.max(34.0, math.max(right - left, bottom - top)) * 1.16 + 6;
  final rec = ui.PictureRecorder();
  final canvas = Canvas(rec)
    ..translate(160, 160)
    ..scale(320 / extent)
    ..translate(-(left + right) / 2, -(top + bottom) / 2);
  _Ink(strokes).paint(canvas, size);
  final picture = rec.endRecording();
  try {
    final image = await picture.toImage(320, 320);
    try {
      final bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!;
      return bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes);
    } finally {
      image.dispose();
    }
  } finally {
    picture.dispose();
  }
}

class _Drawing extends StatefulWidget {
  const _Drawing({required this.play});
  final PlayContext play;
  @override
  State<_Drawing> createState() => _DrawingState();
}

class _DrawingState extends State<_Drawing> {
  String color = 'ink';
  List<List<int>> draft = [];
  bool saving = false, sending = false, saved = false;
  PlayContext get play => widget.play;
  List<_Row> get strokes => _rows(play.state['strokes']);
  bool get myTurn =>
      !play.busy &&
      !sending &&
      play.state['phase'] == 'drawing' &&
      play.state['turn_slot'] == play.slot;

  @override
  void didUpdateWidget(covariant _Drawing oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.play.state['phase'] != play.state['phase']) saved = false;
    if (!myTurn) draft = [];
  }

  void move(Offset p, Size size, {bool first = false}) {
    if (!myTurn || (!first && draft.isEmpty)) return;
    final point = [
      (1000 * p.dx / size.width).round().clamp(0, 1000),
      (1000 * p.dy / size.height).round().clamp(0, 1000),
    ];
    if (!first && draft.last[0] == point[0] && draft.last[1] == point[1]) {
      return;
    }
    setState(() {
      if (first) draft = [];
      if (draft.length == 96) {
        draft = [for (var i = 0; i < draft.length; i += 2) draft[i]];
      }
      draft.add(point);
    });
  }

  Future<void> send() async {
    if (draft.isEmpty || !myTurn) return;
    final points = List<List<int>>.of(draft);
    setState(() {
      sending = true;
      draft = [];
    });
    try {
      await play.act('stroke', {'color': color, 'points': points});
    } catch (e) {
      if (mounted) _error(context, e);
    } finally {
      if (mounted) setState(() => sending = false);
    }
  }

  Future<void> export() async {
    if (saving || saved || strokes.isEmpty) return;
    final lines = strokes;
    String caption = '我们的接画';
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('把接画做成表情'),
        content: TextFormField(
          initialValue: caption,
          maxLength: 36,
          onChanged: (v) => caption = v.trim(),
          decoration: const InputDecoration(labelText: '表情配字'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () {
              if (caption.isNotEmpty) Navigator.pop(ctx, caption);
            },
            child: const Text('保存表情'),
          ),
        ],
      ),
    );
    if (!mounted || name == null) return;
    setState(() => saving = true);
    try {
      await play.saveSticker(await drawingSticker(lines), name);
      if (mounted) setState(() => saved = true);
    } catch (e) {
      if (mounted) _error(context, e);
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final done = play.state['phase'] == 'done', lines = strokes;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          done
              ? '你们画完了'
              : myTurn
              ? '轮到你，添上一笔'
              : '轮到对方添一笔',
        ),
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 320),
            child: AspectRatio(
              aspectRatio: 1.8,
              child: LayoutBuilder(
                builder: (_, box) {
                  final size = box.biggest;
                  return DecoratedBox(
                    decoration: BoxDecoration(
                      color: const Color(0xfffdfbf6),
                      border: Border.all(color: Theme.of(context).dividerColor),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Semantics(
                      label: '双人画布，已有 ${lines.length} 笔',
                      child: GestureDetector(
                        key: const ValueKey('chat-play-canvas'),
                        behavior: HitTestBehavior.opaque,
                        onPanStart: myTurn
                            ? (e) => move(e.localPosition, size, first: true)
                            : null,
                        onPanUpdate: myTurn
                            ? (e) => move(e.localPosition, size)
                            : null,
                        onPanEnd: myTurn ? (_) => send() : null,
                        onPanCancel: myTurn
                            ? () => setState(() => draft = [])
                            : null,
                        onTapUp: myTurn
                            ? (e) {
                                move(e.localPosition, size, first: true);
                                send();
                              }
                            : null,
                        child: ClipRect(
                          child: CustomPaint(
                            size: size,
                            painter: _Ink(
                              lines,
                              draft.isEmpty
                                  ? null
                                  : {'points': draft, 'color': color},
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
        if (!done)
          Wrap(
            alignment: WrapAlignment.center,
            children: [
              for (final entry in _colors.entries)
                IconButton(
                  tooltip: entry.value.$1,
                  visualDensity: VisualDensity.compact,
                  color: entry.value.$2,
                  onPressed: !myTurn
                      ? null
                      : () => setState(() => color = entry.key),
                  icon: Icon(
                    color == entry.key ? Icons.check_circle : Icons.circle,
                  ),
                ),
            ],
          ),
        Wrap(
          alignment: WrapAlignment.center,
          children: [
            if (!done && lines.isNotEmpty && lines.last['slot'] == play.slot)
              TextButton(
                onPressed: play.busy ? null : () => play.act('undo', {}),
                child: const Text('撤销这一笔'),
              ),
            if (!done && lines.length >= 2)
              TextButton(
                onPressed: play.busy ? null : () => play.act('finish', {}),
                child: const Text('完成这张画'),
              ),
            if (done) ...[
              FilledButton.tonal(
                onPressed: saving || saved ? null : export,
                child: Text(saved ? '已加入双人表情' : '做成双人表情'),
              ),
              TextButton(
                onPressed: play.busy || saving ? null : () => play.start({}),
                child: const Text('再画一张'),
              ),
            ],
          ],
        ),
      ],
    );
  }
}

_Row? _find(List<_Row> rules, String key, Object? target) {
  for (final rule in rules) {
    if (rule[key] == target) return rule;
  }
  return null;
}

class _Codes extends StatefulWidget {
  const _Codes({required this.play});
  final PlayContext play;
  @override
  State<_Codes> createState() => _CodesState();
}

class _CodesState extends State<_Codes> {
  PlayContext get play => widget.play;
  bool tapping = false;
  int flips = 0;

  Future<void> edit([_Row? rule]) async {
    await showDialog<void>(
      context: context,
      builder: (_) => _RuleEditor(play: play, rule: rule),
    );
  }

  Future<void> remove(_Row rule) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('移除这句暗号？'),
        content: Text(rule['phrase'] as String),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('留下'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('移除'),
          ),
        ],
      ),
    );
    if (mounted && yes == true) await play.act('remove', {'id': rule['id']});
  }

  Future<void> tap(_Row rule, String sourceId, bool alreadyTapped) async {
    if (tapping || play.busy) return;
    setState(() {
      tapping = true;
      flips++;
    });
    try {
      if (!alreadyTapped) {
        await play.act('tap', {'id': rule['id'], 'source_id': sourceId});
      }
      if (mounted && rule['has_sound'] == true) {
        final data = await play.readSound(rule['id'] as String);
        if (mounted) await play.playSound(data);
      }
    } catch (e) {
      if (mounted) _error(context, e);
    } finally {
      if (mounted) setState(() => tapping = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final rules = _rows(play.state['rules']);
    final event = play.state['event'] as Map?;
    final local = _find(rules, 'phrase', play.source?['text']);
    final rule = local ?? _find(rules, 'id', event?['rule_id']);
    final sourceId = local != null
        ? (play.source?['id'])
        : (event?['source_id']);
    final reacted = event?['source_id'] == sourceId
        ? (event?['reacted_by'] as List? ?? [])
        : [];
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (rule != null && sourceId is String)
          Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Semantics(
                  button: true,
                  label: '回应暗号，${rule['phrase']}',
                  child: InkWell(
                    onTap: play.busy || tapping
                        ? null
                        : () =>
                              tap(rule, sourceId, reacted.contains(play.slot)),
                    child: AnimatedRotation(
                      turns: flips.toDouble(),
                      duration: const Duration(milliseconds: 430),
                      child: SizedBox(
                        width: 88,
                        height: 88,
                        child: FittedBox(
                          child: play.sticker(rule['sticker_id'] as String),
                        ),
                      ),
                    ),
                  ),
                ),
                Text(
                  reacted.contains(3 - play.slot)
                      ? '对方接住了「${rule['phrase']}」'
                      : '点一下，接住「${rule['phrase']}」',
                ),
              ],
            ),
          ),
        for (final rule in rules)
          ListTile(
            dense: true,
            leading: SizedBox(
              width: 42,
              height: 42,
              child: FittedBox(
                child: play.sticker(rule['sticker_id'] as String),
              ),
            ),
            title: Text(rule['phrase'] as String),
            subtitle: rule['has_sound'] == true ? const Text('带录音') : null,
            trailing: rule['owner_slot'] == play.slot
                ? Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        icon: const Icon(Icons.edit_outlined),
                        tooltip: '编辑暗号',
                        onPressed: play.busy ? null : () => edit(rule),
                      ),
                      IconButton(
                        icon: const Icon(Icons.delete_outline),
                        tooltip: '移除暗号',
                        onPressed: play.busy ? null : () => remove(rule),
                      ),
                    ],
                  )
                : null,
          ),
        if (rules.length < 8)
          TextButton.icon(
            onPressed: play.busy ? null : () => edit(),
            icon: const Icon(Icons.add),
            label: const Text('设置一句暗号'),
          ),
      ],
    );
  }
}

class _RuleEditor extends StatefulWidget {
  const _RuleEditor({required this.play, this.rule});
  final PlayContext play;
  final _Row? rule;
  @override
  State<_RuleEditor> createState() => _RuleEditorState();
}

class _RuleEditorState extends State<_RuleEditor> {
  late final phrase = TextEditingController(
    text: widget.rule?['phrase'] as String?,
  );
  late String? sticker =
      widget.rule?['sticker_id'] as String? ??
      (widget.play.stickers.isEmpty
          ? null
          : widget.play.stickers.first['id'] as String);
  Uint8List? audio;
  bool replaced = false, busy = false;
  String? error;
  bool get hasAudio =>
      audio != null || (!replaced && widget.rule?['has_sound'] == true);

  @override
  void dispose() {
    phrase.dispose();
    super.dispose();
  }

  Future<void> record() async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final captured = await widget.play.recordSound();
      if (mounted && captured != null) {
        setState(() {
          audio = captured;
          replaced = true;
        });
      }
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> save() async {
    if (phrase.text.trim().isEmpty || sticker == null || busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await widget.play.act(widget.rule == null ? 'add' : 'edit', {
        if (widget.rule != null) 'id': widget.rule!['id'],
        'phrase': phrase.text.trim(),
        'sticker_id': sticker,
        if (replaced) 'audio': audio == null ? null : base64Encode(audio!),
      });
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.rule == null ? '设置暗号' : '编辑暗号'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: phrase,
            maxLength: 48,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(labelText: '聊天里要说的原句'),
          ),
          if (widget.play.stickers.isNotEmpty)
            DropdownButtonFormField<String>(
              decoration: const InputDecoration(labelText: '出现的表情'),
              initialValue: widget.play.stickers.any((s) => s['id'] == sticker)
                  ? sticker
                  : null,
              items: [
                for (final s in widget.play.stickers)
                  DropdownMenuItem(
                    value: s['id'] as String,
                    child: Text(s['caption'] as String),
                  ),
              ],
              onChanged: busy ? null : (v) => setState(() => sticker = v),
            ),
          Wrap(
            children: [
              TextButton.icon(
                onPressed: busy ? null : record,
                icon: const Icon(Icons.mic_none),
                label: Text(hasAudio ? '重录声音' : '录一段声音'),
              ),
              if (hasAudio)
                TextButton(
                  onPressed: busy
                      ? null
                      : () => setState(() {
                          replaced = true;
                          audio = null;
                        }),
                  child: const Text('移除录音'),
                ),
            ],
          ),
          if (error != null) Text(error!),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: busy ? null : () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(
        onPressed: busy || phrase.text.trim().isEmpty || sticker == null
            ? null
            : save,
        child: const Text('保存暗号'),
      ),
    ],
  );
}
