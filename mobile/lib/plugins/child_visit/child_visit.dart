import 'dart:async';

// Use the same Material entry point across supported Flutter SDKs.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import '../../search_app_bar.dart';

part 'room.dart';

typedef ChildVisitRequest =
    Future<Map<String, dynamic>> Function(
      String method,
      String action,
      Map<String, dynamic>? body,
    );

class ChildVisitPage extends StatelessWidget {
  const ChildVisitPage({
    super.key,
    required this.request,
    required this.onEnabledChanged,
  });

  final ChildVisitRequest request;
  final ValueChanged<bool> onEnabledChanged;

  @override
  Widget build(BuildContext context) =>
      _ChildVisit(request: request, onEnabledChanged: onEnabledChanged);
}

class ChildVisitSlot extends StatelessWidget {
  const ChildVisitSlot({
    super.key,
    required this.request,
    required this.onOpen,
    required this.onEnabledChanged,
  });

  final ChildVisitRequest request;
  final VoidCallback onOpen;
  final ValueChanged<bool> onEnabledChanged;

  @override
  Widget build(BuildContext context) => _ChildVisit(
    request: request,
    onOpen: onOpen,
    onEnabledChanged: onEnabledChanged,
  );
}

class _VisitSnapshot {
  _VisitSnapshot(Map<String, dynamic> json)
    : enabled = json['enabled'] as bool,
      partnerEnabled = json['partner_enabled'] as bool,
      canInvite = json['can_invite'] == true,
      visit = json['enabled'] == true && json['partner_enabled'] == true
          ? json['visit'] as Map<String, dynamic>?
          : null;

  final bool enabled, partnerEnabled, canInvite;
  final Map<String, dynamic>? visit;
  String? get id => visit?['id'] as String?;
  bool get mine => visit?['my_accepted'] == true;
  bool get theirs => visit?['partner_accepted'] == true;
  bool get invited => visit?['status'] == 'invited';
  bool get active => visit?['status'] == 'active' && mine && theirs;
  DateTime? get expires =>
      DateTime.tryParse(visit?['expires_at'] as String? ?? '');
}

class _ChildVisit extends StatefulWidget {
  const _ChildVisit({
    required this.request,
    required this.onEnabledChanged,
    this.onOpen,
  });

  final ChildVisitRequest request;
  final ValueChanged<bool> onEnabledChanged;
  final VoidCallback? onOpen;

  @override
  State<_ChildVisit> createState() => _ChildVisitState();
}

class _ChildVisitState extends State<_ChildVisit> with WidgetsBindingObserver {
  _VisitSnapshot? snapshot;
  Timer? timer;
  int generation = 0, readTicket = 0;
  bool reading = false,
      requireRefresh = true,
      foreground = true,
      routeVisible = false;
  String? changing, readError, actionError;

  bool get isSlot => widget.onOpen != null;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    foreground = lifecycle == null || lifecycle == AppLifecycleState.resumed;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final visible =
        ModalRoute.of(context)?.isCurrent != false &&
        TickerMode.valuesOf(context).enabled;
    if (routeVisible == visible) return;
    routeVisible = visible;
    timer?.cancel();
    requireRefresh = true;
    generation++;
    readTicket++;
    reading = false;
    changing = null;
    if (visible && foreground) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && routeVisible && foreground) poll();
      });
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    timer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final resumed = state == AppLifecycleState.resumed;
    if (foreground == resumed) return;
    timer?.cancel();
    setState(() {
      foreground = resumed;
      requireRefresh = true;
      generation++;
      readTicket++;
      reading = false;
      changing = null;
    });
    if (resumed) poll();
  }

  void schedule() {
    timer?.cancel();
    if (!mounted || !foreground || !routeVisible) return;
    var delay = snapshot?.visit == null
        ? const Duration(seconds: 30)
        : const Duration(seconds: 5);
    final remaining = snapshot?.expires?.difference(DateTime.now());
    if (remaining != null && remaining > Duration.zero && remaining < delay) {
      delay = remaining;
    }
    timer = Timer(delay, poll);
  }

  void poll() {
    if (!mounted || !foreground || !routeVisible) return;
    if (!reading && (changing == null || changing == 'message')) {
      unawaited(refresh());
    } else {
      schedule();
    }
  }

  Future<void> refresh() async {
    if (reading || !foreground) return;
    final started = generation, ticket = ++readTicket;
    reading = true;
    if (snapshot?.expires?.isAfter(DateTime.now()) == false &&
        !requireRefresh) {
      setState(() => requireRefresh = true);
    }
    try {
      final next = _VisitSnapshot(
        await widget.request('GET', isSlot ? 'presence' : 'state', null),
      );
      if (mounted &&
          ticket == readTicket &&
          started == generation &&
          foreground) {
        adopt(next);
      }
    } catch (error) {
      if (mounted && ticket == readTicket && started == generation) {
        setState(() {
          requireRefresh = true;
          readError = error.toString();
        });
      }
    } finally {
      if (mounted && ticket == readTicket) {
        reading = false;
        schedule();
      }
    }
  }

  void adopt(_VisitSnapshot next) {
    final previous = snapshot;
    setState(() {
      if (changing == 'message' && next.id != previous?.id) {
        generation++;
        changing = null;
      }
      if (next.id != previous?.id) actionError = null;
      snapshot = next;
      readError = null;
      requireRefresh = false;
    });
    if (previous?.enabled != next.enabled && (!isSlot || !next.enabled)) {
      widget.onEnabledChanged(next.enabled);
    }
  }

  Future<bool> post(String action, Map<String, dynamic> body) async {
    final canInterrupt =
        changing == 'message' && (action == 'end' || action == 'preferences');
    if (!foreground || requireRefresh || (changing != null && !canInterrupt)) {
      return false;
    }
    var expected = ++generation;
    setState(() {
      changing = action;
      actionError = null;
    });
    try {
      final next = _VisitSnapshot(await widget.request('POST', action, body));
      if (!mounted || expected != generation || !foreground) return false;
      expected = ++generation;
      adopt(next);
      return true;
    } catch (error) {
      if (mounted && expected == generation && foreground) {
        setState(() {
          requireRefresh = true;
          actionError = error.toString();
        });
      }
      return false;
    } finally {
      if (mounted && expected == generation) {
        setState(() => changing = null);
        // A lost response can follow a successful write. Read the authority
        // before accepting another action or displaying the previous room.
        readTicket++;
        reading = false;
        poll();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = snapshot;
    final fresh =
        foreground &&
        !requireRefresh &&
        state != null &&
        state.expires?.isAfter(DateTime.now()) != false;
    if (isSlot) {
      if (!fresh || (!state.invited && !state.active)) {
        return const SizedBox.shrink();
      }
      return ListTile(
        dense: true,
        leading: Icon(
          state.active ? Icons.forum_outlined : Icons.doorbell_outlined,
        ),
        title: Text(state.active ? 'AI 小孩正在来访' : '小孩想来串个门'),
        subtitle: Text(
          state.active
              ? '打开三人聊天'
              : state.mine
              ? '等对方同意'
              : '查看这次邀请',
        ),
        trailing: const Icon(Icons.chevron_right),
        onTap: widget.onOpen,
      );
    }
    final room = state?.active == true;
    return Scaffold(
      appBar: SearchAppBar(
        title: const Text('小孩来访'),
        actions: [
          if (state?.enabled == true)
            IconButton(
              tooltip: '关闭插件',
              icon: const Icon(Icons.power_settings_new),
              onPressed: fresh && (changing == null || changing == 'message')
                  ? () => post('preferences', {'enabled': false})
                  : null,
            ),
        ],
      ),
      body: SafeArea(
        child: Stack(
          children: [
            if (state != null)
              Offstage(
                offstage: !fresh,
                child: Column(
                  children: [
                    if (actionError != null)
                      MaterialBanner(
                        content: Text(actionError!),
                        actions: [
                          IconButton(
                            tooltip: '关闭提示',
                            icon: const Icon(Icons.close),
                            onPressed: () => setState(() => actionError = null),
                          ),
                        ],
                      ),
                    Expanded(
                      child: room
                          ? _VisitRoom(
                              key: ValueKey(state.id),
                              visit: state.visit!,
                              changing: changing,
                              post: post,
                            )
                          : _lobby(state),
                    ),
                  ],
                ),
              ),
            if (!fresh)
              Center(
                child: readError == null
                    ? const CircularProgressIndicator()
                    : Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Text('暂时无法确认来访状态'),
                            const SizedBox(height: 8),
                            Text(readError!, textAlign: TextAlign.center),
                            TextButton(
                              onPressed: poll,
                              child: const Text('重试'),
                            ),
                          ],
                        ),
                      ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _lobby(_VisitSnapshot state) {
    final theme = Theme.of(context);
    final busy = changing != null;
    final (icon, title, detail) = !state.enabled
        ? (
            Icons.toys_outlined,
            '让小孩偶尔来敲门',
            '一个约五岁的 AI 小孩，偶尔想来找你们聊天。两人都开启插件后才会收到邀请，每次来访都要各自同意。',
          )
        : !state.partnerEnabled
        ? (Icons.door_back_door_outlined, '等对方开启来访', '对方也可以在聊天插件里打开「小孩来访」。')
        : state.invited
        ? (Icons.doorbell_outlined, '小孩想来串个门', '今天要一起聊一会儿吗？你们都点头后，AI 小孩才会进来。')
        : (
            Icons.door_front_door_outlined,
            '下次敲门时见',
            '小孩会不定时捎来邀请。想现在聊聊，也可以先发一张邀请。',
          );
    return ListView(
      padding: const EdgeInsets.fromLTRB(24, 32, 24, 32),
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: CircleAvatar(
            radius: 28,
            backgroundColor: theme.colorScheme.secondaryContainer,
            child: Icon(
              icon,
              size: 28,
              color: theme.colorScheme.onSecondaryContainer,
            ),
          ),
        ),
        const SizedBox(height: 20),
        Text(title, style: theme.textTheme.headlineSmall),
        const SizedBox(height: 10),
        Text(detail, style: theme.textTheme.bodyLarge),
        const SizedBox(height: 20),
        if (!state.enabled) ...[
          const Text('AI 只会读到本次来访房间里的发言。'),
          const SizedBox(height: 18),
          FilledButton(
            onPressed: busy
                ? null
                : () => post('preferences', {'enabled': true}),
            child: const Text('开启我的来访邀请'),
          ),
        ] else if (state.invited) ...[
          Text('我 · ${state.mine ? '已同意' : '待回应'}'),
          Text('对方 · ${state.theirs ? '已同意' : '待回应'}'),
          const SizedBox(height: 18),
          if (!state.mine)
            FilledButton(
              onPressed: busy
                  ? null
                  : () => post('decision', {
                      'visit_id': state.id,
                      'accept': true,
                    }),
              child: const Text('同意这次来访'),
            ),
          TextButton(
            onPressed: busy
                ? null
                : () =>
                      post('decision', {'visit_id': state.id, 'accept': false}),
            child: const Text('这次先不了'),
          ),
        ] else if (state.partnerEnabled && state.canInvite)
          OutlinedButton.icon(
            onPressed: busy ? null : () => post('invite', {}),
            icon: const Icon(Icons.mail_outline),
            label: const Text('现在发起邀请'),
          ),
      ],
    );
  }
}
