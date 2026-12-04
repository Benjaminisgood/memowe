part of 'app.dart';

// Keep a single composer for the signed-in pair, including when a search
// opens a conversation above an editor or a landmark.
class _SearchSession extends StatefulWidget {
  const _SearchSession({super.key, required this.child});
  final Widget child;

  @override
  State<_SearchSession> createState() => _SearchSessionState();
}

class _SearchSessionState extends State<_SearchSession> {
  final composer = _ChatDraft();

  @override
  void dispose() {
    composer.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AppSearchScope(
    onSearch: (origin) => _push<String>(origin, const _ChatSearch()),
    child: widget.child,
  );
}

class _ConversationAtMessage extends StatefulWidget {
  const _ConversationAtMessage(this.id);
  final String id;

  @override
  State<_ConversationAtMessage> createState() => _ConversationAtMessageState();
}

class _ConversationAtMessageState extends State<_ConversationAtMessage> {
  final chat = GlobalKey<_ChatState>();

  @override
  Widget build(BuildContext context) => AppSearchScope(
    onSearch: (_) => chat.currentState?.search(),
    child: Scaffold(
      appBar: AppBar(
        title: const Text('聊天'),
        actions: [const AppSearchButton(), _SettingsButton(chat)],
      ),
      body: SafeArea(
        top: false,
        child: _PlayScopeHost(
          child: _Chat(key: chat, foreground: true, initialMessage: widget.id),
        ),
      ),
    ),
  );
}

enum _SearchScope {
  all('全部'),
  messages('聊天记录'),
  memories('共同回忆');

  const _SearchScope(this.label);
  final String label;
}

class _ChatSearch extends StatefulWidget {
  const _ChatSearch({this.returnToConversation = false});
  final bool returnToConversation;

  @override
  State<_ChatSearch> createState() => _ChatSearchState();
}

class _ChatSearchState extends State<_ChatSearch> {
  final input = TextEditingController();
  final list = ScrollController();
  _SearchScope scope = _SearchScope.all;
  String query = '';
  String? version;
  List<_Row> messages = [];
  List<_Row>? sources;
  bool lookupFailed = false, loading = false;
  Timer? debounce;
  int generation = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final store = _World.of(context);
    if (query.isNotEmpty) messages = store.searchChatMessages(query);
    if (store.snapshotVersion == version) return;
    version = store.snapshotVersion;
    if (query.isNotEmpty) scheduleMemories(store);
  }

  @override
  void dispose() {
    debounce?.cancel();
    list.dispose();
    input.dispose();
    super.dispose();
  }

  void scrollToTop() {
    if (list.hasClients) list.jumpTo(list.position.minScrollExtent);
  }

  void edit(String value) {
    final next = value.trim();
    if (query == next) return;
    final store = _World.of(context);
    scrollToTop();
    setState(() {
      query = next;
      messages = next.isEmpty ? [] : store.searchChatMessages(next);
      scheduleMemories(store, delay: const Duration(milliseconds: 350));
    });
  }

  void submit() {
    FocusScope.of(context).unfocus();
    if (scope == _SearchScope.messages || query.isEmpty) return;
    if (debounce?.isActive == true || lookupFailed) {
      final store = _World.of(context);
      setState(() => scheduleMemories(store));
    }
  }

  void changeScope(_SearchScope next) {
    if (scope == next) return;
    FocusScope.of(context).unfocus();
    final store = _World.of(context);
    scrollToTop();
    setState(() {
      scope = next;
      if (next == _SearchScope.messages) {
        debounce?.cancel();
        generation++;
        loading = false;
      } else if (sources == null && !loading) {
        scheduleMemories(store);
      }
    });
  }

  // Discard replies to an older query or snapshot.
  void scheduleMemories(MemoweStore store, {Duration delay = Duration.zero}) {
    debounce?.cancel();
    final request = ++generation;
    sources = null;
    lookupFailed = false;
    loading = query.isNotEmpty && scope != _SearchScope.messages;
    if (!loading) return;
    final question = query;
    debounce = Timer(delay, () async {
      try {
        final result = await store.searchMemories(question);
        if (!mounted || request != generation) return;
        setState(() {
          sources = result;
          loading = false;
        });
      } catch (_) {
        if (mounted && request == generation) {
          setState(() {
            lookupFailed = true;
            loading = false;
          });
        }
      }
    });
  }

  Future<void> openSource(_Row row, {bool plan = false}) async {
    final kind = _str(row['kind']), name = _str(row['title']);
    if (kind == 'activity') {
      final id = _str(row['key']).split('/').last;
      if (!plan) {
        await _push<void>(context, _ActivityDetail(id));
        return;
      }
      final store = _World.of(context);
      final activity = _withId(store.activities, id);
      if (activity == null) {
        _notify(context, '这条记录已无法查看，请重新查找');
        return;
      }
      await _editActivity(context, parent: activity);
      return;
    }
    final place = kind == 'place';
    if (plan) {
      await _editActivity(
        context,
        place: place ? name : null,
        person: place ? null : {'name': name},
      );
    } else {
      await _push<void>(context, _ContextPage(label: name, place: place));
    }
  }

  Widget messageTile(MemoweStore store, _Row message) {
    final id = _str(message['id']);
    final date = DateTime.tryParse(_str(message['created_at']))?.toLocal();
    final metadata = [
      _chatAuthorName(store, message),
      if (date != null)
        '${_dateLabel(_ymd(date))} ${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}',
    ].join(' · ');
    return ListTile(
      key: ValueKey('search-message-$id'),
      contentPadding: EdgeInsets.zero,
      title: _SearchMessageExcerpt(_str(message['text']), query),
      subtitle: Text(metadata),
      trailing: const Icon(Icons.chevron_right, size: 18),
      onTap: () {
        final current = _withId(store.messages, id);
        if (current == null || current['withdrawn'] == true) {
          _notify(context, '这条消息已撤回或无法查看');
          return;
        }
        if (widget.returnToConversation) {
          Navigator.of(context).pop(id);
        } else {
          _push<void>(context, _ConversationAtMessage(id));
        }
      },
    );
  }

  Widget sourceCard(_Row row) => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: _Panel(
      onTap: () => openSource(row),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            _str(row['title']),
            style: Theme.of(context).textTheme.titleMedium,
          ),
          Text(switch (row['kind']) {
            'person' => '人物卡',
            'place' => '地点足迹',
            _ => '记恋',
          }, style: const TextStyle(color: _faded)),
          const SizedBox(height: 6),
          Text(_str(row['excerpt'])),
          Wrap(
            spacing: 8,
            children: [
              TextButton(
                onPressed: () => openSource(row, plan: true),
                child: const Text('从这里约'),
              ),
              TextButton(
                onPressed: () => _action(context, () async {
                  await _World.of(context).shareMemorySource(row);
                  if (mounted) _notify(context, '来源卡已加入聊天');
                }),
                child: const Text('发到聊天'),
              ),
            ],
          ),
        ],
      ),
    ),
  );

  Widget results(MemoweStore store) {
    if (query.isEmpty) return const SizedBox.shrink();
    const empty = _Empty('没有找到相关记录', '试试一句原话、人名或地点。', Icons.search_off);
    const padding = EdgeInsets.fromLTRB(18, 8, 18, 20);
    if (scope == _SearchScope.messages) {
      if (messages.isEmpty) {
        return const SingleChildScrollView(padding: padding, child: empty);
      }
      return ListView.separated(
        controller: list,
        padding: padding,
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        itemCount: messages.length,
        separatorBuilder: (_, _) => const Divider(height: 1),
        itemBuilder: (_, index) => messageTile(store, messages[index]),
      );
    }

    final rows = sources ?? const <_Row>[];
    final showMessages = scope == _SearchScope.all && messages.isNotEmpty;
    return ListView(
      controller: list,
      padding: padding,
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      children: [
        if (showMessages) ...[
          _SectionHeading('聊天记录 · ${messages.length}'),
          for (final row in messages.take(3)) messageTile(store, row),
          if (messages.length > 3)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: () => changeScope(_SearchScope.messages),
                child: Text('查看全部 ${messages.length} 条聊天记录'),
              ),
            ),
          const Divider(),
        ],
        if (loading || lookupFailed || rows.isNotEmpty)
          const _SectionHeading('共同回忆'),
        if (loading)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 16),
            child: LinearProgressIndicator(),
          ),
        if (lookupFailed)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('共同回忆暂时无法加载'),
            trailing: TextButton(
              onPressed: () => setState(() => scheduleMemories(store)),
              child: const Text('重试'),
            ),
          ),
        if (!loading && !lookupFailed && rows.isEmpty && !showMessages) empty,
        ...rows.map(sourceCard),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final store = _World.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('搜索')),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: TextField(
                key: const ValueKey('chat-search-query'),
                controller: input,
                autofocus: true,
                maxLength: 240,
                textInputAction: TextInputAction.search,
                onChanged: edit,
                onSubmitted: (_) => submit(),
                decoration: InputDecoration(
                  hintText: '搜索聊天记录和共同回忆',
                  counterText: '',
                  suffixIcon: IconButton(
                    key: const ValueKey('chat-search-submit'),
                    tooltip: '执行搜索',
                    onPressed: query.isEmpty ? null : submit,
                    icon: const Icon(Icons.search),
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 4),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Wrap(
                  spacing: 8,
                  children: [
                    for (final item in _SearchScope.values)
                      ChoiceChip(
                        label: Text(item.label),
                        showCheckmark: false,
                        selected: scope == item,
                        onSelected: (_) => changeScope(item),
                      ),
                  ],
                ),
              ),
            ),
            Expanded(child: results(store)),
          ],
        ),
      ),
    );
  }
}

class _SearchMessageExcerpt extends StatelessWidget {
  const _SearchMessageExcerpt(this.text, this.query);
  final String text, query;

  @override
  Widget build(BuildContext context) {
    // Use offsets in the original text so emoji and case-folded matches stay aligned.
    final firstTerm = query.split(RegExp(r'\s+')).first;
    final match = RegExp(
      RegExp.escape(firstTerm),
      caseSensitive: false,
      unicode: true,
    ).firstMatch(text);
    if (match == null) {
      return Text(text, maxLines: 3, overflow: TextOverflow.ellipsis);
    }
    var start = math.max(0, match.start - 16);
    var end = math.min(text.length, match.end + 80);
    if (start > 0 && (text.codeUnitAt(start) & 0xfc00) == 0xdc00) start--;
    if (end < text.length && (text.codeUnitAt(end) & 0xfc00) == 0xdc00) end++;
    return Text.rich(
      TextSpan(
        children: [
          if (start > 0) const TextSpan(text: '…'),
          TextSpan(
            text: text
                .substring(start, match.start)
                .replaceAll(RegExp(r'\s+'), ' '),
          ),
          TextSpan(
            text: match.group(0),
            style: const TextStyle(color: _blue, fontWeight: FontWeight.bold),
          ),
          TextSpan(
            text: text
                .substring(match.end, end)
                .replaceAll(RegExp(r'\s+'), ' '),
          ),
          if (end < text.length) const TextSpan(text: '…'),
        ],
      ),
      maxLines: 3,
      overflow: TextOverflow.ellipsis,
    );
  }
}
