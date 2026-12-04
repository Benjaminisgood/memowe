import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:memowe/landmark_model_cache.dart';

// A valid GLB with a named, empty scene. A and B have identical lengths.
Uint8List _model(String name) {
  final json = utf8.encode(
    '{"asset":{"version":"2.0"},"scenes":[{"name":"$name"}],"scene":0}',
  );
  final padded = (json.length + 3) & ~3;
  final bytes = Uint8List(20 + padded);
  final header = ByteData.sublistView(bytes);
  header.setUint32(0, 0x46546c67, Endian.little);
  header.setUint32(4, 2, Endian.little);
  header.setUint32(8, bytes.length, Endian.little);
  header.setUint32(12, padded, Endian.little);
  header.setUint32(16, 0x4e4f534a, Endian.little);
  bytes.fillRange(20, bytes.length, 0x20);
  bytes.setRange(20, 20 + json.length, json);
  return bytes;
}

void main() {
  test(
    'a miniature portrait reopens offline and is evicted on removal',
    () async {
      final dir = await Directory.systemTemp.createTemp(
        'memowe-miniature-preview-',
      );
      addTearDown(() => dir.delete(recursive: true));
      final portrait = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhQGAWjR9awAAAABJRU5ErkJggg==',
      );
      final hash = sha256.convert(portrait).toString();
      final first = LandmarkModelCache(() async => dir, suffix: '.png');
      await first.retain({hash});
      await first.read(hash, portrait.length, () async => portrait);
      final file = File('${dir.path}/$hash.png');
      expect(await file.exists(), isTrue);
      final reopened = LandmarkModelCache(() async => dir, suffix: '.png');
      await reopened.retain({hash});
      expect(
        await reopened.read(
          hash,
          portrait.length,
          () async => throw StateError('offline'),
        ),
        portrait,
      );
      await reopened.retain({});
      expect(await file.exists(), isFalse);
    },
  );

  final first = _model('A'), second = _model('B');
  final a = sha256.convert(first).toString();
  final b = sha256.convert(second).toString();
  late Directory temp, directory;
  late LandmarkModelCache cache;
  late int downloads;

  Future<Uint8List> downloadFirst() async {
    downloads++;
    return first;
  }

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('memowe-landmark-cache-');
    directory = Directory('${temp.path}/session-1');
    cache = LandmarkModelCache(() async => directory);
    downloads = 0;
    await cache.retain({a});
  });
  tearDown(() => temp.delete(recursive: true));

  test('street, interior and a restarted client share one download', () async {
    expect(await cache.read(a, first.length, downloadFirst), first);
    expect(await cache.read(a, first.length, downloadFirst), first);
    final restarted = LandmarkModelCache(() async => directory);
    await restarted.retain({a});
    expect(await restarted.read(a, first.length, downloadFirst), first);
    expect(downloads, 1);
  });

  test('two simultaneous visits share the in-flight download', () async {
    final started = Completer<void>(), response = Completer<Uint8List>();
    Future<Uint8List> download() {
      downloads++;
      if (!started.isCompleted) started.complete();
      return response.future;
    }

    final street = cache.read(a, first.length, download);
    await started.future;
    final interior = cache.read(a, first.length, download);
    response.complete(first);
    expect(await Future.wait([street, interior]), [first, first]);
    expect(downloads, 1);
  });

  test(
    'evicted files and equal-length corrupt files redownload once',
    () async {
      final file = File('${directory.path}/$a.glb');
      await cache.read(a, first.length, downloadFirst);
      await file.delete();
      expect(await cache.read(a, first.length, downloadFirst), first);
      await file.writeAsBytes(second);
      expect(await cache.read(a, first.length, downloadFirst), first);
      expect(await file.readAsBytes(), first);
      expect(await cache.read(a, first.length, downloadFirst), first);
      expect(downloads, 3);
    },
  );

  test(
    'a bad digest, wrong size or network failure leaves no cache hit',
    () async {
      await expectLater(
        cache.read(a, first.length, () async => second),
        throwsFormatException,
      );
      await expectLater(
        cache.read(a, first.length + 1, downloadFirst),
        throwsFormatException,
      );
      await expectLater(
        cache.read(
          a,
          first.length,
          () async => throw const SocketException('offline'),
        ),
        throwsA(isA<SocketException>()),
      );
      expect(await File('${directory.path}/$a.glb').exists(), isFalse);
      expect(await cache.read(a, first.length, downloadFirst), first);
      expect(await cache.read(a, first.length, downloadFirst), first);
      expect(downloads, 2);
    },
  );

  test(
    'a replacement uses new bytes and removal prunes the last file',
    () async {
      await cache.read(a, first.length, downloadFirst);
      await cache.retain({b});
      expect(await File('${directory.path}/$a.glb').exists(), isFalse);
      await expectLater(
        cache.read(a, first.length, downloadFirst),
        throwsStateError,
      );
      Future<Uint8List> downloadSecond() async {
        downloads++;
        return second;
      }

      expect(await cache.read(b, second.length, downloadSecond), second);
      expect(await cache.read(b, second.length, downloadSecond), second);
      await cache.retain({});
      expect(await File('${directory.path}/$b.glb').exists(), isFalse);
      expect(downloads, 2);
    },
  );

  for (final logout in [false, true]) {
    test(
      'pending bytes cannot restore a ${logout ? 'signed-out' : 'removed'} model',
      () async {
        final started = Completer<void>(), response = Completer<Uint8List>();
        final request = cache.read(a, first.length, () {
          started.complete();
          return response.future;
        });
        final rejected = expectLater(request, throwsStateError);
        await started.future;
        final cleanup = logout ? cache.clear() : cache.retain({b});
        response.complete(first);
        await Future.wait([cleanup, rejected]);
        await expectLater(
          cache.read(a, first.length, downloadFirst),
          throwsStateError,
        );
        expect(await File('${directory.path}/$a.glb').exists(), isFalse);
        if (logout) expect(await directory.exists(), isFalse);
        expect(downloads, 0);
      },
    );
  }

  test(
    'an unwritable disk still lets the current visit display the model',
    () async {
      final blocker = File('${temp.path}/regular-file');
      await blocker.writeAsString('test');
      final path = Directory('${blocker.path}/session');
      final blocked = LandmarkModelCache(() async => path);
      await blocked.retain({a});
      expect(await blocked.read(a, first.length, downloadFirst), first);
      expect(await path.exists(), isFalse);
      await blocker.delete();
      expect(await blocked.read(a, first.length, downloadFirst), first);
      expect(await blocked.read(a, first.length, downloadFirst), first);
      expect(downloads, 2);
    },
  );

  test('the same model in a different login uses its own directory', () async {
    await cache.read(a, first.length, downloadFirst);
    final other = Directory('${temp.path}/session-2');
    final partner = LandmarkModelCache(() async => other);
    await partner.retain({a});
    expect(await partner.read(a, first.length, downloadFirst), first);
    await cache.clear();
    expect(await directory.exists(), isFalse);
    expect(await partner.read(a, first.length, downloadFirst), first);
    expect(downloads, 2);
  });
}
