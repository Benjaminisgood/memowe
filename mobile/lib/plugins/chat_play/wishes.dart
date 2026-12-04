// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'play_api.dart';

Widget wishesPanel(PlayContext play) =>
    play.kind == 'wishes' ? _WishJar(play: play) : _ListeningCard(play: play);

class _WishJar extends StatefulWidget {
  const _WishJar({required this.play});
  final PlayContext play;

  @override
  State<_WishJar> createState() => _WishJarState();
}

class _WishJarState extends State<_WishJar> {
  bool choosing = false;
  String? picked;

  @override
  void didUpdateWidget(_WishJar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.play.source?['id'] != widget.play.source?['id']) {
      picked = null;
      choosing = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final play = widget.play;
    final originals = {for (final row in play.messages) row['id']: row};
    final entries = [
      for (final item
          in (play.state['items'] as List? ?? const []).whereType<Map>())
        if (originals.containsKey(item['source_id'])) item,
    ];
    final pending = entries.where((item) => item['fulfilled'] != true).length;
    final storedIds = {for (final item in entries) item['source_id']};
    final selected = originals[picked ?? play.source?['id']];
    final drawn = entries
        .where((item) => item['source_id'] == play.state['drawn_id'])
        .firstOrNull;
    final available = play.messages.reversed
        .where((row) => !storedIds.contains(row['id']))
        .toList();

    Future<void> save() async {
      if (selected == null) return;
      final data = {'source_id': selected['id']};
      if (play.state.isEmpty) {
        await play.start(data);
      } else {
        await play.act('add', data);
      }
    }

    Widget wish(Map item) {
      final id = item['source_id'] as String;
      final fulfilled = item['fulfilled'] == true;
      return ListTile(
        dense: true,
        contentPadding: EdgeInsets.zero,
        title: Text(
          originals[id]!['text'] as String,
          maxLines: 4,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: Text('${item['author_name']} · ${fulfilled ? '已实现' : '待实现'}'),
        onTap: () => play.jumpToMessage(id),
        trailing: fulfilled
            ? const Icon(Icons.check_circle_outline)
            : IconButton(
                tooltip: '标记已实现',
                icon: const Icon(Icons.check_circle_outline),
                onPressed: play.busy
                    ? null
                    : () => play.act('fulfill', {'source_id': id}),
              ),
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          entries.isEmpty
              ? '罐子还是空的。把聊天里想一起做的事收进来吧。'
              : '待实现 $pending 条 · 已实现 ${entries.length - pending} 条',
        ),
        Wrap(
          spacing: 8,
          children: [
            if (available.isNotEmpty)
              TextButton.icon(
                onPressed: play.busy
                    ? null
                    : () => setState(() => choosing = !choosing),
                icon: const Icon(Icons.format_quote),
                label: Text(choosing ? '收起选句' : '从聊天选一句'),
              ),
            if (pending > 0)
              FilledButton.tonalIcon(
                onPressed: play.busy ? null : () => play.act('draw', {}),
                icon: const Icon(Icons.shuffle),
                label: const Text('抽一个愿望'),
              ),
          ],
        ),
        if (choosing && available.isNotEmpty)
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 150),
            child: ListView.builder(
              shrinkWrap: true,
              primary: false,
              itemCount: available.length,
              itemBuilder: (context, index) {
                final row = available[index];
                return ListTile(
                  dense: true,
                  title: Text(
                    row['text'] as String,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(row['mine'] == true ? '我' : '对方'),
                  onTap: () => setState(() {
                    picked = row['id'] as String;
                    choosing = false;
                  }),
                );
              },
            ),
          ),
        if (selected != null && !storedIds.contains(selected['id'])) ...[
          Text(
            selected['text'] as String,
            maxLines: 4,
            overflow: TextOverflow.ellipsis,
          ),
          FilledButton(
            onPressed: play.busy ? null : save,
            child: const Text('收进愿望罐'),
          ),
        ],
        if (drawn != null) ...[const Text('这次抽到'), wish(drawn)],
        if (entries.isNotEmpty)
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: const Text('罐里的愿望'),
            children: [for (final entry in entries.reversed) wish(entry)],
          ),
      ],
    );
  }
}

const _needs = {'listen': '想被听听', 'advice': '想听建议', 'company': '陪我发会儿呆'};

class _ListeningCard extends StatelessWidget {
  const _ListeningCard({required this.play});
  final PlayContext play;

  @override
  Widget build(BuildContext context) {
    final state = play.state;
    if (state.isEmpty || state['phase'] == 'done') {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(state.isEmpty ? '现在希望对方怎么陪你？' : '陪伴卡已收起。需要时可以再发一张。'),
          Wrap(
            spacing: 8,
            children: [
              for (final need in _needs.entries)
                OutlinedButton(
                  onPressed: play.busy
                      ? null
                      : () => play.start({'need': need.key}),
                  child: Text(need.value),
                ),
            ],
          ),
        ],
      );
    }
    final mine = state['initiator'] == play.slot;
    final acknowledged = state['acknowledged'] == true;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text("${mine ? '我' : '对方'}选了「${_needs[state['need']]}」"),
        if (acknowledged)
          Semantics(
            label: mine ? '对方回应了，我在' : '我已回应，我在',
            child: const Text('我在', style: TextStyle(fontSize: 22)),
          )
        else if (!mine)
          FilledButton(
            onPressed: play.busy ? null : () => play.act('ack', {}),
            child: const Text('我在'),
          ),
        if (mine)
          TextButton(
            onPressed: play.busy ? null : () => play.act('end', {}),
            child: const Text('收起陪伴卡'),
          ),
      ],
    );
  }
}
