part of 'app.dart';

class _ChatDraft extends ChangeNotifier {
  final text = TextEditingController();
  _Row? replying, editing;
  TextEditingValue? beforeEdit;
  String? attachment;
  bool sending = false;
  bool _disposed = false;

  void change(VoidCallback update) {
    if (_disposed) return;
    update();
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    text.dispose();
    super.dispose();
  }
}

class _Chat extends StatefulWidget {
  const _Chat({super.key, required this.foreground, this.initialMessage});
  final bool foreground;
  final String? initialMessage;
  @override
  State<_Chat> createState() => _ChatState();
}

class _ChatState extends State<_Chat> {
  late final _ChatDraft composer;
  TextEditingController get draft => composer.text;
  final focus = FocusNode();
  final scroll = ScrollController(keepScrollOffset: false);
  late String? anchorId = widget.initialMessage;
  Key threadKey = UniqueKey();
  bool get sending => composer.sending;
  _Row? get replying => composer.replying;
  _Row? get editing => composer.editing;
  String? get attachment => composer.attachment;

  @override
  void initState() {
    super.initState();
    composer = context.findAncestorStateOfType<_SearchSessionState>()!.composer;
  }

  @override
  void dispose() {
    focus.dispose();
    scroll.dispose();
    super.dispose();
  }

  Future<void> search() async {
    focus.unfocus();
    final id = await _push<String>(
      context,
      const _ChatSearch(returnToConversation: true),
    );
    if (!mounted || id == null) return;
    final message = _withId(_World.of(context).messages, id);
    if (message == null || message['withdrawn'] == true) {
      _notify(context, '这条消息已撤回或无法查看。');
      return;
    }
    setState(() {
      anchorId = id;
      threadKey = UniqueKey();
    });
  }

  Future<void> send() async {
    final store = _World.of(context), text = draft.text.trim();
    if (sending) return;
    final original = editing;
    if (original != null) {
      if (text.isEmpty) {
        _notify(context, '编辑后的消息需要文字');
        return;
      }
      composer.change(() => composer.sending = true);
      await _action(context, () async {
        if (text != original['text']) {
          await store.editChatMessage(
            _str(original['id']),
            text,
            original['edit_version'] as int? ?? 0,
          );
        }
        finishEdit();
      });
      composer.change(() => composer.sending = false);
      return;
    }
    if (text.isEmpty && attachment == null) return;
    composer.change(() => composer.sending = true);
    await _action(context, () async {
      final replyId = replying?['id']?.toString();
      await store.send(text, assetId: attachment, replyId: replyId);
      composer.change(() {
        draft.clear();
        composer.replying = null;
        composer.attachment = null;
      });
      if (mounted) setState(() => anchorId = null);
    });
    composer.change(() => composer.sending = false);
  }

  Future<void> addAttachment() async {
    final kind = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (sheet) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.image_outlined),
              title: const Text('照片'),
              onTap: () => Navigator.pop(sheet, 'photo'),
            ),
            ListTile(
              leading: const Icon(Icons.attach_file_rounded),
              title: const Text('文件'),
              onTap: () => Navigator.pop(sheet, 'file'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || kind == null || sending || editing != null) return;
    final store = _World.of(context);
    composer.change(() => composer.sending = true);
    await _action(context, () async {
      final result = await store.pickAsset(kind, context: context);
      if (result == null) return;
      if (!mounted) {
        if (kind == 'file') await store.discardChatFile(result);
        return;
      }
      final previous = attachment;
      composer.change(() => composer.attachment = result);
      if (previous != null && previous != result) {
        await store.discardChatFile(previous);
      }
    });
    composer.change(() => composer.sending = false);
  }

  void clearAttachmentAndReply() {
    final store = _World.of(context);
    final previous = attachment;
    composer.change(() {
      composer.replying = null;
      composer.attachment = null;
    });
    if (previous != null) {
      unawaited(_action(context, () => store.discardChatFile(previous)));
    }
  }

  Future<void> chooseSticker() async {
    final store = _World.of(context);
    final sticker = await _chooseChatSticker(context);
    if (!mounted || sticker?.stickerId == null) return;
    composer.change(() => composer.sending = true);
    await _action(context, () async {
      await store.send(
        '',
        stickerId: sticker!.stickerId,
        replyId: replying?['id']?.toString(),
      );
      composer.change(() => composer.replying = null);
      if (mounted) setState(() => anchorId = null);
    });
    composer.change(() => composer.sending = false);
  }

  void beginEdit(_Row message) {
    composer.beforeEdit ??= draft.value;
    final text = _str(message['text']);
    draft.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    composer.change(() => composer.editing = Map<String, dynamic>.of(message));
    focus.requestFocus();
  }

  void finishEdit() {
    composer.change(() {
      draft.value = composer.beforeEdit ?? TextEditingValue.empty;
      composer.editing = null;
      composer.beforeEdit = null;
    });
  }

  void replyTo(_Row message) {
    if (editing != null) {
      _notify(context, '请先保存或取消这次编辑');
      return;
    }
    final name = _World.of(context).agentName;
    if (message['role'] == 'assistant' && !_addressesAgent(draft.text, name)) {
      final text = '@$name ${draft.text}';
      draft.value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      );
    }
    composer.change(() => composer.replying = message);
    focus.requestFocus();
  }

  Future<void> messageMenu(_Row message) async {
    if (editing != null) {
      _notify(context, '请先保存或取消这次编辑');
      return;
    }
    final store = _World.of(context);
    final source = _canSelectForChatPlugin(message)
        ? _str(message['id'])
        : null;
    final result = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            ListTile(
              leading: const Icon(Icons.reply_rounded),
              title: const Text('回应这条消息'),
              onTap: () => Navigator.pop(ctx, 'reply'),
            ),
            if (message['role'] != 'assistant')
              ListTile(
                leading: const Icon(Icons.add_reaction_outlined),
                title: const Text('贴表情回应'),
                onTap: () => Navigator.pop(ctx, 'reaction'),
              ),
            if (message['role'] != 'assistant')
              ListTile(
                leading: const Icon(Icons.event_available_outlined),
                title: const Text('从这里建约定'),
                onTap: () => Navigator.pop(ctx, 'activity'),
              ),
            if (_includePlay && source != null)
              ...[ChatPlugin.wishes, ChatPlugin.guess]
                  .where(store.listensToChatPlugin)
                  .map(
                    (plugin) => ListTile(
                      leading: Icon(plugin.icon),
                      title: Text(
                        plugin == ChatPlugin.guess ? '拿这句出题' : '收进愿望罐',
                      ),
                      onTap: () => Navigator.pop(ctx, 'play-${plugin.name}'),
                    ),
                  ),
            if (_str(message['text']).isNotEmpty)
              ListTile(
                leading: const Icon(Icons.copy_rounded),
                title: const Text('复制文字'),
                onTap: () => Navigator.pop(ctx, 'copy'),
              ),
            if (message['can_edit_text'] == true &&
                message['author_id'] == store.me['id'] &&
                message['pending'] != true)
              ListTile(
                leading: const Icon(Icons.edit_outlined),
                title: const Text('编辑消息'),
                onTap: () => Navigator.pop(ctx, 'edit'),
              ),
            if (message['author_id'] == store.me['id'])
              ListTile(
                leading: const Icon(Icons.undo_rounded),
                title: const Text('撤回我的消息'),
                onTap: () => Navigator.pop(ctx, 'retract'),
              ),
          ],
        ),
      ),
    );
    if (!mounted) return;
    if (result != null && result.startsWith('play-')) {
      _PlayScope.of(context).open(result.substring(5), source);
      return;
    }
    switch (result) {
      case 'reply':
        replyTo(message);
      case 'reaction':
        await _editMessageReaction(context, message);
      case 'activity':
        _editActivity(context, source: message);
      case 'copy':
        await Clipboard.setData(ClipboardData(text: _str(message['text'])));
        if (mounted) _notify(context, '文字已复制');
      case 'edit':
        final latest = _withId(store.messages, message['id']);
        if (latest?['can_edit_text'] == true && latest?['withdrawn'] != true) {
          beginEdit(latest!);
        } else {
          _notify(context, '这条消息已无法编辑');
        }
      case 'retract':
        if (await _confirm(context, '撤回这条消息？', '聊天将移除这条消息。') && mounted) {
          await _action(
            context,
            () => store.retractMessage(_str(message['id'])),
          );
        }
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: composer,
    builder: (context, _) => conversation(context),
  );

  Widget conversation(BuildContext context) {
    final store = _World.of(context);
    final selectedFile = attachment == null
        ? null
        : store.chatFile(attachment!);
    final messages = [...store.messages]..sort(newestChatFirst);
    final messagesById = {for (final m in messages) m['id']: m};
    final currentEdit = messagesById[editing?['id']];
    final canContinueEdit =
        currentEdit?['can_edit_text'] == true &&
        currentEdit?['withdrawn'] != true;
    final editChanged =
        editing != null &&
        (!canContinueEdit ||
            currentEdit?['edit_version'] != editing?['edit_version']);
    final stickersById = {for (final s in store.stickers) _str(s['id']): s};
    final anchor = anchorId == null
        ? -1
        : messages.indexWhere((m) => m['id'] == anchorId);
    Widget messageAt(BuildContext context, int i) {
      final m = messages[i];
      final prev = i + 1 < messages.length ? messages[i + 1] : null;
      final date = DateTime.tryParse(_str(m['created_at']))?.toLocal();
      final prevDate = DateTime.tryParse(_str(prev?['created_at']))?.toLocal();
      return Column(
        children: [
          if (date != null &&
              (prevDate == null || _ymd(date) != _ymd(prevDate)))
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: _Tag(_dateLabel(_ymd(date)), const Color(0xFFEFEAE1)),
            ),
          _Message(
            m,
            reply: messagesById[m['reply_id']],
            stickers: stickersById,
            highlighted: i == anchor,
            onMenu: () => messageMenu(m),
            onReply: () => replyTo(m),
          ),
        ],
      );
    }

    final other = store.members
        .where((m) => m['id'] != store.me['id'])
        .firstOrNull;
    return Column(
      children: [
        if (store.invite?.isNotEmpty == true)
          const Padding(
            padding: EdgeInsets.fromLTRB(15, 0, 15, 8),
            child: _InviteCard(),
          ),
        const Divider(height: 1),
        if (widget.foreground) ..._foregroundPluginSlots(context, store),
        Expanded(
          child: _playSurface(
            widget.foreground,
            messages.isEmpty
                ? LayoutBuilder(
                    builder: (context, size) => ListView(
                      padding: const EdgeInsets.all(18),
                      children: [
                        _SceneCard(
                          title: '星球邮局',
                          subtitle: '你们说过的话，在这里相遇。',
                          compact: true,
                          residents: store.members,
                        ),
                        const SizedBox(height: 14),
                        _Empty(
                          '写下第一条消息',
                          other == null
                              ? '可以先给对方留句话，加入后就能看到。'
                              : '写句问候，或点笑脸发一张你们的表情。',
                          Icons.chat_bubble_outline_rounded,
                        ),
                      ],
                    ),
                  )
                : RefreshIndicator(
                    onRefresh: () => _action(context, store.refresh),
                    child: anchor < 0
                        ? ListView.builder(
                            controller: scroll,
                            physics: const AlwaysScrollableScrollPhysics(),
                            reverse: true,
                            padding: const EdgeInsets.fromLTRB(13, 12, 13, 14),
                            itemCount: messages.length,
                            itemBuilder: messageAt,
                          )
                        : Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 13),
                            child: CustomScrollView(
                              key: threadKey,
                              controller: scroll,
                              physics: const AlwaysScrollableScrollPhysics(),
                              // The hit is the origin. Neither side needs the
                              // heights of intervening chat bubbles to open it.
                              anchor: .34,
                              center: const ValueKey('chat-history-center'),
                              slivers: [
                                SliverList.builder(
                                  itemCount: messages.length - anchor - 1,
                                  itemBuilder: (ctx, i) =>
                                      messageAt(ctx, anchor + 1 + i),
                                ),
                                SliverList.builder(
                                  key: const ValueKey('chat-history-center'),
                                  itemCount: anchor + 1,
                                  itemBuilder: (ctx, i) =>
                                      messageAt(ctx, anchor - i),
                                ),
                              ],
                            ),
                          ),
                  ),
          ),
        ),
        if (anchor >= 0)
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              key: const ValueKey('chat-search-latest'),
              onPressed: () => setState(() => anchorId = null),
              icon: const Icon(Icons.arrow_downward_rounded, size: 17),
              label: const Text('回到最新'),
            ),
          ),
        if (editing != null)
          Container(
            color: const Color(0xFFECEAF4),
            child: ListTile(
              dense: true,
              leading: const Icon(Icons.edit_outlined),
              title: Text(
                !editChanged
                    ? '正在编辑原消息'
                    : canContinueEdit
                    ? '这条消息已在别处改过'
                    : '这条消息已无法编辑',
              ),
              subtitle: editChanged && canContinueEdit
                  ? Text(
                      _str(currentEdit?['text']),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    )
                  : null,
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (editChanged && canContinueEdit)
                    TextButton(
                      onPressed: sending ? null : () => beginEdit(currentEdit!),
                      child: const Text('载入新版'),
                    ),
                  IconButton(
                    tooltip: '取消编辑',
                    onPressed: sending ? null : finishEdit,
                    icon: const Icon(Icons.close, size: 18),
                  ),
                ],
              ),
            ),
          )
        else if (replying != null || attachment != null)
          Container(
            color: const Color(0xFFECEAF4),
            child: ListTile(
              dense: true,
              leading: Icon(
                attachment != null ? Icons.attachment : Icons.reply,
              ),
              title: Text(
                [
                  if (replying != null)
                    '回应 ${_chatAuthorName(store, replying!)}',
                  if (attachment != null)
                    _str(selectedFile?['name'] ?? '已附加文件'),
                ].join(' · '),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: IconButton(
                tooltip: '取消引用和附件',
                onPressed: sending ? null : clearAttachmentAndReply,
                icon: const Icon(Icons.close, size: 18),
              ),
            ),
          ),
        _MentionSuggestion(draft: draft, focus: focus),
        Padding(
          padding: const EdgeInsets.fromLTRB(5, 6, 12, 8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              IconButton(
                key: const ValueKey('chat-attachment-entry'),
                tooltip: '添加附件',
                onPressed: sending || editing != null ? null : addAttachment,
                icon: const Icon(
                  Icons.add_circle_outline_rounded,
                  size: 28,
                  color: _blue,
                ),
              ),
              IconButton(
                tooltip: '双人表情',
                onPressed: sending || editing != null ? null : chooseSticker,
                icon: const Icon(
                  Icons.sentiment_satisfied_alt_outlined,
                  size: 28,
                  color: _blue,
                ),
              ),
              Expanded(
                child: TextField(
                  key: const ValueKey('chat-composer'),
                  controller: draft,
                  focusNode: focus,
                  minLines: 1,
                  maxLines: 4,
                  maxLength: 4000,
                  enabled: !sending,
                  decoration: InputDecoration(
                    hintText: '给对方留言，或 @${store.agentName}',
                    hintMaxLines: 1,
                    counterText: '',
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              IconButton.filled(
                key: const ValueKey('chat-composer-submit'),
                tooltip: editing == null ? '发送' : '保存编辑',
                onPressed: sending || editChanged ? null : send,
                icon: sending
                    ? const SizedBox.square(
                        dimension: 17,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Icon(
                        editing == null
                            ? Icons.arrow_upward_rounded
                            : Icons.check_rounded,
                      ),
                style: IconButton.styleFrom(
                  backgroundColor: _blue,
                  foregroundColor: Colors.white,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _Message extends StatelessWidget {
  const _Message(
    this.message, {
    required this.reply,
    required this.stickers,
    required this.highlighted,
    required this.onMenu,
    required this.onReply,
  });
  final _Row message;
  final _Row? reply;
  final Map<String, _Row> stickers;
  final bool highlighted;
  final VoidCallback onMenu, onReply;

  String _quote(MemoweStore store, _Row original) {
    final text = _str(original['text']);
    final stickerId = original['sticker_id'];
    final String summary;
    if (text.isNotEmpty) {
      summary = text;
    } else if (original['file'] is Map) {
      summary = _str(original['file']['name']);
    } else if (original['npc_media'] is Map) {
      summary = _str(original['npc_media']['name']);
    } else if (stickerId != null) {
      summary = stickers[stickerId]?['caption'] ?? '表情';
    } else if (original['place_invite_id'] != null) {
      summary = '来我这里 · 地标邀请';
    } else if (original['exhibit_id'] != null) {
      summary = '纪念馆展品';
    } else if (original['memory_source_key'] != null) {
      summary = _str(original['memory_source_title']).isEmpty
          ? '回忆来源'
          : _str(original['memory_source_title']);
    } else {
      summary = original['activity_id'] != null ? '活动卡' : '附件';
    }
    return '↳ ${_chatAuthorName(store, original)} · $summary';
  }

  @override
  Widget build(BuildContext context) {
    final store = _World.of(context);
    final own = message['author_id'] == store.me['id'];
    if (message['withdrawn'] == true) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Text(
          message['role'] == 'assistant'
              ? '这条 AI 回复已收起'
              : own
              ? '你撤回了一条消息'
              : '对方撤回了一条消息',
          style: const TextStyle(fontSize: 12, color: _faded),
        ),
      );
    }
    if (message['role'] == 'assistant') {
      return _AgentChatCard(
        key: ValueKey(message['id']),
        message: message,
        highlighted: highlighted,
        onMenu: onMenu,
        onReply: onReply,
      );
    }
    final member =
        _withId(store.members, message['author_id']) ??
        {'id': message['author_id'], 'name': '成员'};
    final activity = _withId(store.activities, message['activity_id']);
    final inviteId = message['place_invite_id'];
    final invitedPlace = inviteId == null
        ? null
        : _withId(store.mapLocations, inviteId);
    final exhibitId = message['exhibit_id'];
    final sourceKey = _str(message['memory_source_key']);
    final sourceTitle = _str(message['memory_source_title']);
    final exhibit = exhibitId == null
        ? null
        : _withId(store.venueExhibits, exhibitId);
    final original = reply;
    final sticker = stickers[message['sticker_id']];
    final text = _str(message['text']), asset = _str(message['asset_id']);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        mainAxisAlignment: own
            ? MainAxisAlignment.end
            : MainAxisAlignment.start,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!own) ...[
            _Avatar(member: member, radius: 16),
            const SizedBox(width: 6),
          ],
          Flexible(
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: math.min(MediaQuery.sizeOf(context).width * .73, 440),
              ),
              child: Semantics(
                key: ValueKey('chat-message-${message['id']}'),
                selected: highlighted ? true : null,
                label: '${_chatAuthorName(store, message)}的消息',
                onLongPress: onMenu,
                child: GestureDetector(
                  onLongPress: onMenu,
                  child: Material(
                    color: own ? _lilac : Colors.white,
                    shape: RoundedRectangleBorder(
                      side: highlighted
                          ? const BorderSide(color: _blue, width: 2)
                          : const BorderSide(color: _line),
                      borderRadius: BorderRadius.only(
                        topLeft: Radius.circular(own ? 18 : 4),
                        topRight: Radius.circular(own ? 4 : 18),
                        bottomLeft: const Radius.circular(18),
                        bottomRight: const Radius.circular(18),
                      ),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(12, 8, 8, 6),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (message['activity_withdrawn'] == true)
                            const Text(
                              '原活动已撤回',
                              style: TextStyle(color: _faded),
                            ),
                          if (original != null && original['withdrawn'] != true)
                            Text(
                              _quote(store, original),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 12,
                                color: _faded,
                              ),
                            ),
                          if (message['edited_at'] != null)
                            const Text(
                              '已编辑',
                              style: TextStyle(fontSize: 11, color: _faded),
                            ),
                          if (message['pending'] == true)
                            const Text(
                              '待同步',
                              style: TextStyle(fontSize: 11, color: _blue),
                            ),
                          if (message['memory_card'] != null)
                            _ChatMemoryCardTile(message)
                          else if (text.isNotEmpty)
                            Text(
                              text,
                              style: const TextStyle(fontSize: 15, height: 1.5),
                            ),
                          if (sourceKey.isNotEmpty)
                            TextButton.icon(
                              onPressed: sourceTitle.isEmpty
                                  ? null
                                  : () => _push(
                                      context,
                                      _ContextPage(
                                        label: sourceTitle,
                                        place: sourceKey.startsWith('place/'),
                                      ),
                                    ),
                              icon: Icon(
                                sourceKey.startsWith('place/')
                                    ? Icons.place_outlined
                                    : Icons.person_outline,
                              ),
                              label: Text(
                                sourceTitle.isNotEmpty
                                    ? sourceTitle
                                    : (message['pending'] == true
                                          ? '回忆来源'
                                          : '来源已移除'),
                              ),
                            ),
                          if (sticker != null)
                            _ChatStickerArt(sticker)
                          else if (message['sticker_id'] != null)
                            const Text(
                              '表情暂不可用',
                              style: TextStyle(color: _faded),
                            ),
                          if (message['npc_media']?['kind'] == 'model')
                            TextButton.icon(
                              onPressed: message['pending'] == true
                                  ? null
                                  : () => _openNpcMedia(
                                      context,
                                      Map<String, dynamic>.from(
                                        message['npc_media'],
                                      ),
                                    ),
                              icon: const Icon(Icons.view_in_ar_outlined),
                              label: Text(_str(message['npc_media']['name'])),
                            ),
                          if (asset.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: message['file'] is Map
                                  ? _ChatFile(
                                      asset,
                                      Map<String, dynamic>.from(
                                        message['file'],
                                      ),
                                    )
                                  : _Asset(asset, small: true),
                            ),
                          if (inviteId != null)
                            TextButton.icon(
                              key: ValueKey(
                                'chat-place-invite-${message['id']}',
                              ),
                              onPressed: invitedPlace?['unlocked'] == true
                                  ? () =>
                                        _enterPlaceWorld(context, invitedPlace!)
                                  : null,
                              icon: const Icon(Icons.meeting_room_outlined),
                              label: Text(
                                invitedPlace?['unlocked'] == true
                                    ? "来我这里 · ${invitedPlace!['name']}"
                                    : '这个共同地标已移除',
                              ),
                            ),
                          if (exhibit != null)
                            TextButton.icon(
                              onPressed: () => _push(
                                context,
                                _VenuePage(
                                  'museum',
                                  initialItemId: _str(exhibitId),
                                ),
                              ),
                              icon: const Icon(Icons.view_in_ar_outlined),
                              label: Text(_str(exhibit['title'])),
                            )
                          else if (exhibitId != null)
                            const Text(
                              '展品已撤下',
                              style: TextStyle(color: _faded),
                            ),
                          if (activity != null)
                            Padding(
                              padding: const EdgeInsets.only(top: 5),
                              child: InkWell(
                                onTap: () => _push(
                                  context,
                                  _ActivityDetail(_str(activity['id'])),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(
                                      Icons.event_note_rounded,
                                      color: _blue,
                                      size: 20,
                                    ),
                                    const SizedBox(width: 5),
                                    Flexible(
                                      child: Text(
                                        [
                                          _str(activity['title']),
                                          _status(activity['status']),
                                          if (activity['status'] == 'planned' &&
                                              activity['date'] != null)
                                            _dateLabel(activity['date']),
                                          if (activity['status'] == 'planned' &&
                                              _str(
                                                activity['time_note'],
                                              ).isNotEmpty)
                                            _str(activity['time_note']),
                                        ].join(' · '),
                                        style: const TextStyle(
                                          color: _blue,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                    const Icon(Icons.chevron_right, size: 16),
                                  ],
                                ),
                              ),
                            ),
                          if (_rows(message['reactions']).isNotEmpty)
                            _MessageReactions(
                              message: message,
                              stickers: stickers,
                            ),
                          Align(
                            alignment: Alignment.centerRight,
                            widthFactor: 1,
                            child: InkWell(
                              onTap: onMenu,
                              borderRadius: BorderRadius.circular(10),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 5,
                                  vertical: 2,
                                ),
                                child: Semantics(
                                  label: '消息操作',
                                  child: const Icon(
                                    Icons.more_horiz,
                                    size: 17,
                                    color: _faded,
                                  ),
                                ),
                              ),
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
          if (own) ...[
            const SizedBox(width: 6),
            _Avatar(member: member, radius: 16),
          ],
        ],
      ),
    );
  }
}

class _ChatFile extends StatefulWidget {
  const _ChatFile(this.id, this.metadata);
  final String id;
  final _Row metadata;

  @override
  State<_ChatFile> createState() => _ChatFileState();
}

class _ChatFileState extends State<_ChatFile> {
  bool busy = false;

  Future<void> access({bool save = false}) async {
    if (busy) return;
    final store = _World.of(context);
    setState(() => busy = true);
    await _action(
      context,
      () => save
          ? store.saveChatFile(widget.id, metadata: widget.metadata)
          : store.openChatFile(widget.id, metadata: widget.metadata),
    );
    if (mounted) setState(() => busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final bytes = widget.metadata['size'] as int? ?? 0;
    final size = bytes < 1024
        ? '$bytes B'
        : bytes < 1024 * 1024
        ? '${(bytes / 1024).toStringAsFixed(1)} KiB'
        : '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MiB';
    return ListTile(
      key: ValueKey('chat-file-${widget.id}'),
      contentPadding: EdgeInsets.zero,
      leading: const Icon(Icons.insert_drive_file_outlined, color: _blue),
      title: Text(
        _str(widget.metadata['name']),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(size),
      onTap: busy ? null : () => access(),
      trailing: busy
          ? const SizedBox.square(
              dimension: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : IconButton(
              tooltip: '保存文件',
              icon: const Icon(Icons.file_download_outlined),
              onPressed: () => access(save: true),
            ),
    );
  }
}

class _Asset extends StatelessWidget {
  const _Asset(this.id, {this.small = false});
  final String id;
  final bool small;
  @override
  Widget build(BuildContext context) {
    final store = _World.of(context);
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: () =>
            _action(context, () => store.openAsset(id, context: context)),
        child: Image.network(
          store.assetUrl(id).toString(),
          headers: store.authHeaders,
          fit: BoxFit.cover,
          height: small ? 105 : 160,
          width: small ? 175 : double.infinity,
          semanticLabel: '打开完整附件',
          errorBuilder: (_, _, _) => Container(
            color: const Color(0xFFF2EEE7),
            padding: const EdgeInsets.all(12),
            child: const Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.insert_drive_file_outlined),
                SizedBox(width: 6),
                Flexible(child: Text('查看原始文件')),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

Future<bool> _confirm(BuildContext context, String title, String body) async =>
    await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('确认'),
          ),
        ],
      ),
    ) ??
    false;
