import 'dart:async';

import 'package:flutter/foundation.dart';

import 'store.dart';

/// One visible list drives both the sheet and the pins on this landmark.
class LandmarkNotes extends ChangeNotifier {
  LandmarkNotes(this.store, this.placeId);
  final MemoweStore store;
  final String placeId;
  List<Json> rows = const [];
  Object? error;
  bool loaded = false;
  bool _active = false;
  int _read = 0;
  String? _version;

  void resume() {
    if (_active) return;
    _active = true;
    store.addListener(_storeChanged);
    unawaited(refresh());
  }

  void suspend() {
    if (!_active) return;
    _active = false;
    store.removeListener(_storeChanged);
    ++_read;
  }

  void _storeChanged() {
    if (_version != store.contentVersion) unawaited(refresh());
  }

  Future<void> refresh() async {
    if (!_active) return;
    final request = ++_read;
    _version = store.contentVersion;
    try {
      final result = await store.placeVoiceNotes(placeId);
      if (request != _read) return;
      rows = result;
      loaded = true;
      error = null;
    } catch (cause) {
      if (request != _read) return;
      if (cause is ApiFailure && [401, 403, 404].contains(cause.status)) {
        rows = const [];
      }
      _version = null;
      error = cause;
    }
    notifyListeners();
  }

  Future<void> remove(String noteId) async {
    await store.removePlaceVoice(placeId, noteId);
    if (!_active) return;
    // Ignore reads already in flight when the server acknowledged deletion.
    ++_read;
    rows = rows.where((row) => row['id'] != noteId).toList();
    error = null;
    notifyListeners();
    unawaited(refresh());
  }

  List<Json> markers(int modelVersion) {
    final ids = rows.map((row) => row['id']).toSet();
    return [
      for (final row in rows)
        if (row['model_version'] == modelVersion &&
            row['anchor_x'] is num &&
            !ids.contains(row['reply_to']))
          {
            'id': row['id'],
            'kind': row['kind'] ?? 'audio',
            'x': row['anchor_x'],
            'y': row['anchor_y'],
            'z': row['anchor_z'],
          },
    ];
  }

  @override
  void dispose() {
    suspend();
    super.dispose();
  }
}
