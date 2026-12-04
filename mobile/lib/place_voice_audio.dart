import 'package:flutter/services.dart';
import 'package:uuid/uuid.dart';

/// Audio for one open voice-note sheet. A closing sheet cannot stop another.
class PlaceVoiceAudio {
  static const _channel = MethodChannel('memowe/place-voice');
  final _owner = const Uuid().v4();
  bool _disposed = false;

  Future<T?> _call<T>(String method, {Uint8List? audio}) {
    if (_disposed) throw StateError('留声已关闭');
    return _channel.invokeMethod<T>(method, {'owner': _owner, 'audio': ?audio});
  }

  Future<void> startRecording() => _call<void>('record');

  Future<Uint8List> stopRecording() async {
    final audio = await _call<Uint8List>('finish');
    if (audio == null || audio.isEmpty) throw StateError('没有录到声音');
    return audio;
  }

  Future<void> cancelRecording() => _call<void>('cancel');

  /// Completes when playback ends or the listener stops it.
  Future<void> play(Uint8List bytes) => _call<void>('play', audio: bytes);
  Future<void> stopPlayback() => _call<void>('stop');

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await _channel.invokeMethod<void>('dispose', {'owner': _owner});
  }
}
