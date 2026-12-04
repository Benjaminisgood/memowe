part of 'app.dart';

Future<void> _newChatMemoryCard(
  BuildContext context, {
  String? activityId,
}) async {
  String? existing;
  if (activityId != null) {
    final messages = _World.of(context).messages;
    final match = messages
        .where((m) => m['memory_card']?['activity_id'] == activityId)
        .firstOrNull;
    existing = match?['id'] as String?;
  }
  await _push<void>(
    context,
    _ChatMemoryPage(messageId: existing, activityId: activityId),
  );
}

class _ChatMemoryCardTile extends StatelessWidget {
  const _ChatMemoryCardTile(this.message);
  final _Row message;

  @override
  Widget build(BuildContext context) {
    final card = message['memory_card'] as Map;
    return InkWell(
      onTap: () =>
          _push<void>(context, _ChatMemoryPage(messageId: _str(message['id']))),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.markunread_mailbox_outlined, color: _blue, size: 18),
                SizedBox(width: 6),
                Text(
                  '双人回忆卡',
                  style: TextStyle(color: _blue, fontWeight: FontWeight.w700),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              _str(card['prompt']),
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            if (_str(card['activity_title']).isNotEmpty)
              Text(_str(card['activity_title'])),
            Text(
              card['journal_id'] != null
                  ? '已收藏到记恋'
                  : card['journal_withdrawn'] == true
                  ? '收藏的手记已撤回'
                  : card['count'] == 2
                  ? '两个人都写好了 · 打开看看'
                  : '${card['count']}/2 人已写下回忆',
              style: const TextStyle(color: _faded, fontSize: 12),
            ),
          ],
        ),
      ),
    );
  }
}

class _ChatMemoryPage extends StatefulWidget {
  const _ChatMemoryPage({this.messageId, this.activityId});
  final String? messageId, activityId;

  @override
  State<_ChatMemoryPage> createState() => _ChatMemoryPageState();
}

class _ChatMemoryPageState extends State<_ChatMemoryPage> {
  final prompt = TextEditingController(text: '你最想记住哪个瞬间？');
  final line = TextEditingController();
  final title = TextEditingController();
  late String? messageId = widget.messageId;
  String? creationId;
  bool busy = false;
  (String, String)? titleSources;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final store = _World.of(context);
    final card = _withId(store.messages, messageId)?['memory_card'] as Map?;
    final answers = _rows(card?['answers']);
    final sources = answers.length == 2
        ? (_str(answers[0]['text']), _str(answers[1]['text']))
        : null;
    if (sources != titleSources) title.clear();
    titleSources = sources;
  }

  @override
  void dispose() {
    prompt.dispose();
    line.dispose();
    title.dispose();
    super.dispose();
  }

  Future<void> run(Future<void> Function(MemoweStore store) callback) async {
    if (busy) return;
    final store = _World.of(context);
    setState(() => busy = true);
    await _action(context, () => callback(store));
    if (mounted) setState(() => busy = false);
  }

  Future<void> postCard() => run((store) async {
    creationId ??= store.newVenueOperationId();
    final key = await store.createMemoryCard(
      creationId!,
      prompt.text.trim(),
      _ymd(DateTime.now()),
      activityId: widget.activityId,
    );
    if (mounted) setState(() => messageId = key);
  });

  Future<void> withdraw(String id, bool collected) async {
    if (!await _confirm(
          context,
          '收回我的一句话？',
          collected ? '回忆卡和已收藏的手记都会移除你的原话。' : '回忆卡将移除你写的这句原话。',
        ) ||
        !mounted) {
      return;
    }
    await run((s) async {
      await s.withdrawMemoryCardAnswer(id);
      if (mounted) {
        line.clear();
        title.clear();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final store = _World.of(context);
    final id = messageId;
    final card = _withId(store.messages, id)?['memory_card'] as Map?;
    final answers = _rows(card?['answers']);
    final mine = answers
        .where((a) => a['author_id'] == store.me['id'])
        .firstOrNull;
    final journalId = card?['journal_id'] as String?;
    final collected = journalId != null || card?['journal_withdrawn'] == true;
    final revealed = collected || card?['count'] == 2;
    return Scaffold(
      appBar: SearchAppBar(title: const Text('双人回忆卡')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
          children: [
            if (id == null) ...[
              TextField(
                controller: prompt,
                maxLength: 120,
                enabled: !busy,
                decoration: const InputDecoration(labelText: '想一起记住什么？'),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 10),
              const Text('两人各写一句，等双方都写好再揭晓。'),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: busy || prompt.text.trim().isEmpty ? null : postCard,
                icon: const Icon(Icons.send_outlined),
                label: const Text('发到聊天'),
              ),
            ] else if (card == null) ...[
              const Text('回忆卡已撤回或尚未同步。'),
              TextButton(
                onPressed: busy ? null : () => run((s) => s.refresh()),
                child: const Text('刷新'),
              ),
            ] else ...[
              _Heading(_str(card['prompt'])),
              const SizedBox(height: 6),
              Text(
                [
                  if (_str(card['activity_title']).isNotEmpty)
                    _str(card['activity_title']),
                  _dateLabel(card['date']),
                ].join(' · '),
                style: const TextStyle(color: _faded),
              ),
              const SizedBox(height: 20),
              if (!revealed && mine == null) ...[
                Text(
                  card['count'] == 1
                      ? '对方已经写好，写下你的那一句就能一起揭晓。'
                      : '你们各写一句，写好后一起揭晓。',
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: line,
                  enabled: !busy,
                  maxLines: 4,
                  maxLength: 600,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(labelText: '我记得的瞬间'),
                ),
                FilledButton(
                  onPressed: busy || line.text.trim().isEmpty
                      ? null
                      : () => run((s) async {
                          await s.answerMemoryCard(id, line.text);
                          if (mounted) line.clear();
                        }),
                  child: const Text('封存我的一句话'),
                ),
              ] else ...[
                for (final answer in answers)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: _Panel(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _name(store, answer['author_id']),
                            style: const TextStyle(
                              color: _blue,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(_str(answer['text'])),
                        ],
                      ),
                    ),
                  ),
                if (!revealed) const Text('你的回忆已封存，等对方写好就能揭晓。'),
                if (collected && answers.isEmpty) const Text('两人的原话均已收回。'),
              ],
              if (mine != null)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    onPressed: busy ? null : () => withdraw(id, collected),
                    child: const Text('收回我的一句话'),
                  ),
                ),
              if (revealed && !collected) ...[
                const Divider(height: 32),
                TextField(
                  controller: title,
                  enabled: !busy,
                  maxLength: 180,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(
                    labelText: '手记标题',
                    hintText: '为这两句回忆起个名字',
                  ),
                ),
                FilledButton.icon(
                  onPressed: busy || title.text.trim().isEmpty
                      ? null
                      : () => run((s) async {
                          await s.collectMemoryCard(id, title.text.trim());
                        }),
                  icon: const Icon(Icons.bookmark_add_outlined),
                  label: const Text('把两句原话收藏到记恋'),
                ),
              ],
              if (journalId != null)
                FilledButton.tonal(
                  onPressed: () =>
                      _push<void>(context, _ActivityDetail(journalId)),
                  child: const Text('打开双人手记'),
                ),
              if (card['journal_withdrawn'] == true) const Text('收藏的手记已撤回。'),
            ],
            if (busy)
              const Padding(
                padding: EdgeInsets.only(top: 12),
                child: LinearProgressIndicator(),
              ),
          ],
        ),
      ),
    );
  }
}
