typedef _Row = Map<String, dynamic>;

class ChatTriggerHint {
  const ChatTriggerHint._(this.id, this.kind, this.intent, this._gate, this._signature);
  final String id, kind, intent;
  final String _gate;
  final int _signature;
}

final _inviteChild = RegExp(
  r'^(?:要不(?:然)?|那就|要不要|咱们|我们)?(?:请|让|叫|喊|邀请)(?:我们家(?:的)?|咱家(?:的)?)?'
  r'(?:小朋友|小孩儿?|小孩子|宝宝)(?:来|出来|进来)(?:评评理|聊聊(?:天)?|说句话|玩(?:一会儿?)?|串(?:个)?门|坐坐)?'
  r'(?:吧|呀|嘛|吗)?[？?。！!～~]?$',
);

class _Candidate {
  _Candidate(this.signature);
  final int signature;
  final kinds = <String>{};
}

class ChatTriggerTracker {
  static const semanticKinds = {'dinner', 'wishes', 'listen'};
  String? _session;
  int _epoch = 0, _revision = 0;
  bool _sending = false;
  final _after = <String, int>{};
  final _pending = <String, _Candidate>{};
  final _hints = <String, ChatTriggerHint>{};

  List<ChatTriggerHint> get hints => List.unmodifiable(_hints.values);

  void dismiss(ChatTriggerHint hint) {
    if (identical(_hints[hint.id], hint)) _remove(hint.id);
  }

  void _remove(String id) {
    _pending.remove(id);
    if (_hints.remove(id) != null) _revision++;
  }

  void _offer(String id, String kind, String intent, int signature, [String? gate]) {
    if (_hints.containsKey(id)) return;
    _hints[id] = ChatTriggerHint._(id, kind, intent, gate ?? kind, signature);
    _pending.remove(id);
    _revision++;
  }

  void _reset(String session) {
    if (_hints.isNotEmpty) _revision++;
    _epoch++;
    _session = session;
    _sending = false;
    _hints.clear();
    _pending.clear();
    _after.clear();
  }

  bool _ordinary(_Row row) =>
      row['seq'] is int &&
      row['id'] is String &&
      row['pending'] != true &&
      row['withdrawn'] != true &&
      row['is_edit_notice'] != true &&
      row['memory_card'] == null &&
      row['activity_id'] == null &&
      row['exhibit_id'] == null &&
      row['asset_id'] == null &&
      row['place_invite_id'] == null &&
      (row['sticker_id'] ?? '') == '' &&
      (row['memory_source_key'] ?? '') == '' &&
      row['text'] is String &&
      (row['text'] as String).trim().isNotEmpty;

  /// Call with a loaded snapshot. Each newly enabled trigger begins at its own
  /// high-water mark. In-flight responses belong only to their original login.
  Future<bool> update({
    required String session,
    required List<Map<String, dynamic>> messages,
    required Map<String, dynamic> overview,
    required bool childEnabled,
    required Future<List<Map<String,dynamic>>> Function(List<String> ids) recognize,
  }) async {
    final before = _revision;
    if (_session != session) _reset(session);
    if (session.isEmpty) return _revision != before;
    final plugins = overview['plugins'] as Map? ?? const {};
    bool shared(String kind) =>
        plugins[kind]?['enabled'] == true &&
        plugins[kind]?['partner_enabled'] == true;
    final enabled = {
      for (final kind in semanticKinds)
        if (shared(kind) && plugins[kind]['both_recognize'] == true) kind,
      if (shared('draw')) 'draw',
      if (childEnabled) 'child',
    };
    final codes = <String, String>{};
    if (shared('code')) {
      for (final rule
          in (overview['codes'] as List? ?? const []).whereType<Map>()) {
        final phrase = rule['phrase'], id = rule['id'];
        if (phrase is String && id is String && phrase.isNotEmpty) {
          // Renaming an existing code creates a fresh consent boundary for that spelling.
          codes[phrase] = 'code/$id/$phrase';
        }
      }
      enabled.addAll(codes.values);
    }
    _after.removeWhere((key, _) => !enabled.contains(key));
    if (enabled.isEmpty) {
      for (final id in _hints.keys.toList()) {
        _remove(id);
      }
      _pending.clear();
      return before != _revision;
    }
    var latest = 0;
    for (final message in messages) {
      final seq = message['seq'];
      if (seq is int && seq > latest) latest = seq;
    }
    for (final gate in enabled) {
      _after.putIfAbsent(gate, () => latest);
    }
    final cutoff = _after.values.reduce((a, b) => a < b ? a : b);
    final rows = <String, _Row>{};
    for (final message in messages) {
      final seq = message['seq'], id = message['id'];
      if (seq is! int || (seq <= cutoff && !_hints.containsKey(id) && !_pending.containsKey(id))) continue;
      if (_ordinary(message)) rows[message['id'] as String] = message;
    }
    for (final hint in hints) {
      final text = rows[hint.id]?['text'] as String?;
      if (text == null || !enabled.contains(hint._gate) || text.hashCode != hint._signature) {
        _remove(hint.id);
      }
    }
    _pending.removeWhere((id, candidate) {
      candidate.kinds.retainAll(enabled);
      return rows[id]?['text']?.hashCode != candidate.signature ||
          candidate.kinds.isEmpty;
    });
    for (final row in rows.values) {
      final id = row['id'] as String,
          text = row['text'] as String,
          seq = row['seq'] as int;
      if (_hints.containsKey(id)) continue;
      bool newFor(String? gate) =>
          gate != null && _after.containsKey(gate) && seq > _after[gate]!;
      if (newFor(codes[text])) {
        _offer(id, 'code', 'open', text.hashCode, codes[text]);
      } else if (newFor('draw') && text == '/接画') {
        _offer(id, 'draw', 'open', text.hashCode);
      } else if (newFor('child') &&
          (text == '/邀请小孩' || _inviteChild.hasMatch(text))) {
        _offer(id, 'child', 'open', text.hashCode);
      } else {
        for (final kind in semanticKinds.where(newFor)) {
          _pending
              .putIfAbsent(id, () => _Candidate(text.hashCode))
              .kinds
              .add(kind);
        }
      }
    }
    for (final key in enabled) {
      if (latest > _after[key]!) _after[key] = latest;
    }
    if (!_sending && _pending.isNotEmpty) await _classify(recognize);
    return before != _revision;
  }

  Future<void> _classify(
    Future<List<_Row>> Function(List<String>) recognize,
  ) async {
    final epoch = _epoch;
    _sending = true;
    try {
      while (epoch == _epoch && _pending.isNotEmpty) {
        final ids = _pending.keys.take(16).toList();
        final batch = {for (final id in ids) id: _pending[id]!};
        final matches = await recognize(ids);
        if (epoch != _epoch) return;
        for (final match in matches) {
          final id = match['id'],
              kind = match['kind'],
              intent = match['intent'];
          final candidate = batch[id];
          if (candidate == null ||
              !identical(candidate, _pending[id]) ||
              !candidate.kinds.contains(kind)) {
            continue;
          }
          if (kind == 'wishes'
              ? (intent == 'save' || intent == 'draw')
              : intent == 'open') {
            _offer(
              id as String,
              kind as String,
              intent as String,
              candidate.signature,
            );
          }
        }
        for (final id in ids) {
          if (identical(batch[id], _pending[id])) _pending.remove(id);
        }
      }
    } on Exception {
      // Retain the batch for the next foreground refresh. Local hints still work offline.
    } finally {
      if (_epoch == epoch) _sending = false;
    }
  }
}
