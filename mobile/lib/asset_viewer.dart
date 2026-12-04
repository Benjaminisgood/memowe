import 'dart:io';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import 'search_app_bar.dart';

const privatePreviewChannel = MethodChannel('memowe/private-preview');

Future<({int pages, Uint8List bytes})> renderPrivatePdfPage(
  String path,
  int index,
) async {
  final page = await privatePreviewChannel.invokeMapMethod<String, dynamic>(
    'pdfPage',
    {'path': path, 'index': index},
  );
  if (page == null || page['bytes'] is! Uint8List || page['pages'] is! int) {
    throw const FormatException('无法读取这页 PDF');
  }
  return (pages: page['pages'] as int, bytes: page['bytes'] as Uint8List);
}

Future<void> viewAsset(
  BuildContext context,
  File file,
  String mime, {
  bool privateOriginal = false,
  String? title,
}) => Navigator.of(context).push<void>(
  MaterialPageRoute(
    builder: (_) => _AssetViewer(
      file: file,
      mime: mime,
      privateOriginal: privateOriginal,
      title: title,
    ),
  ),
);

class _AssetViewer extends StatefulWidget {
  const _AssetViewer({
    required this.file,
    required this.mime,
    required this.privateOriginal,
    this.title,
  });
  final File file;
  final String mime;
  final bool privateOriginal;
  final String? title;
  @override
  State<_AssetViewer> createState() => _AssetViewerState();
}

class _AssetViewerState extends State<_AssetViewer> {
  final transform = TransformationController();
  Uint8List? pixels;
  int current = 1, count = 1;
  bool loading = false;
  String? failure;
  bool get pdf => widget.mime.split(';').first.trim() == 'application/pdf';

  @override
  void initState() {
    super.initState();
    if (pdf) _load(1);
  }

  @override
  void dispose() {
    transform.dispose();
    super.dispose();
  }

  Future<void> _load(int page) async {
    setState(() {
      loading = true;
      failure = null;
    });
    try {
      final value = await renderPrivatePdfPage(widget.file.path, page - 1);
      if (!mounted) return;
      setState(() {
        pixels = value.bytes;
        current = page;
        count = value.pages;
      });
      transform.value = Matrix4.identity();
    } catch (_) {
      if (mounted) setState(() => failure = '无法打开此页，请重新获取文件后再试。');
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> _choose() async {
    final page = await showModalBottomSheet<int>(
      context: context,
      builder: (context) => SafeArea(
        child: ListView.builder(
          itemCount: count,
          itemBuilder: (context, index) => ListTile(
            title: Text('第 ${index + 1} 页'),
            selected: current == index + 1,
            onTap: () => Navigator.pop(context, index + 1),
          ),
        ),
      ),
    );
    if (mounted && page != null && page != current) await _load(page);
  }

  Future<void> _share(BuildContext button) async {
    final box = button.findRenderObject() as RenderBox?;
    if (box == null) return;
    try {
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(widget.file.path, mimeType: widget.mime)],
          sharePositionOrigin: box.localToGlobal(Offset.zero) & box.size,
        ),
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('设备暂时不能分享此文件。')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final idle = !loading;
    final image = pdf
        ? (pixels == null
              ? null
              : Image.memory(
                  pixels!,
                  fit: BoxFit.contain,
                  gaplessPlayback: true,
                ))
        : Image.file(
            widget.file,
            fit: BoxFit.contain,
            errorBuilder: (_, _, _) =>
                const Center(child: Text('图片读取失败，请重新打开。')),
          );
    return Scaffold(
      appBar: SearchAppBar(
        title: Text(
          widget.title ??
              (widget.privateOriginal
                  ? '我的原件'
                  : pdf
                  ? '票据 PDF'
                  : '图片'),
        ),
        actions: [
          Builder(
            builder: (button) => IconButton(
              tooltip: '分享或存储到文件',
              icon: const Icon(Icons.ios_share),
              onPressed: () => _share(button),
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            if (widget.privateOriginal)
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: Text('你正在查看私存原件。系统分享会发送完整文件，包括未经遮挡的内容和元数据。'),
              ),
            Expanded(
              child: Stack(
                alignment: Alignment.center,
                children: [
                  if (image != null && failure == null)
                    Positioned.fill(
                      child: InteractiveViewer(
                        transformationController: transform,
                        minScale: 1,
                        maxScale: 8,
                        child: image,
                      ),
                    ),
                  if (loading) const CircularProgressIndicator(),
                  if (failure != null)
                    Padding(
                      padding: const EdgeInsets.all(20),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(failure!, textAlign: TextAlign.center),
                          TextButton(
                            onPressed: () => _load(current),
                            child: const Text('重试'),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
            if (pdf && count > 1)
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  IconButton(
                    tooltip: '上一页',
                    onPressed: idle && current > 1
                        ? () => _load(current - 1)
                        : null,
                    icon: const Icon(Icons.chevron_left),
                  ),
                  TextButton(
                    onPressed: idle ? _choose : null,
                    child: Text('第 $current / $count 页'),
                  ),
                  IconButton(
                    tooltip: '下一页',
                    onPressed: idle && current < count
                        ? () => _load(current + 1)
                        : null,
                    icon: const Icon(Icons.chevron_right),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}
