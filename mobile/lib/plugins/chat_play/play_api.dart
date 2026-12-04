import 'dart:typed_data';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

typedef PlayData = Map<String, dynamic>;

class PlayContext {
  const PlayContext({
    required this.kind,
    required this.state,
    required this.slot,
    required this.busy,
    required this.source,
    required this.messages,
    required this.start,
    required this.act,
    required this.plan,
    required this.jumpToMessage,
    required this.stickers,
    required this.sticker,
    required this.saveSticker,
    required this.recordSound,
    required this.playSound,
    required this.readSound,
  });
  final String kind;
  final PlayData state;
  final int slot;
  final bool busy;
  final PlayData? source;
  final List<PlayData> messages, stickers;
  final Future<void> Function(PlayData data) start;
  final Future<void> Function(String action, PlayData data) act;
  final Future<void> Function(String title) plan;
  final Future<void> Function(String id) jumpToMessage;
  final Widget Function(String id) sticker;
  final Future<void> Function(Uint8List png, String caption) saveSticker;
  final Future<Uint8List?> Function() recordSound;
  final Future<void> Function(Uint8List bytes) playSound;
  final Future<Uint8List> Function(String codeId) readSound;
}
