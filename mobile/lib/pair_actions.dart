part of 'app.dart';

const _teaKinds = {'question': '每日短题', 'quiz': '默契选择', 'challenge': '一起挑战'};
const _teaStatus = {
  'available': '未加入',
  'invited': '对方已加入',
  'joined': '已加入',
  'waiting': '已封存',
  'revealed': '已揭晓',
  'skipped': '已跳过',
};

class _TeaDesk extends StatefulWidget {
  const _TeaDesk({this.itemId});
  final String? itemId;
  @override
  State<_TeaDesk> createState() => _TeaDeskState();
}

class _TeaDeskState extends State<_TeaDesk> {
  late String? selected = widget.itemId;
  @override
  Widget build(BuildContext context) {
    final store = _World.of(context), cards = store.pairCards;
    final card = selected == null ? null : _withId(cards, selected);
    return Scaffold(
      appBar: SearchAppBar(
        leading: selected != null && widget.itemId == null
            ? BackButton(onPressed: () => setState(() => selected = null))
            : null,
        title: Text(card == null ? '今天的互动' : _teaKinds[card['kind']]!),
      ),
      body: card != null
          ? _TeaCardDetail(key: ValueKey(card['id']), card: card)
          : ListView(
              padding: const EdgeInsets.fromLTRB(18, 0, 18, 24),
              children: [
                const Text('每个人单独决定是否参加。两个人都交上自己的答案才会揭晓。'),
                if (cards.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 16),
                    child: Text('今天的茶桌还没有同步。'),
                  ),
                for (final c in cards)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: _Panel(
                      onTap: () => setState(() => selected = _str(c['id'])),
                      color: const Color(0xFFF1EEDD),
                      child: Row(
                        children: [
                          const Icon(Icons.emoji_food_beverage_outlined),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '${_teaKinds[c['kind']]} · ${c['round_date']}',
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: _faded,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  _str(c['title']),
                                  style: const TextStyle(
                                    fontSize: 17,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                Text(
                                  _teaStatus[c['status']] ?? '',
                                  style: const TextStyle(color: _blue),
                                ),
                              ],
                            ),
                          ),
                          const Icon(Icons.chevron_right),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
    );
  }
}

class _TeaCardDetail extends StatefulWidget {
  const _TeaCardDetail({super.key, required this.card});
  final _Row card;
  @override
  State<_TeaCardDetail> createState() => _TeaCardDetailState();
}

class _TeaCardDetailState extends State<_TeaCardDetail> {
  String answer = '', guess = '', reply = '';
  bool working = false;
  String? feedback;
  Future<void> action(String command, {_Row? args, String? success}) async {
    if (working) return;
    final store = _World.of(context);
    setState(() {
      working = true;
      feedback = null;
    });
    try {
      await store.teaAction(_str(widget.card['id']), command, args);
      if (mounted) {
        setState(() {
          feedback = success;
          if (command == 'skip') {
            answer = '';
            guess = '';
            reply = '';
          }
        });
      }
    } catch (e) {
      if (mounted) setState(() => feedback = e.toString());
    } finally {
      if (mounted) setState(() => working = false);
    }
  }

  Future<void> withdraw() async {
    final leave = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('退出这次互动？'),
        content: const Text('会收回你的答案和留言，双方将无法在茶桌上继续查看这次揭晓。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('保留'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('退出并收回'),
          ),
        ],
      ),
    );
    if (leave == true && mounted) await action('skip');
  }

  @override
  Widget build(BuildContext context) {
    final store = _World.of(context),
        card = widget.card,
        status = _str(card['status']),
        kind = _str(card['kind']);
    final mine = Map<String, dynamic>.from(card['mine'] ?? {}),
        choices = _strings(card['options']);
    final joined = mine['joined'] == true;
    final answers = _rows(card['answers']), replies = _rows(card['replies']);
    Widget selectChoice(
      String title,
      String current,
      ValueChanged<String> select,
    ) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: const TextStyle(fontWeight: FontWeight.bold)),
        Wrap(
          spacing: 6,
          children: [
            for (final choice in choices)
              ChoiceChip(
                label: Text(choice),
                selected: current == choice,
                onSelected: working
                    ? null
                    : (_) => setState(() => select(choice)),
              ),
          ],
        ),
        const SizedBox(height: 12),
      ],
    );
    final canAnswer =
        kind == 'challenge' ||
        (kind == 'quiz'
            ? answer.isNotEmpty && guess.isNotEmpty
            : answer.trim().isNotEmpty);
    return ListView(
      padding: const EdgeInsets.fromLTRB(18, 0, 18, 28),
      children: [
        _Panel(
          color: const Color(0xFFEDE9D3),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _Tag(_teaStatus[status] ?? '', _mint),
              const SizedBox(height: 8),
              _Heading(_str(card['title'])),
              const SizedBox(height: 6),
              Text(_str(card['description'])),
            ],
          ),
        ),
        if (feedback != null)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Semantics(liveRegion: true, child: Text(feedback!)),
          ),
        const SizedBox(height: 16),
        if (!joined) ...[
          const Text('这张卡可自由参加或跳过。双方都提交后，答案对彼此可见。'),
          const SizedBox(height: 12),
          FilledButton(
            onPressed: working ? null : () => action('join'),
            child: const Text('我愿意参加'),
          ),
          if (status != 'skipped')
            TextButton(
              onPressed: working ? null : () => action('skip'),
              child: const Text('跳过这张卡'),
            ),
        ] else if (status == 'joined') ...[
          if (kind == 'challenge' && card['partner_joined'] != true)
            const Text('等对方也愿意加入后，就能一起开始。')
          else ...[
            if (kind == 'quiz') ...[
              selectChoice('我会选', answer, (s) => answer = s),
              selectChoice('我猜对方会选', guess, (s) => guess = s),
            ] else
              TextFormField(
                maxLength: 600,
                maxLines: 3,
                enabled: !working,
                decoration: InputDecoration(
                  labelText: kind == 'challenge' ? '完成后想留下什么（选填）' : '我的回答',
                ),
                onChanged: (s) => setState(() => answer = s),
              ),
            const SizedBox(height: 10),
            FilledButton(
              onPressed: working || !canAnswer
                  ? null
                  : () => action(
                      'answer',
                      args: {
                        'answer': kind == 'challenge' && answer.trim().isEmpty
                            ? '一起完成了'
                            : answer.trim(),
                        if (kind == 'quiz') 'guess': guess,
                      },
                    ),
              child: Text(kind == 'challenge' ? '我完成了' : '封存我的答案'),
            ),
          ],
        ] else if (status == 'waiting') ...[
          const _SectionHeading('我的封存答案'),
          SelectableText(_str(mine['answer'])),
          if (kind == 'quiz') Text('我猜对方会选：${mine['guess']}'),
          const SizedBox(height: 10),
          const Text('已经收好。对方愿意参加并提交答案后，茶桌才会揭晓。'),
        ] else if (status == 'revealed') ...[
          const _SectionHeading('两人的答案'),
          for (final a in answers)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: _Panel(
                color: a['author_id'] == store.me['id']
                    ? const Color(0xFFE9E7F5)
                    : const Color(0xFFE2EFDF),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _name(store, a['author_id']),
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 5),
                    SelectableText(_str(a['answer'])),
                    if (kind == 'quiz') ...[
                      const SizedBox(height: 5),
                      Text('猜对方会选：${a['guess']}'),
                      if (answers.any(
                        (other) =>
                            other['author_id'] != a['author_id'] &&
                            other['answer'] == a['guess'],
                      ))
                        const Text('这次猜中了', style: TextStyle(color: _blue)),
                    ],
                  ],
                ),
              ),
            ),
          const SizedBox(height: 16),
          const _SectionHeading('揭晓后，接着聊'),
          for (final note in replies)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(_name(store, note['author_id'])),
              subtitle: SelectableText(_str(note['text'])),
            ),
          TextFormField(
            maxLines: 2,
            maxLength: 600,
            enabled: !working,
            decoration: const InputDecoration(labelText: '我的后续留言'),
            onChanged: (s) => setState(() => reply = s),
          ),
          OutlinedButton(
            onPressed: working || reply.trim().isEmpty
                ? null
                : () => action(
                    'reply',
                    args: {'text': reply.trim()},
                    success: '留言已保存',
                  ),
            child: const Text('保存我的留言'),
          ),
        ],
        if (joined) ...[
          const SizedBox(height: 12),
          TextButton(
            onPressed: working ? null : withdraw,
            child: const Text('退出这次互动'),
          ),
        ],
      ],
    );
  }
}
