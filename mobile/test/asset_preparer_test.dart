import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:memowe/asset_preparer.dart';
import 'package:memowe/asset_viewer.dart';
// This is the public interface of the path_provider plugin used during preparation.
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

class _TempFiles extends PathProviderPlatform {
  _TempFiles(this.dir);
  final Directory dir;
  @override
  Future<String?> getTemporaryPath() async => dir.path;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('selected PDF page is blacked out on the device before upload', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(640, 1320));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final directory = Directory.systemTemp.createTempSync('memowe-prep-');
    final previous = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _TempFiles(directory);
    addTearDown(() async {
      PathProviderPlatform.instance = previous;
      directory.deleteSync(recursive: true);
    });

    const channel = MethodChannel('memowe/private-preview');
    final input = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAGQAAABLCAIAAAAJerXgAAAAtElEQVR4nO3SsREAIAwDscD+O8MK+V6qXf35zBuW7naIWIlnBWIFYgViBWIFYgViBWIFYgViBWIFYgViBWIFYgViBWIFYgViBWIFYgViBWIFYgViBWIFYgViBWIFYgViBWIFYgViBWIFYgViBWIFYgViBWIFYgViBWIFYgViBWIFYgViBWIFYgViBWIFYgViBWIFYgViBWIFYgViBWIFYgViBWIFYgViBWIFYgViBWIFYs3eBwl1AZVgYkOsAAAAAElFTkSuQmCC',
    );
    Uint8List? renderedPage;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'pdfPage') return {'pages': 2, 'bytes': input};
      final frames = (call.arguments as Map)['frames'] as List;
      expect(frames.length, 1);
      renderedPage = frames.single as Uint8List;
      return Uint8List.fromList(utf8.encode('%PDF-protocol-fixture'));
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    AssetPreparation? prepared;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: ElevatedButton(
              onPressed: () async {
                prepared = await prepareAsset(
                  context,
                  '/unused/test.pdf',
                  '票据.pdf',
                  'ticket',
                );
              },
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    );
    Future<void> waitUntil(bool Function() condition) async {
      for (var i = 0; i < 80; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 100));
        if (condition()) return;
      }
      fail('素材编辑器没有完成操作');
    }

    await tester.tap(find.text('打开'));
    await tester.pump();
    await waitUntil(() => find.byType(RawImage).evaluate().isNotEmpty);
    await tester.pumpAndSettle();
    final box = tester.getRect(find.byType(RawImage));
    final start = Offset(
      box.left + box.width * .25,
      box.top + box.height * .25,
    );
    final gesture = await tester.startGesture(start);
    await gesture.moveTo(start + const Offset(22, 22));
    await gesture.moveTo(
      Offset(box.left + box.width * .75, box.top + box.height * .75),
    );
    await gesture.up();
    await tester.pump();
    final save = find.text('使用这个附件');
    await tester.ensureVisible(save);
    await tester.tap(save);
    await waitUntil(() => prepared != null);
    expect(prepared!.pages, [1]);
    expect(prepared!.redactions.length, 1);
    expect(
      prepared!.fields.keys,
      unorderedEquals(['visibility', 'keep_original']),
    );
    expect(prepared!.visibility, 'shared');
    expect(prepared!.keepOriginal, false);
    expect(prepared!.materializedPath, isNotNull);
    await tester.runAsync(() async {
      final codec = await ui.instantiateImageCodec(renderedPage!);
      final image = (await codec.getNextFrame()).image;
      final rgba = (await image.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      ))!;
      final center =
          4 * ((image.height ~/ 2) * image.width + (image.width ~/ 2));
      expect(rgba.buffer.asUint8List(rgba.offsetInBytes + center, 3), [
        0,
        0,
        0,
      ]);
      expect(rgba.getUint8(1), greaterThan(100));
      image.dispose();
      codec.dispose();
    });
  });
  testWidgets('private PDF viewer renders navigable pages inside Memowe', (
    tester,
  ) async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final visited = <int>[];
    final data = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAGQAAABLCAIAAAAJerXgAAAAtElEQVR4nO3SsREAIAwDscD+O8MK+V6qXf35zBuW7naIWIlnBWIFYgViBWIFYgViBWIFYgViBWIFYgViBWIFYgViBWIFYgViBWIFYgViBWIFYgViBWIFYgViBWIFYgViBWIFYgViBWIFYgViBWIFYgViBWIFYgViBWIFYgViBWIFYgViBWIFYgViBWIFYgViBWIFYgViBWIFYgViBWIFYgViBWIFYgViBWIFYgViBWIFYs3eBwl1AZVgYkOsAAAAAElFTkSuQmCC',
    );
    messenger.setMockMethodCallHandler(privatePreviewChannel, (call) async {
      visited.add((call.arguments as Map)['index'] as int);
      return {'pages': 3, 'bytes': data};
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(privatePreviewChannel, null),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: ElevatedButton(
              onPressed: () => viewAsset(
                context,
                File('/unused/private.pdf'),
                'application/pdf',
                privateOriginal: true,
              ),
              child: const Text('原始文件'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('原始文件'));
    await tester.pumpAndSettle();
    expect(find.text('我的原件'), findsOneWidget);
    expect(find.byType(InteractiveViewer), findsOneWidget);
    await tester.tap(find.byTooltip('下一页'));
    await tester.pumpAndSettle();
    expect(find.text('第 2 / 3 页'), findsOneWidget);
    await tester.tap(find.text('第 2 / 3 页'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('第 3 页'));
    await tester.pumpAndSettle();
    expect(visited, [0, 1, 2]);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('原始文件'), findsOneWidget);
  });
}
