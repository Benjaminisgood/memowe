part of 'app.dart';

Iterable<ChatPlugin> get _availableChatPlugins => ChatPlugin.values.where(
  (plugin) =>
      (plugin != ChatPlugin.childVisit || _includeChildVisit) &&
      (_includePlay || !_playEntries.containsKey(plugin)),
);

Iterable<Widget> _foregroundPluginSlots(
  BuildContext context,
  MemoweStore store,
) sync* {
  if (_includeChildVisit && store.listensToChatPlugin(ChatPlugin.childVisit)) {
    yield _childVisitSlot(context, store);
  }
}

extension _ChatPluginAction on ChatPlugin {
  String get label => switch (this) {
    ChatPlugin.appointment => '发起约定',
    ChatPlugin.memoryCard => '双人回忆卡',
    ChatPlugin.childVisit => '小孩来访',
    _ => _playEntries[this]!.$1,
  };

  String get description => switch (this) {
    ChatPlugin.appointment => '约好时间和地点，发给对方',
    ChatPlugin.memoryCard => '同一个问题，两个人各留一句',
    ChatPlugin.childVisit => '两人都答应后，和 AI 小孩聊一会儿',
    _ => _playEntries[this]!.$2,
  };

  IconData get icon => switch (this) {
    ChatPlugin.appointment => Icons.calendar_month_outlined,
    ChatPlugin.memoryCard => Icons.mark_chat_unread_outlined,
    ChatPlugin.childVisit => Icons.child_care_outlined,
    _ => _playEntries[this]!.$3,
  };

  Future<void> open(BuildContext context) => switch (this) {
    ChatPlugin.appointment => _editActivity(context),
    ChatPlugin.memoryCard => _newChatMemoryCard(context),
    ChatPlugin.childVisit =>
      _includeChildVisit ? _openChildVisit(context) : Future<void>.value(),
    _ => _includePlay ? _openPlaySettings(context, this) : Future<void>.value(),
  };
}

Future<ChatPlugin?> _chooseChatPlugin(BuildContext context) =>
    showModalBottomSheet<ChatPlugin>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => const _ChatPluginCatalog(),
    );

class _ChatPluginCatalog extends StatefulWidget {
  const _ChatPluginCatalog();
  @override
  State<_ChatPluginCatalog> createState() => _ChatPluginCatalogState();
}

class _ChatPluginCatalogState extends State<_ChatPluginCatalog> {
  bool saving = false;

  Future<void> toggle(ChatPlugin plugin, bool added) async {
    final store = _World.of(context);
    setState(() => saving = true);
    await _action(context, () => store.setChatPlugin(plugin, added));
    if (mounted) setState(() => saving = false);
  }

  @override
  Widget build(BuildContext context) {
    final store = _World.of(context);
    final added = <ChatPlugin>[], more = <ChatPlugin>[];
    for (final plugin in _availableChatPlugins) {
      (store.hasChatPlugin(plugin) ? added : more).add(plugin);
    }
    return SafeArea(
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(8, 0, 8, 16),
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: _SectionHeading('聊天插件'),
          ),
          for (final (title, plugins, isAdded) in [
            ('已添加', added, true),
            ('更多插件', more, false),
          ])
            if (plugins.isNotEmpty) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 2),
                child: Semantics(
                  header: true,
                  child: Text(
                    title,
                    style: Theme.of(context).textTheme.labelLarge,
                  ),
                ),
              ),
              for (final plugin in plugins)
                ListTile(
                  key: ValueKey(plugin),
                  leading: Icon(plugin.icon, color: _blue),
                  title: Text(plugin.label),
                  subtitle: Text(plugin.description),
                  onTap: saving ? null : () => Navigator.pop(context, plugin),
                  trailing: IconButton(
                    tooltip: isAdded
                        ? '移除${plugin.label}'
                        : '添加${plugin.label}',
                    icon: Icon(
                      isAdded
                          ? Icons.remove_circle_outline
                          : Icons.add_circle_outline,
                    ),
                    onPressed: saving ? null : () => toggle(plugin, !isAdded),
                  ),
                ),
            ],
        ],
      ),
    );
  }
}
