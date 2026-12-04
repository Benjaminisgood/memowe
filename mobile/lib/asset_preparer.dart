import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/gestures.dart';
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import 'asset_viewer.dart';
import 'search_app_bar.dart';

class AssetPreparation {
  const AssetPreparation({
    required this.visibility,
    required this.keepOriginal,
    required this.pages,
    required this.redactions,
    this.materializedPath,
    this.uploadName,
  });
  final String visibility;
  final bool keepOriginal;
  final List<int> pages;
  final List<Map<String, Object>> redactions;
  final String? materializedPath;
  final String? uploadName;

  Map<String, String> get fields => {
    'visibility': visibility,
    'keep_original': keepOriginal.toString(),
    if (materializedPath == null && pages.isNotEmpty) 'pages': pages.join(','),
    if (materializedPath == null && redactions.isNotEmpty)
      'redactions': jsonEncode(redactions),
  };
}

Future<AssetPreparation?> prepareAsset(
  BuildContext context,
  String localPath,
  String filename,
  String kind,
) => Navigator.of(context).push<AssetPreparation>(
  MaterialPageRoute(
    builder: (_) => _Prepare(path: localPath, name: filename, kind: kind),
  ),
);

class _Prepare extends StatefulWidget {
  const _Prepare({required this.path, required this.name, required this.kind});
  final String path, name, kind;
  @override
  State<_Prepare> createState() => _PrepareState();
}

class _PrepareState extends State<_Prepare> {
  final Map<int, List<Rect>> masks = {};
  final Set<int> selected = {1};
  bool busy = false, keep = false, share = true, wholePdf = false;
  int current = 1, count = 1;
  ui.Image? preview;
  Offset? start, drag;
  int? drawingPointer;
  String? error;
  bool get pdf => widget.name.toLowerCase().endsWith('.pdf');
  bool get editing => !pdf || (!wholePdf && selected.contains(current));

  @override
  void initState() {
    super.initState();
    _showPage(1);
  }

  @override
  void dispose() {
    preview?.dispose();
    super.dispose();
  }

  Future<ui.Image> _read(int page) async {
    Uint8List bytes;
    if (pdf) {
      final reply = await renderPrivatePdfPage(widget.path, page - 1);
      count = reply.pages;
      bytes = reply.bytes;
    } else {
      bytes = await File(widget.path).readAsBytes();
    }
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    try {
      final descriptor = await ui.ImageDescriptor.encoded(buffer);
      try {
        final edge = math.max(descriptor.width, descriptor.height);
        // Match server sharing limits without allocating a full camera frame in the preview.
        final width = edge > 2400
            ? math.max(1, (descriptor.width * 2400 / edge).round())
            : descriptor.width;
        final codec = await descriptor.instantiateCodec(targetWidth: width);
        try {
          return (await codec.getNextFrame()).image;
        } finally {
          codec.dispose();
        }
      } finally {
        descriptor.dispose();
      }
    } finally {
      buffer.dispose();
    }
  }

  Future<void> _showPage(int index) async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final image = await _read(index);
      if (!mounted) {
        image.dispose();
        return;
      }
      final previous = preview;
      setState(() {
        preview = image;
        current = index;
        start = drag = null;
      });
      previous?.dispose();
    } catch (_) {
      if (mounted) {
        setState(() {
          error = '无法预览，请检查文件是否完整或已加密。';
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          busy = false;
        });
      }
    }
  }

  Future<Uint8List> _flatten(int number) async {
    final image = number == current && preview != null
        ? preview!
        : await _read(number);
    try {
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      canvas.drawImage(image, Offset.zero, Paint());
      final paint = Paint()..color = Colors.black;
      for (final r in masks[number] ?? <Rect>[]) {
        canvas.drawRect(
          Rect.fromLTRB(
            (r.left * image.width).floorToDouble(),
            (r.top * image.height).floorToDouble(),
            (r.right * image.width).ceilToDouble(),
            (r.bottom * image.height).ceilToDouble(),
          ),
          paint,
        );
      }
      final picture = recorder.endRecording();
      try {
        final merged = await picture.toImage(image.width, image.height);
        try {
          final data = await merged.toByteData(format: ui.ImageByteFormat.png);
          if (data == null) throw const FormatException();
          return data.buffer.asUint8List(
            data.offsetInBytes,
            data.lengthInBytes,
          );
        } finally {
          merged.dispose();
        }
      } finally {
        picture.dispose();
      }
    } finally {
      if (!identical(image, preview)) image.dispose();
    }
  }

  Future<void> _finish() async {
    if (busy || preview == null || (pdf && !wholePdf && selected.isEmpty)) {
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    File? temp;
    try {
      final pages = selected.toList()..sort();
      String? filename;
      if (!pdf || !wholePdf) {
        Uint8List data;
        if (pdf) {
          final frames = <Uint8List>[];
          for (final p in pages) {
            frames.add(await _flatten(p));
          }
          data = (await privatePreviewChannel.invokeMethod<Uint8List>(
            'buildPdf',
            {'frames': frames},
          ))!;
          filename = '分享票面.pdf';
        } else {
          data = await _flatten(1);
          filename = widget.kind == 'photo' ? '照片.png' : '分享票面.png';
        }
        if (data.length > 12 * 1024 * 1024) {
          throw const FormatException('处理后大于 12 MiB，请减少页数或缩小图片后重试。');
        }
        final root = await getTemporaryDirectory();
        temp = File(
          '${root.path}/${const Uuid().v4()}${pdf ? '.pdf' : '.png'}',
        );
        await temp.writeAsBytes(data, flush: true);
      }
      if (!mounted) {
        if (temp != null) await temp.delete();
        return;
      }
      final result = AssetPreparation(
        visibility: share ? 'shared' : 'private',
        keepOriginal: keep && !wholePdf,
        pages: pdf && !wholePdf ? pages : [],
        redactions: [
          if (!wholePdf)
            for (final p in pages)
              for (final r in masks[p] ?? <Rect>[])
                {
                  'page': p,
                  'rect': [r.left, r.top, r.right, r.bottom],
                },
        ],
        materializedPath: temp?.path,
        uploadName: filename,
      );
      Navigator.of(context).pop(result);
    } catch (e) {
      if (temp != null && await temp.exists()) await temp.delete();
      if (mounted) {
        setState(() {
          busy = false;
          error = e is FormatException ? e.message : '无法生成分享版，请检查页数或文件后重试。';
        });
      }
    }
  }

  Widget _picture(ui.Image image) => LayoutBuilder(
    builder: (context, constraints) {
      final ratio = image.width / image.height;
      final w = math.min(constraints.maxWidth, 320 * ratio);
      final size = Size(w, w / ratio);
      Offset point(Offset p) => Offset(
        (p.dx / size.width).clamp(0, 1),
        (p.dy / size.height).clamp(0, 1),
      );
      final drawing = start != null && drag != null
          ? Rect.fromPoints(start!, drag!)
          : null;
      return Center(
        child: SizedBox.fromSize(
          size: size,
          child: RawGestureDetector(
            gestures: editing && !busy
                ? <Type, GestureRecognizerFactory>{
                    EagerGestureRecognizer:
                        GestureRecognizerFactoryWithHandlers<
                          EagerGestureRecognizer
                        >(EagerGestureRecognizer.new, (_) {}),
                  }
                : const {},
            child: Listener(
              behavior: HitTestBehavior.opaque,
              onPointerDown: editing && !busy
                  ? (event) {
                      if (drawingPointer != null) return;
                      setState(() {
                        drawingPointer = event.pointer;
                        start = drag = point(event.localPosition);
                      });
                    }
                  : null,
              onPointerMove: (event) {
                if (event.pointer == drawingPointer) {
                  setState(() => drag = point(event.localPosition));
                }
              },
              onPointerUp: (event) {
                if (event.pointer != drawingPointer) return;
                setState(() {
                  if (start != null) {
                    final rect = Rect.fromPoints(
                      start!,
                      point(event.localPosition),
                    );
                    if (rect.width > 0.008 && rect.height > 0.008) {
                      (masks[current] ??= []).add(rect);
                    }
                  }
                  drawingPointer = null;
                  start = drag = null;
                });
              },
              onPointerCancel: (event) {
                if (event.pointer == drawingPointer) {
                  setState(() {
                    drawingPointer = null;
                    start = drag = null;
                  });
                }
              },
              child: Stack(
                fit: StackFit.expand,
                children: [
                  RawImage(image: image, fit: BoxFit.fill),
                  if (editing)
                    for (final rect in [...?masks[current], ?drawing])
                      Positioned.fromRect(
                        rect: Rect.fromLTRB(
                          rect.left * w,
                          rect.top * size.height,
                          rect.right * w,
                          rect.bottom * size.height,
                        ),
                        child: const ColoredBox(color: Colors.black),
                      ),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: SearchAppBar(title: const Text('准备附件')),
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(18, 8, 18, 32),
        children: [
          Text(widget.name, maxLines: 2, overflow: TextOverflow.ellipsis),
          const SizedBox(height: 12),
          if (preview != null)
            _picture(preview!)
          else if (busy)
            const Center(child: CircularProgressIndicator()),
          if (pdf && preview != null)
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                IconButton(
                  tooltip: '上一页',
                  onPressed: busy || current <= 1
                      ? null
                      : () => _showPage(current - 1),
                  icon: const Icon(Icons.chevron_left),
                ),
                Text('第 $current / $count 页'),
                IconButton(
                  tooltip: '下一页',
                  onPressed: busy || current >= count
                      ? null
                      : () => _showPage(current + 1),
                  icon: const Icon(Icons.chevron_right),
                ),
              ],
            ),
          if (pdf && !wholePdf && preview != null)
            CheckboxListTile(
              value: selected.contains(current),
              contentPadding: EdgeInsets.zero,
              title: const Text('收入当前页'),
              subtitle: Text('已选 ${selected.length} 页，最多 8 页'),
              onChanged: busy
                  ? null
                  : (v) => setState(() {
                      if (v == true && selected.length < 8) {
                        selected.add(current);
                      } else if (v == false) {
                        selected.remove(current);
                      }
                    }),
            ),
          if (editing && preview != null)
            Row(
              children: [
                const Expanded(child: Text('在预览上拖出黑框，遮住不想分享的内容。')),
                IconButton(
                  tooltip: '撤销上一个黑框',
                  icon: const Icon(Icons.undo),
                  onPressed: (masks[current]?.isNotEmpty ?? false) && !busy
                      ? () => setState(() {
                          masks[current]!.removeLast();
                        })
                      : null,
                ),
              ],
            ),
          if (pdf)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('使用完整 PDF 原件'),
              subtitle: const Text('包含所有页面、文字和文件元数据。'),
              value: wholePdf,
              onChanged: busy
                  ? null
                  : (v) => setState(() {
                      wholePdf = v;
                    }),
            ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('只存给自己'),
            subtitle: Text(share ? '发到聊天或回忆后，对方才能看到。' : '只进我的素材库，不发送给对方。'),
            value: !share,
            onChanged: busy
                ? null
                : (v) => setState(() {
                    share = !v;
                  }),
          ),
          if (!pdf || !wholePdf)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('另外私存原件'),
              subtitle: const Text('把含原始信息的完整文件存到自己的服务器，仅你的账号可以下载。'),
              value: keep,
              onChanged: busy
                  ? null
                  : (v) => setState(() {
                      keep = v;
                    }),
            ),
          if (error != null)
            Text(
              error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          const SizedBox(height: 12),
          FilledButton(
            onPressed:
                busy ||
                    preview == null ||
                    (pdf && !wholePdf && selected.isEmpty)
                ? null
                : _finish,
            child: Text(
              busy
                  ? '正在处理…'
                  : share
                  ? '使用这个附件'
                  : '保存到我的素材库',
            ),
          ),
        ],
      ),
    ),
  );
}
