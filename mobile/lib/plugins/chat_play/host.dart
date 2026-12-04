part of '../../app.dart';

const _includePlay =
    String.fromEnvironment('MEMOWE_CHAT_PLAY_PLUGINS', defaultValue: '1') ==
    '1';
const _playEntries = {
  ChatPlugin.dinner: ('今晚吃什么', '各写两样，再一起划掉不想吃的', Icons.restaurant_menu),
  ChatPlugin.code: ('双人暗号', '用一句暗号唤出你们的表情和声音', Icons.auto_awesome_outlined),
  ChatPlugin.wishes: ('愿望罐', '收好聊天里的念头，改天抽一个出发', Icons.favorite_outline),
  ChatPlugin.draw: ('接着画', '一人添一笔，把合绘做成表情', Icons.draw_outlined),
  ChatPlugin.listen: ('听我说一会儿', '告诉对方这会儿想要怎样的陪伴', Icons.hearing_outlined),
  ChatPlugin.guess: ('默契竞猜', '从一句聊天原话出题，让对方猜下半句', Icons.quiz_outlined),
};
const _semanticPlay = {ChatPlugin.dinner, ChatPlugin.wishes, ChatPlugin.listen};

class _PlayChoice extends ChangeNotifier {
  String? kind, source;
  bool expanded = false;
  int generation = 0;
  void open(String next, [String? id]) {
    kind = next;
    source = id;
    expanded = true;
    generation++;
    notifyListeners();
  }

  void collapse() {
    expanded = false;
    notifyListeners();
  }

  void close() {
    kind = source = null;
    expanded = false;
    generation++;
    notifyListeners();
  }
}

class _PlayScope extends InheritedNotifier<_PlayChoice> {
  const _PlayScope({required _PlayChoice choice, required super.child})
    : super(notifier: choice);
  static _PlayChoice of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_PlayScope>()!.notifier!;
}

class _PlayScopeHost extends StatefulWidget {
  const _PlayScopeHost({required this.child});
  final Widget child;
  @override
  State<_PlayScopeHost> createState() => _PlayScopeHostState();
}

class _PlayScopeHostState extends State<_PlayScopeHost> {
  final choice = _PlayChoice();
  @override
  void dispose() {
    choice.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      _PlayScope(choice: choice, child: widget.child);
}

Future<void> _openPlaySettings(BuildContext context, ChatPlugin plugin) async {
  final store = _World.of(context), choice = _PlayScope.of(context);
  final open = await _push<bool>(context, _PlaySettings(plugin, store));
  if (context.mounted && open == true) choice.open(plugin.name);
}

class _PlaySettings extends StatefulWidget {
  const _PlaySettings(this.plugin, this.store);
  final ChatPlugin plugin;
  final MemoweStore store;
  @override
  State<_PlaySettings> createState() => _PlaySettingsState();
}

class _PlaySettingsState extends State<_PlaySettings> {
  late final request = widget.store.bindChatPlugin('chat-play');
  _Row? status;
  bool busy = false;
  String? error;
  @override
  void initState() {
    super.initState();
    unawaited(load());
  }

  Future<void> load({bool? enabled, bool? recognize}) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final r = await request(
        'POST',
        enabled == null ? 'state' : 'preference',
        {
          'kind': widget.plugin.name,
          'enabled': ?enabled,
          'recognition': ?recognize,
        },
      );
      if (!mounted) return;
      await widget.store.setChatPluginListening(
        widget.plugin,
        r['enabled'] == true,
      );
      if (mounted) setState(() => status = r);
    } catch (e) {
      if (mounted) {
        setState(
          () => error = e is ApiFailure && e.status == 404
              ? '这台服务器未安装聊天互动插件'
              : e.toString(),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final plugin = widget.plugin,
        enabled = status?['enabled'] == true,
        peer = status?['partner_enabled'] == true;
    return Scaffold(
      appBar: SearchAppBar(title: Text(plugin.label)),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Text(
            plugin.description,
            style: Theme.of(context).textTheme.titleMedium,
          ),
          if (status != null) ...[
            SwitchListTile(
              title: const Text('开启这个插件'),
              value: enabled,
              onChanged: busy ? null : (v) => load(enabled: v),
            ),
            if (enabled && _semanticPlay.contains(plugin))
              SwitchListTile(
                title: const Text('识别新的聊天文字'),
                subtitle: const Text(
                  '两人都同意后，服务器才会按常见说法识别新消息。原句留在本服务，命中时由你决定是否打开面板。',
                ),
                value: status?['recognition'] == true,
                onChanged: busy
                    ? null
                    : (v) => load(enabled: true, recognize: v),
              ),
            if (enabled && !peer) ...[
              const Text('请对方也在「聊天插件」里开启，之后就能一起玩。'),
              TextButton(
                onPressed: busy ? null : () => load(),
                child: const Text('刷新对方状态'),
              ),
            ],
            if (enabled && peer)
              FilledButton(
                onPressed: busy ? null : () => Navigator.pop(context, true),
                child: const Text('在聊天中打开面板'),
              ),
          ],
          if (busy) const LinearProgressIndicator(),
          if (error != null) ...[
            Text(error!),
            TextButton(
              onPressed: busy ? null : () => load(),
              child: const Text('重试'),
            ),
          ],
        ],
      ),
    );
  }
}

Widget _playSurface(bool foreground, Widget conversation) {
  if (!foreground) return conversation;
  return Builder(
    builder: (context) {
      final store = _World.of(context);
      final active =
          _includePlay && _playEntries.keys.any(store.listensToChatPlugin);
      final child =
          _includeChildVisit &&
          store.listensToChatPlugin(ChatPlugin.childVisit);
      if (!active && !child) return conversation;
      return LayoutBuilder(
        builder: (context, box) => Column(
          children: [
            Expanded(child: conversation),
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: box.maxHeight * .72),
              child: _PlayDock(store, active, child),
            ),
          ],
        ),
      );
    },
  );
}
