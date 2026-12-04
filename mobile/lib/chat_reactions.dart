part of 'app.dart';

Future<void> _editMessageReaction(BuildContext context, _Row message) async {
  final store = _World.of(context);
  final mine = _rows(
    message['reactions'],
  ).where((r) => r['author_id'] == store.me['id']).firstOrNull;
  final choice = await _chooseChatSticker(
    context,
    reaction: true,
    currentStickerId: mine?['sticker_id'] as String?,
  );
  if (choice == null || !context.mounted) return;
  final current = _withId(store.messages, message['id']);
  if (current == null || current['withdrawn'] == true) {
    _notify(context, '这条消息已撤回');
    return;
  }
  await _action(
    context,
    () => store.setMessageReaction(_str(message['id']), choice.stickerId),
  );
}

class _MessageReactions extends StatelessWidget {
  const _MessageReactions({required this.message, required this.stickers});
  final _Row message;
  final Map<String, _Row> stickers;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 5),
      child: Wrap(
        spacing: 4,
        runSpacing: 4,
        children: [
          for (final reaction in _rows(message['reactions']))
            if (stickers[reaction['sticker_id']] case final sticker?)
              _ReactionChip(
                reaction: reaction,
                sticker: sticker,
                onChange: () => _editMessageReaction(context, message),
              ),
        ],
      ),
    );
  }
}

class _ReactionChip extends StatelessWidget {
  const _ReactionChip({
    required this.reaction,
    required this.sticker,
    required this.onChange,
  });

  final _Row reaction, sticker;
  final VoidCallback onChange;

  @override
  Widget build(BuildContext context) {
    final store = _World.of(context);
    final own = reaction['author_id'] == store.me['id'];
    final name = own ? '我' : _name(store, reaction['author_id']);
    final caption = _str(sticker['caption']);
    final style = _stickerStyles[sticker['style']] ?? _stickerStyles['hug']!;
    final border = BorderRadius.circular(14);
    final pending = reaction['pending'] == true;
    return Material(
      color: style.$3,
      borderRadius: border,
      child: InkWell(
        borderRadius: border,
        onTap: own ? onChange : null,
        child: Semantics(
          label:
              '$name 贴了$caption${pending ? '，待同步' : ''}${own ? '，点按更换或收回' : ''}',
          excludeSemantics: true,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(4, 3, 8, 3),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox.square(
                  dimension: 30,
                  child: FittedBox(child: _ChatStickerArt(sticker)),
                ),
                const SizedBox(width: 3),
                Flexible(
                  child: Text(
                    '$name · $caption',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: style.$4,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (pending) const Icon(Icons.schedule, size: 12),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
