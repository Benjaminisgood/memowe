// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'play_api.dart';

Widget picksPanel(PlayContext play) =>
    play.kind == 'dinner' ? _DinnerPanel(play: play) : _GuessPanel(play: play);

class _DinnerPanel extends StatelessWidget {
  const _DinnerPanel({required this.play});
  final PlayContext play;

  @override
  Widget build(BuildContext context) {
    final state = play.state;
    switch (state['phase']) {
      case 'picking':
        final mine = (state['my_options'] as List).cast<String>();
        if (mine.isEmpty) return _DinnerPicks(play: play);
        return Text('你选了${mine.join('、')}。等对方也写好，两份名单就会揭晓。');
      case 'voting':
        final mine = state['my_veto'];
        if (mine != null) return Text('你划掉了$mine，等对方选好就开饭。');
        final options = (state['options'] as List).cast<String>();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('划掉一个今天不想吃的'),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final dish in options)
                  ActionChip(
                    label: Text(dish),
                    avatar: const Icon(Icons.remove_circle_outline, size: 16),
                    onPressed: play.busy
                        ? null
                        : () => play.act('veto', {'option': dish}),
                  ),
              ],
            ),
            const Text('留下的优先选两人都提过的，同票抽一个。'),
          ],
        );
      case 'done':
        final winner = state['winner'] as String;
        final eliminated = (state['eliminated'] as List).cast<String>();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              winner.isEmpty ? '候选都被划掉了，要不要换一组？' : '今晚吃$winner',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            Text('这轮划掉了${eliminated.join('、')}。'),
            Wrap(
              spacing: 8,
              children: [
                if (winner.isNotEmpty)
                  FilledButton(
                    onPressed: play.busy ? null : () => play.plan('一起吃$winner'),
                    child: const Text('约个时间去吃'),
                  ),
                TextButton(
                  onPressed: play.busy ? null : () => play.start({}),
                  child: const Text('再选一轮'),
                ),
              ],
            ),
          ],
        );
      default:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('每人写两个想吃的，再各自划掉一个。'),
            FilledButton(
              onPressed: play.busy ? null : () => play.start({}),
              child: const Text('一起选晚餐'),
            ),
          ],
        );
    }
  }
}

class _DinnerPicks extends StatefulWidget {
  const _DinnerPicks({required this.play});
  final PlayContext play;

  @override
  State<_DinnerPicks> createState() => _DinnerPicksState();
}

class _DinnerPicksState extends State<_DinnerPicks> {
  final first = TextEditingController(), second = TextEditingController();

  @override
  void dispose() {
    first.dispose();
    second.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final options = [first.text.trim(), second.text.trim()];
    final valid =
        options.every((s) => s.isNotEmpty) && options.first != options.last;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          widget.play.state['partner_picked'] == true
              ? '对方已选好，轮到你写两个想吃的了。'
              : '你今天想吃哪两样？',
        ),
        for (final entry in [(first, '第一个想吃的'), (second, '第二个想吃的')])
          TextField(
            controller: entry.$1,
            enabled: !widget.play.busy,
            maxLength: 60,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(labelText: entry.$2, counterText: ''),
          ),
        FilledButton(
          onPressed: !valid || widget.play.busy
              ? null
              : () => widget.play.act('pick', {'options': options}),
          child: const Text('交出我的两个候选'),
        ),
      ],
    );
  }
}

class _GuessPanel extends StatefulWidget {
  const _GuessPanel({required this.play});
  final PlayContext play;

  @override
  State<_GuessPanel> createState() => _GuessPanelState();
}

class _GuessPanelState extends State<_GuessPanel> {
  final answer = TextEditingController();
  bool composingNext = false;

  @override
  void didUpdateWidget(_GuessPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.play.state['phase'] != widget.play.state['phase']) {
      composingNext = false;
      answer.clear();
    }
  }

  @override
  void dispose() {
    answer.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final play = widget.play, state = play.state;
    if (state.isEmpty || composingNext) return _PuzzleComposer(play: play);
    if (state['phase'] == 'done') {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (state['withdrawn'] == true)
            const Text('这道题的原消息已收回。')
          else ...[
            Text('原话', style: Theme.of(context).textTheme.labelMedium),
            Text(state['original'] as String),
            const SizedBox(height: 6),
            Text(
              state['mine'] == true ? '对方猜的是' : '你猜的是',
              style: Theme.of(context).textTheme.labelMedium,
            ),
            Text(state['answer'] as String),
          ],
          TextButton(
            onPressed: play.busy
                ? null
                : () => setState(() => composingNext = true),
            child: const Text('再出一题'),
          ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '${state['prefix']}……',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        if (state['mine'] == true)
          const Text('题面已发出，等对方猜后半句。')
        else ...[
          TextField(
            controller: answer,
            maxLength: 240,
            enabled: !play.busy,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
              labelText: '你猜后半句是',
              counterText: '',
            ),
          ),
          FilledButton(
            onPressed: answer.text.trim().isEmpty || play.busy
                ? null
                : () => play.act('guess', {'answer': answer.text.trim()}),
            child: const Text('猜好，揭晓原话'),
          ),
        ],
      ],
    );
  }
}

class _PuzzleComposer extends StatefulWidget {
  const _PuzzleComposer({required this.play});
  final PlayContext play;

  @override
  State<_PuzzleComposer> createState() => _PuzzleComposerState();
}

class _PuzzleComposerState extends State<_PuzzleComposer> {
  String? selectedId;
  int? cut;

  @override
  void initState() {
    super.initState();
    selectedId = widget.play.source?['id'] as String?;
  }

  Future<void> choose(List<Map<String, dynamic>> messages) async {
    final selected = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      builder: (ctx) => ListView.builder(
        itemCount: messages.length,
        itemBuilder: (_, index) {
          final row = messages[index];
          return ListTile(
            title: Text(
              row['text'] as String,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: Text(row['mine'] == true ? '我' : '对方'),
            onTap: () => Navigator.pop(ctx, row['id'] as String),
          );
        },
      ),
    );
    if (selected != null && mounted) {
      setState(() {
        selectedId = selected;
        cut = null;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final play = widget.play;
    final messages = play.messages
        .where((m) => (m['text'] as String? ?? '').trim().characters.length > 1)
        .toList();
    final row = messages.where((m) => m['id'] == selectedId).firstOrNull;
    final chars = (row?['text'] as String? ?? '').characters.toList();
    final min = chars.indexWhere((s) => s.trim().isNotEmpty) + 1;
    final max = chars.lastIndexWhere((s) => s.trim().isNotEmpty);
    final canSplit = row != null && min <= max;
    final midpoint = canSplit ? (cut ?? ((min + max) ~/ 2)).clamp(min, max) : 0;
    final prefix = chars.take(midpoint).join();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        OutlinedButton.icon(
          onPressed: messages.isEmpty || play.busy
              ? null
              : () => choose(messages),
          icon: const Icon(Icons.chat_bubble_outline),
          label: Text(row == null ? '选择一句聊天原话' : '换一句原话'),
        ),
        if (messages.isEmpty) const Text('先在双人聊天里写一句话，就能用它出题。'),
        if (canSplit) ...[
          Text(chars.join(), maxLines: 4, overflow: TextOverflow.ellipsis),
          const SizedBox(height: 6),
          const Text('对方将看到的题面'),
          Text('$prefix……', style: Theme.of(context).textTheme.titleMedium),
          if (min < max)
            Slider(
              value: midpoint.toDouble(),
              min: min.toDouble(),
              max: max.toDouble(),
              divisions: (max - min).clamp(1, 1000),
              semanticFormatterCallback: (v) => '保留前 ${v.round()} 个字',
              onChanged: play.busy
                  ? null
                  : (v) => setState(() => cut = v.round()),
            ),
          FilledButton(
            onPressed: play.busy
                ? null
                : () => play.start({'source_id': row['id'], 'prefix': prefix}),
            child: const Text('确认题面，发给对方猜'),
          ),
        ],
      ],
    );
  }
}
