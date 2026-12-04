import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

String _digest(Uint8List bytes) => sha256.convert(bytes).toString();

/// One login's private, purgeable copies of the models in its last snapshot.
class LandmarkModelCache {
  LandmarkModelCache(this._directory, {this.suffix = '.glb'});

  final Future<Directory> Function() _directory;
  final String suffix;
  final _inFlight = <String, Future<Uint8List>>{};
  Future<void> _disk = Future.value();
  Set<String>? _allowed;
  bool _closed = false;

  static final _hexDigest = RegExp(r'^[0-9a-f]{64}$');
  static bool validDigest(String value) => _hexDigest.hasMatch(value);

  void _check(String digest) {
    if (_closed || _allowed?.contains(digest) != true || !validDigest(digest)) {
      throw StateError('地标已更新或无法访问，请重新进入。');
    }
  }

  // Serialize commits and eviction, while allowing downloads in parallel.
  Future<void> _changeFiles(Future<void> Function(Directory) change) {
    return _disk = _disk.then((_) async {
      try {
        await change(await _directory());
      } on Exception {
        // OS eviction or unavailable cache storage must not prevent rendering.
      }
    });
  }

  Future<void> retain(Set<String> digests) {
    if (_closed || setEquals(_allowed, digests)) return _disk;
    _allowed = Set.unmodifiable(digests);
    return _changeFiles((dir) async {
      if (!await dir.exists()) return;
      await for (final entry in dir.list(followLinks: false)) {
        final name = entry.uri.pathSegments.last;
        if (entry is File &&
            (!name.endsWith(suffix) ||
                !_allowed!.contains(
                  name.substring(0, name.length - suffix.length),
                ))) {
          await entry.delete();
        }
      }
    });
  }

  Future<void> clear() {
    _closed = true;
    _allowed = const {};
    return _changeFiles((dir) async {
      if (await dir.exists()) await dir.delete(recursive: true);
    });
  }

  Future<Uint8List> read(
    String digest,
    int size,
    Future<Uint8List> Function() download,
  ) async {
    _check(digest);
    final bytes = await (_inFlight[digest] ??= _load(digest, size, download)
        .whenComplete(() {
          _inFlight.remove(digest);
        }));
    _check(digest);
    return bytes;
  }

  Future<bool> _matches(Uint8List bytes, int size, String digest) async {
    if (bytes.length != size) return false;
    final actual = bytes.length >= 256 * 1024
        ? await compute(_digest, bytes)
        : _digest(bytes);
    return actual == digest;
  }

  Future<Uint8List> _load(
    String digest,
    int size,
    Future<Uint8List> Function() download,
  ) async {
    try {
      final dir = await _directory();
      final file = File('${dir.path}/$digest$suffix');
      if (await file.length() == size) {
        final bytes = await file.readAsBytes();
        if (await _matches(bytes, size, digest)) return bytes;
      }
    } on Exception {
      // First use, storage pressure and cache clearing all lead here.
    }
    _check(digest);
    final bytes = await download();
    _check(digest);
    if (!await _matches(bytes, size, digest)) {
      throw const FormatException('下载的地标与当前版本不符，请刷新后重试。');
    }
    await _changeFiles((dir) async {
      if (_closed || !_allowed!.contains(digest)) return;
      await dir.create(recursive: true);
      final temp = File('${dir.path}/${const Uuid().v4()}.part');
      try {
        await temp.writeAsBytes(bytes, flush: true);
        if (!_closed && _allowed!.contains(digest)) {
          await temp.rename('${dir.path}/$digest$suffix');
        }
      } finally {
        if (await temp.exists()) await temp.delete();
      }
    });
    return bytes;
  }
}
