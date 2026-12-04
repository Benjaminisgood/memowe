import 'dart:convert';
import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'planet_projection.dart';
import 'district_projection.dart';
import 'street_presence.dart';
import 'place_voice_audio.dart';
import 'landmark_notes.dart';

// Keep the Flutter SDK entry point shared by the project's supported versions.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'package:webview_flutter/webview_flutter.dart';
import 'package:geolocator/geolocator.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/foundation.dart' show Factory;
import 'store.dart';
import 'search_app_bar.dart';
import 'plugins/child_visit/child_visit.dart';
import 'plugins/chat_play/play_api.dart';
import 'plugins/chat_play/picks.dart';
import 'plugins/chat_play/wishes.dart';
import 'plugins/chat_play/art.dart';
import 'plugins/chat_play/triggers.dart';

part 'activity_views.dart';
part 'npc_views.dart';
part 'journal_editor.dart';
part 'journal_timeline.dart';
part 'place_editor.dart';
part 'place_world.dart';
part 'place_voice_view.dart';
part 'district_view.dart';
part 'venue_rooms.dart';
part 'venue_actions.dart';
part 'pair_actions.dart';
part 'relationship.dart';
part 'anniversaries.dart';
part 'chat_view.dart';
part 'chat_stickers.dart';
part 'chat_agent_card.dart';
part 'chat_plugin_catalog.dart';
part 'plugins/child_visit/host.dart';
part 'plugins/chat_play/host.dart';
part 'plugins/chat_play/dock.dart';
part 'plugins/chat_play/media_host.dart';
part 'chat_reactions.dart';
part 'chat_memory_cards.dart';
part 'chat_memory_search.dart';
part 'collection_view.dart';
part 'memory_stamp.dart';
part 'planet_view.dart';
part 'planet_game.dart';

final _placeRoutes = RouteObserver<PageRoute<dynamic>>();

const _ink = Color(0xFF252A43);
const _blue = Color(0xFF5364B5);
const _paper = Color(0xFFFFFBF4);
const _line = Color(0xFFE7E2D9);
const _faded = Color(0xFF696B76);
const _mint = Color(0xFFC3E8D5);
const _peach = Color(0xFFFFC3A8);
const _lilac = Color(0xFFDFDCFC);

typedef _Row = Map<String, dynamic>;

class MemoweApp extends StatelessWidget {
  const MemoweApp({super.key, required this.store});
  final MemoweStore store;

  @override
  Widget build(BuildContext context) {
    final colors = ColorScheme.fromSeed(
      seedColor: _blue,
    ).copyWith(primary: _blue, surface: _paper, onSurface: _ink);
    return _World(
      store: store,
      child: ListenableBuilder(
        listenable: store,
        builder: (context, child) => MaterialApp(
          key: ValueKey(store.token),
          navigatorObservers: [_placeRoutes],
          locale: const Locale('zh', 'CN'),
          supportedLocales: const [Locale('zh', 'CN')],
          // ignore: deprecated_member_use
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          title: 'Memowe',
          debugShowCheckedModeBanner: false,
          theme: ThemeData(
            useMaterial3: true,
            colorScheme: colors,
            scaffoldBackgroundColor: _paper,
            dividerColor: _line,
            appBarTheme: const AppBarTheme(
              backgroundColor: _paper,
              foregroundColor: _ink,
              surfaceTintColor: Colors.transparent,
            ),
            inputDecorationTheme: InputDecorationTheme(
              filled: true,
              fillColor: Colors.white,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(16),
                borderSide: const BorderSide(color: _line),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(16),
                borderSide: const BorderSide(color: _line),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(16),
                borderSide: const BorderSide(color: _blue, width: 2),
              ),
            ),
            filledButtonTheme: FilledButtonThemeData(
              style: FilledButton.styleFrom(
                backgroundColor: _ink,
                foregroundColor: Colors.white,
                minimumSize: const Size(44, 48),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
              ),
            ),
            navigationBarTheme: NavigationBarThemeData(
              backgroundColor: _paper,
              indicatorColor: _lilac,
              surfaceTintColor: Colors.transparent,
              height: 66,
              labelTextStyle: WidgetStateProperty.all(
                const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
              ),
            ),
          ),
          builder: (context, navigator) => store.token.isEmpty
              ? navigator!
              : _SearchSession(
                  key: ValueKey((store.server, store.me['id'])),
                  child: navigator!,
                ),
          home: const _Start(),
        ),
      ),
    );
  }
}

class _World extends InheritedNotifier<MemoweStore> {
  const _World({required MemoweStore store, required super.child})
    : super(notifier: store);
  static MemoweStore of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_World>()!.notifier!;
}

class _Start extends StatelessWidget {
  const _Start();
  @override
  Widget build(BuildContext context) {
    final store = _World.of(context);
    if (!store.ready) {
      return Scaffold(
        body: Center(
          child: store.error.isEmpty
              ? const CircularProgressIndicator()
              : Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(store.error),
                ),
        ),
      );
    }
    if (store.token.isEmpty) return const _PairScreen();
    return _Shell(key: ValueKey('${store.server}/${store.me['id']}'));
  }
}

String _str(dynamic value) => value?.toString() ?? '';
List<_Row> _rows(dynamic value) => value is List
    ? value.whereType<Map>().map((v) => Map<String, dynamic>.from(v)).toList()
    : [];
List<String> _strings(dynamic value) =>
    value is List ? value.map(_str).where((v) => v.isNotEmpty).toList() : [];
_Row? _withId(List<_Row> rows, dynamic id) {
  for (final row in rows) {
    if (id != null && _str(row['id']) == _str(id)) return row;
  }
  return null;
}

String _name(MemoweStore store, dynamic id) =>
    _str(_withId(store.members, id)?['name']).isEmpty
    ? '成员'
    : _str(_withId(store.members, id)?['name']);
String _ymd(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
String _dateLabel(dynamic data) {
  final date = DateTime.tryParse(_str(data));
  if (date == null) return '日期待定';
  return '${date.year}年${date.month}月${date.day}日';
}

String _status(dynamic data) => switch (data) {
  'done' => '已发生',
  'journal' => '手记',
  'cancelled' => '已取消',
  _ => '已约定',
};
Color _statusColor(dynamic data) => switch (data) {
  'done' => _mint,
  'journal' => _peach,
  'cancelled' => const Color(0xFFE6E3E0),
  _ => _lilac,
};

void _notify(BuildContext context, String text) {
  if (!context.mounted) return;
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(content: Text(text), duration: const Duration(seconds: 2)),
    );
}

Future<void> _action(
  BuildContext context,
  Future<void> Function() action,
) async {
  try {
    await action();
  } catch (error) {
    if (context.mounted) {
      _notify(context, error.toString().replaceFirst('Exception: ', ''));
    }
  }
}

Future<T?> _push<T>(BuildContext context, Widget page) {
  ScaffoldMessenger.maybeOf(context)?.removeCurrentSnackBar();
  return Navigator.of(context).push<T>(MaterialPageRoute(builder: (_) => page));
}

class _PairScreen extends StatefulWidget {
  const _PairScreen();
  @override
  State<_PairScreen> createState() => _PairScreenState();
}

class _PairScreenState extends State<_PairScreen> {
  final _nameInput = TextEditingController();
  final _serverInput = TextEditingController();
  final _code = TextEditingController();
  bool joining = false, saving = false, initialized = false, recovering = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!initialized) {
      _serverInput.text = _World.of(context).server;
      initialized = true;
    }
  }

  @override
  void dispose() {
    _nameInput.dispose();
    _serverInput.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> submit() async {
    final server = _serverInput.text.trim();
    final uri = Uri.tryParse(server);
    if (uri == null ||
        !{'http', 'https'}.contains(uri.scheme) ||
        uri.host.isEmpty) {
      _notify(context, '请输入服务器的完整地址，例如 https://memowe.example.com');
      return;
    }
    if ((!recovering && _nameInput.text.trim().isEmpty) ||
        ((joining || recovering) && _code.text.trim().isEmpty)) {
      _notify(
        context,
        recovering
            ? '请输入你自己保存的恢复码'
            : joining
            ? '请填写昵称和对方给你的邀请码'
            : '先给自己取个昵称',
      );
      return;
    }
    setState(() => saving = true);
    final store = _World.of(context);
    await _action(
      context,
      () => recovering
          ? store.recover(server, _code.text.trim())
          : store.pair(
              server,
              _nameInput.text.trim(),
              invite: joining ? _code.text.trim() : null,
            ),
    );
    if (mounted) setState(() => saving = false);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(22, 16, 22, 32),
              children: [
                const _Brand(),
                const SizedBox(height: 18),
                const _SceneCard(
                  title: '我们的星球',
                  subtitle: '一张票根、一段对话，收进两个人的世界。',
                  compact: false,
                ),
                const SizedBox(height: 24),
                if (!recovering)
                  SegmentedButton<bool>(
                    segments: const [
                      ButtonSegment(
                        value: false,
                        label: Text('创建星球'),
                        icon: Icon(Icons.add_rounded),
                      ),
                      ButtonSegment(
                        value: true,
                        label: Text('输入邀请码'),
                        icon: Icon(Icons.mail_outline_rounded),
                      ),
                    ],
                    selected: {joining},
                    onSelectionChanged: saving
                        ? null
                        : (v) => setState(() => joining = v.first),
                  ),
                if (recovering) const _Heading('恢复我的身份'),
                if (_World.of(context).error.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Text(
                      _World.of(context).error,
                      style: const TextStyle(color: _faded),
                    ),
                  ),
                const SizedBox(height: 20),
                TextField(
                  controller: _serverInput,
                  keyboardType: TextInputType.url,
                  autocorrect: false,
                  decoration: const InputDecoration(
                    labelText: '服务器地址',
                    hintText: 'https://memowe.example.com',
                    prefixIcon: Icon(Icons.dns_outlined),
                  ),
                ),
                const SizedBox(height: 12),
                if (!recovering)
                  TextField(
                    controller: _nameInput,
                    maxLength: 40,
                    decoration: const InputDecoration(
                      labelText: '你的昵称',
                      counterText: '',
                      prefixIcon: Icon(Icons.face_outlined),
                    ),
                  ),
                if (joining || recovering) ...[
                  const SizedBox(height: 12),
                  TextField(
                    controller: _code,
                    autocorrect: false,
                    obscureText: recovering,
                    decoration: InputDecoration(
                      labelText: recovering ? '我自己的恢复码' : '对方的邀请码',
                      prefixIcon: const Icon(Icons.key_rounded),
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                FilledButton.icon(
                  onPressed: saving ? null : submit,
                  icon: const Icon(Icons.rocket_launch_outlined),
                  label: Text(
                    saving
                        ? '正在连接…'
                        : recovering
                        ? '恢复并登录'
                        : joining
                        ? '加入这颗星球'
                        : '创建并获取邀请码',
                  ),
                ),
                if (recovering)
                  OutlinedButton.icon(
                    onPressed: saving
                        ? null
                        : () async {
                            final address = _serverInput.text.trim(),
                                code = _code.text.trim();
                            if (address.isEmpty || code.isEmpty) {
                              _notify(context, '先填写服务器地址和自己的恢复码');
                              return;
                            }
                            final store = _World.of(context);
                            setState(() => saving = true);
                            await _action(
                              context,
                              () => store.exportByRecovery(address, code),
                            );
                            if (mounted) setState(() => saving = false);
                          },
                    icon: const Icon(Icons.download_outlined),
                    label: const Text('取回我的归档（含已解绑）'),
                  ),
                TextButton(
                  onPressed: saving
                      ? null
                      : () => setState(() {
                          recovering = !recovering;
                          _code.clear();
                        }),
                  child: Text(recovering ? '返回创建或加入' : '换设备了？用恢复码登录'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Shell extends StatefulWidget {
  const _Shell({super.key});
  @override
  State<_Shell> createState() => _ShellState();
}

class _ShellState extends State<_Shell> {
  final chat = GlobalKey<_ChatState>();
  int tab = 0;
  @override
  Widget build(BuildContext context) {
    final store = _World.of(context);
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 8, 0),
              child: Row(
                children: [
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: _WalletBar(wallet: store.wallet),
                      ),
                    ),
                  ),
                  if (tab == 0)
                    AppSearchScope(
                      onSearch: (_) => chat.currentState?.search(),
                      child: const AppSearchButton(),
                    )
                  else
                    const AppSearchButton(),
                  _SettingsButton(
                    chat,
                    showChat: () => setState(() => tab = 0),
                  ),
                ],
              ),
            ),
            if (store.error.isNotEmpty)
              Material(
                color: const Color(0xFFFBE7CB),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Row(
                    children: [
                      const Icon(Icons.cloud_off_outlined, size: 18),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          store.error,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      TextButton(
                        onPressed: () => _action(context, store.refresh),
                        child: const Text('重试'),
                      ),
                    ],
                  ),
                ),
              ),
            Expanded(
              child: IndexedStack(
                index: tab,
                children: [
                  _PlayScopeHost(
                    child: _Chat(key: chat, foreground: tab == 0),
                  ),
                  const _Planet(),
                  _Timeline(foreground: tab == 2),
                  const _People(),
                ],
              ),
            ),
          ],
        ),
      ),
      bottomNavigationBar: DecoratedBox(
        decoration: const BoxDecoration(
          border: Border(top: BorderSide(color: _line)),
        ),
        child: NavigationBar(
          selectedIndex: tab,
          onDestinationSelected: (i) => setState(() => tab = i),
          destinations: const [
            NavigationDestination(
              icon: Icon(Icons.chat_bubble_outline_rounded),
              selectedIcon: Icon(Icons.chat_bubble_rounded),
              label: '聊天',
            ),
            NavigationDestination(
              icon: Icon(Icons.public_rounded),
              label: '星球',
            ),
            NavigationDestination(
              icon: Icon(Icons.auto_stories_outlined),
              selectedIcon: Icon(Icons.auto_stories_rounded),
              label: '记恋',
            ),
            NavigationDestination(
              icon: Icon(Icons.groups_outlined),
              selectedIcon: Icon(Icons.groups_rounded),
              label: 'NPC',
            ),
          ],
        ),
      ),
    );
  }
}

class _Brand extends StatelessWidget {
  const _Brand();
  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Transform.rotate(
        angle: -.3,
        child: const Icon(Icons.spa_rounded, color: _blue, size: 24),
      ),
      const SizedBox(width: 5),
      const Text(
        'Memowe',
        style: TextStyle(
          fontSize: 22,
          fontWeight: FontWeight.w900,
          letterSpacing: -.9,
          color: _ink,
        ),
      ),
    ],
  );
}

class _Heading extends StatelessWidget {
  const _Heading(this.text, {this.trailing});
  final String text;
  final Widget? trailing;
  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: Text(
          text,
          style: const TextStyle(
            fontSize: 26,
            height: 1.2,
            fontWeight: FontWeight.w800,
            color: _ink,
          ),
        ),
      ),
      ?trailing,
    ],
  );
}

class _Panel extends StatelessWidget {
  const _Panel({
    required this.child,
    this.color = Colors.white,
    this.onTap,
    this.pad = const EdgeInsets.all(16),
  });
  final Widget child;
  final Color color;
  final VoidCallback? onTap;
  final EdgeInsetsGeometry pad;
  @override
  Widget build(BuildContext context) => Material(
    color: color,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(20),
      side: const BorderSide(color: _line),
    ),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: onTap,
      child: Padding(padding: pad, child: child),
    ),
  );
}

class _Tag extends StatelessWidget {
  const _Tag(this.text, this.color);
  final String text;
  final Color color;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
    decoration: BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(20),
    ),
    child: Text(
      text,
      style: const TextStyle(
        fontSize: 12,
        color: _ink,
        fontWeight: FontWeight.w600,
      ),
    ),
  );
}

class _Empty extends StatelessWidget {
  const _Empty(this.title, this.hint, this.icon);
  final String title, hint;
  final IconData icon;
  @override
  Widget build(BuildContext context) => _Panel(
    child: Row(
      children: [
        DecoratedBox(
          decoration: const BoxDecoration(
            color: _lilac,
            shape: BoxShape.circle,
          ),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Icon(icon, color: _ink),
          ),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: 16,
                ),
              ),
              const SizedBox(height: 4),
              Text(hint, style: const TextStyle(color: _faded, height: 1.5)),
            ],
          ),
        ),
      ],
    ),
  );
}

class _SettingsButton extends StatelessWidget {
  const _SettingsButton(this.chat, {this.showChat});
  final GlobalKey<_ChatState> chat;
  final VoidCallback? showChat;

  @override
  Widget build(BuildContext context) => IconButton(
    key: const ValueKey('settings-entry'),
    tooltip: '设置',
    icon: const Icon(Icons.tune_rounded),
    onPressed: () async {
      final plugin = await _push<ChatPlugin>(context, const _Settings());
      if (plugin == null || !context.mounted) return;
      showChat?.call();
      final conversation = chat.currentContext;
      if (conversation != null) await plugin.open(conversation);
    },
  );
}

class _Settings extends StatelessWidget {
  const _Settings();

  Future<void> choosePlugin(BuildContext context) async {
    final chosen = await _chooseChatPlugin(context);
    if (chosen != null && context.mounted) Navigator.of(context).pop(chosen);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: SearchAppBar(title: const Text('设置')),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        _Panel(
          pad: const EdgeInsets.symmetric(vertical: 4),
          child: Column(
            children: [
              for (final (key, title, summary, icon, page) in const [
                (
                  'settings-pair',
                  '两人资料',
                  '成员形象与配对邀请',
                  Icons.people_outline,
                  _PairSettings(),
                ),
                (
                  'settings-chat',
                  '聊天与通知',
                  '共同 AI 名称、新消息推送',
                  Icons.chat_bubble_outline,
                  _ChatSettings(),
                ),
                (
                  'settings-account',
                  '账号与数据',
                  '服务器、导出与账号恢复',
                  Icons.manage_accounts_outlined,
                  _AccountSettings(),
                ),
              ])
                ListTile(
                  key: ValueKey(key),
                  leading: Icon(icon, color: _blue),
                  title: Text(title),
                  subtitle: Text(summary),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => _push<void>(context, page),
                ),
              ListTile(
                key: const ValueKey('chat-plugins-entry'),
                leading: const Icon(Icons.extension_outlined, color: _blue),
                title: const Text('聊天插件'),
                subtitle: const Text('打开双人互动，管理常用插件'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => choosePlugin(context),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

class _PairSettings extends StatelessWidget {
  const _PairSettings();

  @override
  Widget build(BuildContext context) {
    final store = _World.of(context);
    return Scaffold(
      appBar: SearchAppBar(title: const Text('两人资料')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          for (final member in store.members)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: _Avatar(member: member),
              title: Text(_str(member['name'])),
              subtitle: Text(
                '居民形象 · ${_artStatus(_subjectArt(store, 'resident', member['id'])?['status'])}',
              ),
              trailing: member['id'] == store.me['id']
                  ? const _Tag('我', _mint)
                  : null,
            ),
          if (store.invite?.isNotEmpty == true) const _InviteCard(),
        ],
      ),
    );
  }
}

class _ChatSettings extends StatelessWidget {
  const _ChatSettings();

  @override
  Widget build(BuildContext context) {
    final store = _World.of(context);
    return Scaffold(
      appBar: SearchAppBar(title: const Text('聊天与通知')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          ListTile(
            key: const ValueKey('settings-agent-name'),
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.auto_awesome_outlined, color: _blue),
            title: const Text('共同 AI 名称'),
            subtitle: Text(store.agentName),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => showDialog<void>(
              context: context,
              builder: (_) => _AgentNameDialog(store.agentName),
            ),
          ),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            title: const Text('新消息推送'),
            subtitle: Text(
              store.cloudNotificationError ??
                  (store.cloudNotificationsEnabled
                      ? (store.cloudNotificationsConfirmed
                            ? '已在这台手机开启'
                            : '等待服务器确认登记')
                      : (store.cloudCleanupPending
                            ? '已关闭，联网后完成注销'
                            : '仅在这台手机开启')),
            ),
            value: store.cloudNotificationsEnabled,
            onChanged: store.cloudNotificationBusy
                ? null
                : (on) =>
                      _action(context, () => store.setCloudNotifications(on)),
          ),
        ],
      ),
    );
  }
}

class _AccountSettings extends StatelessWidget {
  const _AccountSettings();

  @override
  Widget build(BuildContext context) {
    final store = _World.of(context);
    return Scaffold(
      appBar: SearchAppBar(title: const Text('账号与数据')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          _Panel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  '当前服务器',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 6),
                SelectableText(store.server),
                const SizedBox(height: 8),
                TextButton.icon(
                  onPressed: () => _action(context, store.refresh),
                  icon: const Icon(Icons.refresh),
                  label: const Text('同步最新内容'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          _Panel(
            onTap: () => _push(context, const _CollectionPage()),
            child: const Row(
              children: [
                Icon(Icons.collections_bookmark_outlined, color: _blue),
                SizedBox(width: 10),
                Expanded(
                  child: Text(
                    '我的收藏与导出',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
                Icon(Icons.chevron_right),
              ],
            ),
          ),
          const SizedBox(height: 12),
          if (store.recovery?.isNotEmpty == true)
            _Panel(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    '我的恢复码',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    '换设备时用它找回自己的身份。请私下保存。',
                    style: TextStyle(color: _faded),
                  ),
                  TextButton.icon(
                    onPressed: () => showDialog<void>(
                      context: context,
                      builder: (ctx) => AlertDialog(
                        title: const Text('我的恢复码'),
                        content: SelectableText(store.recovery ?? ''),
                        actions: [
                          TextButton(
                            onPressed: () async {
                              await Clipboard.setData(
                                ClipboardData(text: store.recovery ?? ''),
                              );
                              if (ctx.mounted) Navigator.pop(ctx);
                              if (context.mounted) _notify(context, '恢复码已复制');
                            },
                            child: const Text('复制'),
                          ),
                          TextButton(
                            onPressed: () => Navigator.pop(ctx),
                            child: const Text('关闭'),
                          ),
                        ],
                      ),
                    ),
                    icon: const Icon(Icons.key),
                    label: const Text('查看恢复码'),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 12),
          OutlinedButton(
            onPressed: () => _leave(context, store, false),
            child: const Text('退出本机登录'),
          ),
          TextButton(
            onPressed: () => _leave(context, store, true),
            child: const Text(
              '解除配对',
              style: TextStyle(color: Color(0xFFA84740)),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _leave(
    BuildContext context,
    MemoweStore store,
    bool unlink,
  ) async {
    final accepted = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(unlink ? '解除两人的配对？' : '退出这台设备？'),
        content: Text(
          unlink
              ? '解除后，两人将停止访问这段共同空间。'
              : '此操作会移除本机登录和未同步内容。请先保存自己的恢复码；已同步内容可在同一服务器找回。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('返回'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(unlink ? '解除配对' : '退出'),
          ),
        ],
      ),
    );
    if (accepted != true || !context.mounted) return;
    await _action(context, () async {
      if (unlink) {
        await store.disconnect();
      } else {
        await store.logout();
      }
      if (context.mounted) Navigator.of(context).popUntil((r) => r.isFirst);
    });
  }
}

class _InviteCard extends StatelessWidget {
  const _InviteCard();
  @override
  Widget build(BuildContext context) {
    final code = _World.of(context).invite ?? '';
    if (code.isEmpty) return const SizedBox.shrink();
    return _Panel(
      color: const Color(0xFFEEEAFB),
      pad: const EdgeInsets.fromLTRB(14, 8, 5, 8),
      child: Row(
        children: [
          const Icon(Icons.markunread_mailbox_outlined),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  '邀请另一位居民',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
                SelectableText(
                  code,
                  style: const TextStyle(letterSpacing: 1.2, color: _blue),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: '复制邀请码',
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: code));
              if (context.mounted) _notify(context, '邀请码已复制');
            },
            icon: const Icon(Icons.copy_rounded),
          ),
        ],
      ),
    );
  }
}
