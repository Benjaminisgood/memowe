part of 'app.dart';

bool _canSelectForChatPlugin(_Row message) =>
    message['role'] != 'assistant' &&
    message['withdrawn'] != true &&
    message['pending'] != true &&
    _str(message['id']).isNotEmpty &&
    _str(message['text']).trim().isNotEmpty;

String _agentMemberName(MemoweStore store, dynamic id) {
  final name = _name(store, id);
  if (name != store.agentName &&
      !store.members.any((m) => m['id'] != id && m['name'] == name)) {
    return name;
  }
  return '$name（${id == store.me['id'] ? '我' : '对方'}）';
}

String _chatAuthorName(MemoweStore store, _Row message) =>
    message['role'] == 'assistant'
    ? store.agentName
    : _agentMemberName(store, message['author_id']);

bool _addressesAgent(String text, String name) {
  final names = [RegExp.escape(name), 'AI'].join('|');
  return RegExp(
        '(?<![a-z0-9._+%@-])[@＠](?:$names)(?![a-z0-9_@+-]|\\.[a-z0-9])',
        caseSensitive: false,
      ).hasMatch(text) ||
      RegExp(r'^[@＠](?=\s|$)').hasMatch(text.trimLeft());
}

class _MentionSuggestion extends StatelessWidget {
  const _MentionSuggestion({required this.draft, required this.focus});
  final TextEditingController draft;
  final FocusNode focus;

  @override
  Widget build(BuildContext context) {
    final name = _World.of(context).agentName;
    final mention = '@$name ';
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: draft,
      builder: (context, value, _) {
        final selection = value.selection;
        if (!selection.isValid || !selection.isCollapsed) {
          return const SizedBox.shrink();
        }
        final end = selection.extentOffset;
        final hit = RegExp(
          r'(?<![a-z0-9._+%@-])[@＠]([^@＠\n]*)$',
          caseSensitive: false,
        ).firstMatch(value.text.substring(0, end));
        if (hit == null) return const SizedBox.shrink();
        final prefix = hit.group(1)!.toLowerCase();
        if (!name.toLowerCase().startsWith(prefix) &&
            !'ai'.startsWith(prefix)) {
          return const SizedBox.shrink();
        }
        return Align(
          alignment: Alignment.centerLeft,
          child: Padding(
            padding: const EdgeInsets.only(left: 16),
            child: ActionChip(
              key: const ValueKey('chat-mention-ai'),
              avatar: const Icon(Icons.auto_awesome, size: 17),
              label: Text('@$name'),
              tooltip: '在输入框里提及$name',
              onPressed: () {
                final text = value.text.replaceRange(hit.start, end, mention);
                draft.value = TextEditingValue(
                  text: text,
                  selection: TextSelection.collapsed(
                    offset: hit.start + mention.length,
                  ),
                );
                focus.requestFocus();
              },
            ),
          ),
        );
      },
    );
  }
}

class _AgentChatCard extends StatefulWidget {
  const _AgentChatCard({
    super.key,
    required this.message,
    required this.highlighted,
    required this.onMenu,
    required this.onReply,
  });
  final _Row message;
  final bool highlighted;
  final VoidCallback onMenu, onReply;
  @override
  State<_AgentChatCard> createState() => _AgentChatCardState();
}

class _AgentChatCardState extends State<_AgentChatCard> {
  bool busy = false;
  Future<void> submit(Future<void> Function() action) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await _action(context, action);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = _World.of(context);
    final message = widget.message;
    final card = message['agent_card'] as Map? ?? const {};
    final id = _str(card['id']);
    final revision = card['revision'] as int? ?? 0;
    final requester = _agentMemberName(store, card['requester_id']);
    final status = _str(card['status']), tool = _str(card['tool']);
    final proposed = Map<String, dynamic>.from(
      card['proposed'] as Map? ?? const {},
    );
    final approved = _strings(card['approved_by']).toSet();
    final myId = _str(store.me['id']);
    final text = _str(message['text']);
    final citations = _rows(card['citations']);
    final resultId = _str(card['result_id']);
    final npcChange = tool == 'maintain_npcs';
    final exhibit = tool == 'exhibit' || tool == 'edit_exhibit';
    final result = resultId.isEmpty || npcChange
        ? null
        : _withId(exhibit ? store.venueExhibits : store.activities, resultId);
    final statusText = switch (status) {
      'queued' || 'working' => '正在处理',
      'review' => '待两人确认',
      'applied' => approved.length == 2 ? '两人已同意 · 已完成' : '',
      'declined' => '${_agentMemberName(store, card['declined_by'])}不同意',
      'failed' => '处理失败',
      'stale' => '提案已失效',
      _ => '',
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Align(
        alignment: Alignment.centerLeft,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: math.min(MediaQuery.sizeOf(context).width - 50, 486),
          ),
          child: Semantics(
            key: ValueKey('chat-message-${message['id']}'),
            selected: widget.highlighted ? true : null,
            child: Material(
              color: const Color(0xfff6f5fd),
              shape: RoundedRectangleBorder(
                borderRadius: const BorderRadius.only(
                  topLeft: Radius.circular(5),
                  topRight: Radius.circular(18),
                  bottomLeft: Radius.circular(18),
                  bottomRight: Radius.circular(18),
                ),
                side: widget.highlighted
                    ? const BorderSide(color: _blue, width: 2)
                    : const BorderSide(color: _line),
              ),
              child: InkWell(
                onLongPress: widget.onMenu,
                borderRadius: BorderRadius.circular(18),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 10, 12, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          const CircleAvatar(
                            radius: 13,
                            backgroundColor: _lilac,
                            child: Icon(
                              Icons.auto_awesome,
                              size: 16,
                              color: _blue,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  store.agentName,
                                  style: TextStyle(fontWeight: FontWeight.w700),
                                ),
                                if (card['requester_id'] != null)
                                  Text(
                                    '$requester 发起',
                                    style: const TextStyle(
                                      fontSize: 12,
                                      color: _faded,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          IconButton(
                            tooltip: 'AI 消息操作',
                            onPressed: widget.onMenu,
                            icon: const Icon(Icons.more_horiz, size: 18),
                          ),
                        ],
                      ),
                      if (text.isNotEmpty && proposed.isEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(
                            text,
                            style: const TextStyle(height: 1.45),
                          ),
                        ),
                      if (proposed.isNotEmpty &&
                          {'review', 'applied', 'declined'}.contains(status))
                        _ProposedChange(tool: tool, data: proposed),
                      if (statusText.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Text(
                            statusText,
                            style: const TextStyle(
                              color: _blue,
                              fontWeight: FontWeight.w600,
                              fontSize: 13,
                            ),
                          ),
                        ),
                      if (status == 'review') ...[
                        const SizedBox(height: 5),
                        Wrap(
                          spacing: 12,
                          runSpacing: 4,
                          children: [
                            for (final member in store.members)
                              Text(
                                '${_agentMemberName(store, member['id'])} · ${approved.contains(_str(member['id'])) ? '已同意' : '待确认'}',
                                style: const TextStyle(
                                  color: _faded,
                                  fontSize: 12,
                                ),
                              ),
                            if (store.members.length < 2)
                              const Text(
                                '等待伴侣加入',
                                style: TextStyle(color: _faded, fontSize: 12),
                              ),
                          ],
                        ),
                        if (!approved.contains(myId) && id.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 10),
                            child: Wrap(
                              spacing: 8,
                              runSpacing: 4,
                              children: [
                                FilledButton(
                                  key: ValueKey('agent-approve-$id'),
                                  onPressed: busy
                                      ? null
                                      : () => submit(
                                          () => store.reviewAgentTurn(
                                            id,
                                            true,
                                            revision,
                                          ),
                                        ),
                                  child: const Text('同意'),
                                ),
                                OutlinedButton(
                                  key: ValueKey('agent-decline-$id'),
                                  onPressed: busy
                                      ? null
                                      : () => submit(
                                          () => store.reviewAgentTurn(
                                            id,
                                            false,
                                            revision,
                                          ),
                                        ),
                                  child: const Text('不同意'),
                                ),
                              ],
                            ),
                          ),
                      ],
                      if (status == 'failed' &&
                          id.isNotEmpty &&
                          myId == _str(card['requester_id']))
                        TextButton.icon(
                          key: ValueKey('agent-retry-$id'),
                          onPressed: busy
                              ? null
                              : () => submit(() => store.retryAgentTurn(id)),
                          icon: const Icon(Icons.refresh, size: 17),
                          label: const Text('重试'),
                        ),
                      if (status == 'answered' && citations.isNotEmpty)
                        Wrap(
                          spacing: 6,
                          children: [
                            for (final source in citations)
                              ActionChip(
                                key: ValueKey(
                                  'agent-citation-${source['key']}',
                                ),
                                avatar: const Icon(
                                  Icons.link_rounded,
                                  size: 16,
                                ),
                                label: Text(_str(source['title'])),
                                onPressed: () {
                                  final kind = source['kind'];
                                  final target = _str(
                                    source['key'],
                                  ).split('/').last;
                                  if (kind == 'activity' &&
                                      _withId(store.activities, target) ==
                                          null) {
                                    _notify(context, '这份记录已移除');
                                    return;
                                  }
                                  _push<void>(
                                    context,
                                    kind == 'activity'
                                        ? _ActivityDetail(target)
                                        : _ContextPage(
                                            label: _str(source['title']),
                                            place: kind == 'place',
                                          ),
                                  );
                                },
                              ),
                          ],
                        ),
                      if (status == 'answered' && tool == 'clarify')
                        TextButton.icon(
                          onPressed: widget.onReply,
                          icon: const Icon(Icons.reply, size: 17),
                          label: Text('回复 ${store.agentName}'),
                        ),
                      if (status == 'applied' &&
                          npcChange &&
                          resultId.isNotEmpty)
                        TextButton.icon(
                          onPressed: () =>
                              _push<void>(context, _NpcDetail(id: resultId)),
                          icon: const Icon(Icons.open_in_new, size: 16),
                          label: const Text('查看 NPC'),
                        ),
                      if (status == 'applied' && result != null)
                        TextButton.icon(
                          onPressed: () => _push<void>(
                            context,
                            exhibit
                                ? _VenuePage('museum', initialItemId: resultId)
                                : _ActivityDetail(resultId),
                          ),
                          icon: const Icon(Icons.open_in_new, size: 16),
                          label: Text(
                            exhibit
                                ? '查看展品'
                                : tool == 'journal'
                                ? '查看手记'
                                : '查看约定',
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ProposedChange extends StatelessWidget {
  const _ProposedChange({required this.tool, required this.data});
  final String tool;
  final _Row data;

  @override
  Widget build(BuildContext context) {
    final before = data['before'] as Map? ?? const {};
    final parts = _rows(data['parts']);
    final isExhibit = tool == 'exhibit' || tool == 'edit_exhibit';
    final oldParts = _rows(before['parts']);
    final partChanges = isExhibit && before.isNotEmpty
        ? _componentChanges(oldParts, parts)
        : const <String>[];
    final fields = <String, String>{
      'title': '名称',
      'date': '日期',
      'time_note': '时间',
      'description': isExhibit ? '展签' : '正文',
    };
    String display(dynamic value) => _str(value).isEmpty ? '待定' : _str(value);
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(switch (tool) {
            'journal' => '写入手记',
            'new_plan' => '新建约定',
            'edit_plan' => '修改约定',
            'exhibit' => '陈列新展品',
            'edit_exhibit' => '修改展品',
            _ => '行动提案',
          }, style: const TextStyle(fontSize: 12, color: _faded)),
          const SizedBox(height: 4),
          if (_str(data['title']).isNotEmpty)
            Text(
              _str(data['title']),
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
            ),
          for (final field in fields.entries)
            if (before.isNotEmpty && before[field.key] != data[field.key])
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  '${field.value}　${display(before[field.key])} → ${display(data[field.key])}',
                ),
              )
            else if (before.isEmpty &&
                field.key != 'title' &&
                _str(data[field.key]).isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(_str(data[field.key])),
              ),
          if (parts.isNotEmpty)
            Semantics(
              image: true,
              label: '展品正面草图，共 ${parts.length} 个部件',
              child: SizedBox(
                width: double.infinity,
                height: 115,
                child: CustomPaint(painter: _ExhibitElevation(parts)),
              ),
            ),
          if (partChanges.isNotEmpty)
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: Text('查看 ${partChanges.length} 项模型改动'),
              children: [
                for (final change in partChanges)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text(change, style: const TextStyle(fontSize: 13)),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}

List<String> _componentChanges(List<_Row> before, List<_Row> after) {
  String part(_Row p) {
    final shape =
        const {'box': '方块', 'cylinder': '圆柱', 'sphere': '球体'}[p['shape']] ??
        '部件';
    return "$shape ${p['color']} · 尺寸 ${(p['size'] as List).join('×')} · 位置 ${(p['position'] as List).join(', ')}";
  }

  final old = before.map(part).toList(), added = after.map(part).toList();
  final removed = [
    for (final item in old)
      if (!added.remove(item)) item,
  ];
  return [
    for (final item in removed) '移除 · $item',
    for (final item in added) '增加 · $item',
  ];
}

// The signed plan uses the same centred primitives and Y-up axes as the saved GLB.
class _ExhibitElevation extends CustomPainter {
  const _ExhibitElevation(this.parts);
  final List<_Row> parts;

  @override
  void paint(Canvas canvas, Size size) {
    final shapes = <({Rect box, double z, String shape, Color color})>[];
    Rect? bounds;
    for (final part in parts) {
      final position = part['position'], dimensions = part['size'];
      if (position is! List ||
          position.length != 3 ||
          dimensions is! List ||
          dimensions.length != 3 ||
          ![...position, ...dimensions].every((v) => v is num && v.isFinite)) {
        continue;
      }
      final box = Rect.fromCenter(
        center: Offset(position[0].toDouble(), -position[1].toDouble()),
        width: dimensions[0].toDouble(),
        height: dimensions[1].toDouble(),
      );
      if (box.isEmpty) continue;
      final rgb = int.tryParse(
        _str(part['color']).replaceFirst('#', ''),
        radix: 16,
      );
      shapes.add((
        box: box,
        z: (position[2] as num).toDouble(),
        shape: _str(part['shape']),
        color: rgb == null ? _lilac : Color(0xff000000 | rgb),
      ));
      bounds = bounds?.expandToInclude(box) ?? box;
    }
    if (bounds == null) return;
    shapes.sort((a, b) => a.z.compareTo(b.z));
    final scale = math.min(
      (size.width - 32) / bounds.width,
      (size.height - 32) / bounds.height,
    );
    canvas.save();
    canvas.translate(size.width / 2, size.height / 2);
    canvas.scale(scale);
    canvas.translate(-bounds.center.dx, -bounds.center.dy);
    for (final part in shapes) {
      final paint = Paint();
      if (part.shape == 'sphere') {
        paint.shader = RadialGradient(
          center: const Alignment(-.35, -.4),
          colors: [
            Color.lerp(part.color, Colors.white, .33)!,
            part.color,
            Color.lerp(part.color, Colors.black, .18)!,
          ],
        ).createShader(part.box);
        canvas.drawOval(part.box, paint);
      } else if (part.shape == 'cylinder') {
        paint.shader = LinearGradient(
          colors: [
            Color.lerp(part.color, Colors.black, .14)!,
            Color.lerp(part.color, Colors.white, .25)!,
            part.color,
          ],
        ).createShader(part.box);
        canvas.drawRect(part.box, paint);
      } else {
        canvas.drawRect(part.box, paint..color = part.color);
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_ExhibitElevation old) => old.parts != parts;
}

class _AgentNameDialog extends StatefulWidget {
  const _AgentNameDialog(this.initialName);
  final String initialName;
  @override
  State<_AgentNameDialog> createState() => _AgentNameDialogState();
}

class _AgentNameDialogState extends State<_AgentNameDialog> {
  late final name = TextEditingController(text: widget.initialName);
  bool saving = false;
  String? error;

  @override
  void dispose() {
    name.dispose();
    super.dispose();
  }

  Future<void> save() async {
    if (saving) return;
    final value = name.text.trim();
    if (value.isEmpty ||
        value.runes.length > 24 ||
        RegExp(r'[@＠\x00-\x1f\x7f]').hasMatch(value)) {
      setState(() => error = '名字需要 1 至 24 个字符，可以使用中文和表情，请去掉 @ 和换行。');
      return;
    }
    setState(() {
      saving = true;
      error = null;
    });
    try {
      await _World.of(context).setAgentName(value);
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('给共同 AI 起名'),
    content: TextField(
      key: const ValueKey('agent-name-input'),
      controller: name,
      autofocus: true,
      enabled: !saving,
      textInputAction: TextInputAction.done,
      onSubmitted: (_) => save(),
      decoration: InputDecoration(
        labelText: '名字',
        helperText: '名字会同步给两个人。',
        errorText: error,
      ),
    ),
    actions: [
      TextButton(
        onPressed: saving ? null : () => Navigator.of(context).pop(),
        child: const Text('取消'),
      ),
      FilledButton(
        key: const ValueKey('agent-name-save'),
        onPressed: saving ? null : save,
        child: const Text('保存'),
      ),
    ],
  );
}
