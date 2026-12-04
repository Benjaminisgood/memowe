part of 'child_visit.dart';

class _VisitRoom extends StatefulWidget {
  const _VisitRoom({
    super.key,
    required this.visit,
    required this.changing,
    required this.post,
  });

  final Map<String, dynamic> visit;
  final String? changing;
  final Future<bool> Function(String action, Map<String, dynamic> body) post;

  @override
  State<_VisitRoom> createState() => _VisitRoomState();
}

class _VisitRoomState extends State<_VisitRoom> {
  final draft = TextEditingController();
  String? sendingId, sendingText;

  List<Map<String, dynamic>> get messages =>
      (widget.visit['messages'] as List).cast<Map<String, dynamic>>();

  @override
  void didUpdateWidget(_VisitRoom oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (sendingId != null &&
        widget.visit['replying'] != true &&
        messages.any(
          (line) => line['id'] == sendingId && line['speaker'] == 'me',
        )) {
      clearSent();
    }
  }

  @override
  void dispose() {
    draft.dispose();
    super.dispose();
  }

  void clearSent() {
    if (draft.text.trim() == sendingText) draft.clear();
    sendingText = null;
    sendingId = null;
  }

  Future<void> send() async {
    final text = draft.text.trim();
    if (text.isEmpty || widget.changing != null) return;
    if (sendingText != text) {
      sendingId = const Uuid().v4();
      sendingText = text;
    }
    final sent = await widget.post('message', {
      'visit_id': widget.visit['id'],
      'id': sendingId,
      'text': text,
    });
    if (mounted && sent) setState(clearSent);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final lines = messages;
    final replying =
        widget.changing == 'message' || widget.visit['replying'] == true;
    final busy = widget.changing != null || replying;
    return Column(
      children: [
        ListTile(
          leading: const CircleAvatar(child: Icon(Icons.toys_outlined)),
          title: const Text('三人聊天'),
          subtitle: const Text('你、对方和 AI 小孩'),
          trailing: TextButton(
            onPressed: widget.changing == null || widget.changing == 'message'
                ? () => widget.post('end', {'visit_id': widget.visit['id']})
                : null,
            child: const Text('结束来访'),
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: ListView.builder(
            reverse: true,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            itemCount: lines.length,
            itemBuilder: (context, index) {
              final line = lines[lines.length - 1 - index];
              final speaker = line['speaker'];
              final mine = speaker == 'me';
              final child = speaker == 'child';
              return Align(
                alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: MediaQuery.sizeOf(context).width * .78,
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 5),
                    child: Column(
                      crossAxisAlignment: mine
                          ? CrossAxisAlignment.end
                          : CrossAxisAlignment.start,
                      children: [
                        Text(
                          child
                              ? 'AI 小孩'
                              : mine
                              ? '我'
                              : '对方',
                          style: theme.textTheme.labelMedium,
                        ),
                        const SizedBox(height: 3),
                        DecoratedBox(
                          decoration: BoxDecoration(
                            color: mine
                                ? theme.colorScheme.primaryContainer
                                : child
                                ? theme.colorScheme.tertiaryContainer
                                : theme.colorScheme.surfaceContainerHighest,
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 13,
                              vertical: 9,
                            ),
                            child: Text(line['text'] as String),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        if (replying)
          const Align(
            alignment: Alignment.centerLeft,
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: 20),
              child: Text('小孩正在想怎么回……'),
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 6, 12, 8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: TextField(
                  controller: draft,
                  enabled: !busy,
                  maxLength: 600,
                  minLines: 1,
                  maxLines: 3,
                  decoration: const InputDecoration(
                    hintText: '在这次来访里说句话',
                    border: OutlineInputBorder(),
                    counterText: '',
                  ),
                  onChanged: (_) => setState(() {}),
                ),
              ),
              IconButton(
                tooltip: '发送到来访房间',
                icon: const Icon(Icons.send_outlined),
                onPressed: busy || draft.text.trim().isEmpty ? null : send,
              ),
            ],
          ),
        ),
      ],
    );
  }
}
