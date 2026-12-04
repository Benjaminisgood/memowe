part of 'app.dart';

class _WalletBar extends StatelessWidget {
  const _WalletBar({required this.wallet, this.compact = false});
  final bool compact;
  final _Row wallet;

  @override
  Widget build(BuildContext context) {
    final coins = wallet['coins'] ?? 0, growth = wallet['growth'] ?? 0;
    return Semantics(
      button: true,
      label: '我的恋爱币 $coins，共同情感值 $growth',
      child: Tooltip(
        message: '我的钱包与共同情感值',
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: () => _push(context, const _SharedWallet()),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            decoration: BoxDecoration(
              color: const Color(0xFFF6EDDE),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.monetization_on_rounded,
                  size: 18,
                  color: Color(0xFFC48728),
                ),
                Text(
                  compact ? ' $coins' : ' 我的恋爱币 $coins',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(width: 10),
                const Icon(
                  Icons.favorite_rounded,
                  size: 17,
                  color: Color(0xFFCE6977),
                ),
                Text(
                  compact ? ' $growth' : ' 共同情感值 $growth',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SharedWallet extends StatelessWidget {
  const _SharedWallet();
  @override
  Widget build(BuildContext context) {
    final store = _World.of(context), wallet = store.wallet;
    final balance = wallet['balances'] as Map? ?? {};
    final peer = store.members
        .where((m) => m['id'] != store.me['id'])
        .firstOrNull;
    final growth = wallet['growth'] as int? ?? 0;
    final history = store.feelingChanges.toList()
      ..sort((a, b) => _str(b['created_at']).compareTo(_str(a['created_at'])));
    return Scaffold(
      appBar: SearchAppBar(title: const Text('钱包与情感值')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(18, 4, 18, 28),
        children: [
          _Panel(
            color: const Color(0xFFFFEAC0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _Heading('我的恋爱币  ${wallet['coins'] ?? 0}'),
                if (peer != null && balance.containsKey(peer['id']))
                  Text("${peer['name']} 的余额　${balance[peer['id']]} 恋爱币"),
                const SizedBox(height: 8),
                const Text('完成对方发布的任务可以赚币。买道具时，售价会从你的钱包转给上架人。'),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  children: [
                    TextButton.icon(
                      onPressed: () => _enterVenue(context, 'shop'),
                      icon: const Icon(Icons.storefront_outlined),
                      label: const Text('星球商店'),
                    ),
                    TextButton.icon(
                      onPressed: () => _enterVenue(context, 'tasks'),
                      icon: const Icon(Icons.assignment_outlined),
                      label: const Text('任务大厅'),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          _Panel(
            color: const Color(0xFFF9DBD7),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _Heading('共同情感值  $growth'),
                const Text('两人共用这个数值。一起留下回忆、使用带有情感加成的道具，都可以让它增加。'),
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  onPressed: growth <= 0
                      ? null
                      : () => _push<void>(
                          context,
                          _FeelingForm(id: store.newVenueOperationId()),
                        ),
                  icon: const Icon(Icons.remove_circle_outline),
                  label: const Text('降低情感值'),
                ),
                if (growth == 0)
                  const Text('当前已是 0', style: TextStyle(color: _faded)),
              ],
            ),
          ),
          if (history.isNotEmpty) ...[
            const SizedBox(height: 18),
            const _SectionHeading('最近的调整'),
            for (final change in history)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  '${_name(store, change['author_id'])}　${change['amount']} 情感值',
                ),
                subtitle: Text(
                  [
                    if (_str(change['reason']).isNotEmpty)
                      _str(change['reason']),
                    if (DateTime.tryParse(_str(change['created_at']))
                        case final DateTime time)
                      _ymd(time.toLocal()),
                  ].join(' · '),
                ),
              ),
          ],
        ],
      ),
    );
  }
}

class _FeelingForm extends StatefulWidget {
  const _FeelingForm({required this.id});
  final String id;
  @override
  State<_FeelingForm> createState() => _FeelingFormState();
}

class _FeelingFormState extends State<_FeelingForm> {
  final form = GlobalKey<FormState>();
  String amount = '', reason = '';
  bool working = false;
  String? error;
  @override
  Widget build(BuildContext context) {
    final store = _World.of(context),
        growth = store.wallet['growth'] as int? ?? 0;
    final max = math.min(growth, 10000);
    return Scaffold(
      appBar: SearchAppBar(title: const Text('降低共同情感值')),
      body: Form(
        key: form,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 30),
          children: [
            const Text('这次调整在提交后立即生效。两个人都可以看到调整人、数值和留言。'),
            const SizedBox(height: 16),
            TextFormField(
              autofocus: true,
              enabled: !working,
              decoration: InputDecoration(
                labelText: '降低多少',
                helperText: '当前共同情感值 $growth',
              ),
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              validator: (v) {
                final n = int.tryParse(v ?? '');
                return n == null || n < 1 || n > max
                    ? '请输入 1 至 $max 的整数'
                    : null;
              },
              onChanged: (s) => amount = s,
            ),
            const SizedBox(height: 16),
            TextFormField(
              enabled: !working,
              maxLines: 3,
              maxLength: 500,
              decoration: const InputDecoration(labelText: '想告诉对方的话（选填）'),
              onChanged: (s) => reason = s,
            ),
            if (error != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(
                  error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            FilledButton(
              onPressed: working || max == 0
                  ? null
                  : () async {
                      if (!form.currentState!.validate()) return;
                      setState(() {
                        working = true;
                        error = null;
                      });
                      try {
                        await store.lowerFeelings(
                          widget.id,
                          int.parse(amount),
                          reason.trim(),
                        );
                        if (context.mounted) Navigator.pop(context);
                      } catch (e) {
                        if (mounted) setState(() => error = e.toString());
                      } finally {
                        if (mounted) setState(() => working = false);
                      }
                    },
              child: Text(working ? '正在提交…' : '确认降低'),
            ),
          ],
        ),
      ),
    );
  }
}

class _NpcNotes extends StatelessWidget {
  const _NpcNotes(this.personId);
  final String personId;
  @override
  Widget build(BuildContext context) {
    final store = _World.of(context);
    final notes = store.notesFor(personId);
    if (notes.isEmpty) return const SizedBox.shrink();
    return Column(
      key: const ValueKey('npc-legacy-notes'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _SectionHeading('两人的备注'),
        for (final note in notes)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: _Panel(
              color: note['author_id'] == store.me['id']
                  ? const Color(0xFFF1ECFC)
                  : const Color(0xFFE8F3E8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _name(store, note['author_id']),
                    style: const TextStyle(
                      color: _blue,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 4),
                  SelectableText(_str(note['text'])),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
