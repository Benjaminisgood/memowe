part of '../../app.dart';

class _PlayDock extends StatefulWidget {
  const _PlayDock(this.store, this.installed, this.child);
  final MemoweStore store;
  final bool installed, child;
  @override
  State<_PlayDock> createState() => _PlayDockState();
}

class _PlayDockState extends State<_PlayDock> with WidgetsBindingObserver {
  final tracker = ChatTriggerTracker();
  _PlayChoice? choice;
  _Row overview = {}, detail = {};
  bool reading = false,
      again = false,
      writing = false,
      foreground = true,
      visible = false;
  int epoch = 0, selected = -1;
  String? version, error;
  Timer? timer;
  Map<String, dynamic> get plugins =>
      Map<String, dynamic>.from(overview['plugins'] ?? {});
  MemoweStore get store => widget.store;
  bool get live => mounted && visible && foreground;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final life = WidgetsBinding.instance.lifecycleState;
    foreground = life == null || life == AppLifecycleState.resumed;
  }

  @override
  void dispose() {
    timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void soon() {
    if (!live) return;
    timer?.cancel();
    timer = Timer(Duration.zero, refresh);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    choice = _PlayScope.of(context);
    final current = ModalRoute.isCurrentOf(context) != false;
    final changed = current != visible || selected != choice!.generation;
    if (selected != choice!.generation) {
      detail = {};
      error = null;
    }
    visible = current;
    selected = choice!.generation;
    if (changed) {
      epoch++;
      timer?.cancel();
      soon();
    }
  }

  @override
  void didUpdateWidget(_PlayDock old) {
    super.didUpdateWidget(old);
    if (version != store.snapshotVersion ||
        old.installed != widget.installed ||
        old.child != widget.child) {
      soon();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final resumed = state == AppLifecycleState.resumed;
    if (resumed == foreground) return;
    epoch++;
    setState(() {
      foreground = resumed;
      detail = {};
      overview = {};
    });
    timer?.cancel();
    soon();
  }

  Future<void> refresh() async {
    if (!live) return;
    if (reading || writing) {
      again = true;
      return;
    }
    reading = true;
    again = false;
    final run = epoch, kind = choice?.kind;
    final request = widget.installed ? store.bindChatPlugin('chat-play') : null;
    try {
      final meta = request == null
          ? <String, dynamic>{}
          : await request('GET', 'overview', null);
      if (!live || run != epoch) return;
      final flags = Map<String, dynamic>.from(meta['plugins'] ?? {});
      final local = store.messages;
      if (store.snapshotVersion != null) {
        await tracker.update(
          session: store.token,
          messages: local,
          overview: meta,
          childEnabled: widget.child,
          recognize: (ids) async => request == null
              ? []
              : _rows(
                  (await request('POST', 'recognize', {'ids': ids}))['matches'],
                ),
        );
      }
      if (!live || run != epoch) return;
      for (final plugin in _playEntries.keys) {
        if (request != null &&
            store.listensToChatPlugin(plugin) &&
            flags[plugin.name]?['enabled'] == false) {
          await store.setChatPluginListening(plugin, false);
          if (!live || run != epoch) return;
        }
      }
      _Row snapshot = {};
      if (kind != null &&
          request != null &&
          flags[kind]?['enabled'] == true &&
          flags[kind]?['partner_enabled'] == true &&
          choice!.expanded) {
        if (detail['kind'] == kind &&
            detail['revision'] == flags[kind]?['revision'] &&
            version == store.snapshotVersion) {
          snapshot = detail;
        } else {
          snapshot = await request('POST', 'state', {'kind': kind});
        }
      }
      if (!live || run != epoch) return;
      setState(() {
        overview = meta;
        detail = snapshot;
        version = store.snapshotVersion;
        error = null;
      });
      if (kind != null && flags[kind]?['enabled'] != true) choice?.close();
    } catch (e) {
      if (live && run == epoch) {
        setState(() {
          overview = {};
          detail = {};
          error = e.toString();
        });
        if (e is ApiFailure && e.status == 404 && widget.installed) {
          for (final p
              in _playEntries.keys.where(store.listensToChatPlugin).toList()) {
            await store.setChatPluginListening(p, false);
          }
        }
      }
    } finally {
      reading = false;
      if (live) {
        timer?.cancel();
        timer = Timer(
          again || run != epoch ? Duration.zero : const Duration(seconds: 4),
          refresh,
        );
      }
    }
  }

  Future<void> change(
    String kind,
    int revision,
    String action,
    _Row fields,
  ) async {
    if (writing) return;
    final target = choice!.generation;
    setState(() {
      writing = true;
      error = null;
    });
    epoch++;
    try {
      final result = await store.bindChatPlugin('chat-play')('POST', 'change', {
        'kind': kind,
        'revision': revision,
        'action': action,
        'data': fields,
      });
      if (mounted && choice!.generation == target && foreground) {
        setState(() => detail = result);
      }
    } catch (e) {
      if (mounted) {
        _notify(context, e.toString());
        setState(() => detail = {});
      }
      // The code editor and audio interaction keep their draft on a rejected edit.
      if (kind == 'code' && ['add', 'edit', 'tap'].contains(action)) rethrow;
    } finally {
      if (mounted) {
        setState(() => writing = false);
        soon();
      }
    }
  }

  Widget panel(String kind) {
    final sourceRows = store.messages
        .where(_canSelectForChatPlugin)
        .map((m) => {...m, 'mine': m['author_id'] == store.me['id']})
        .toList();
    final rev = detail['revision'] as int;
    final current = detail['state'] as Map<String, dynamic>;
    final play = PlayContext(
      kind: kind,
      state: current,
      slot: store.me['slot'] as int? ?? 1,
      busy: writing,
      source: _withId(sourceRows, choice!.source),
      messages: sourceRows,
      start: (data) => change(kind, rev, 'start', data),
      act: (action, data) => change(kind, rev, action, data),
      plan: (title) => _editActivity(context, initialTitle: title),
      jumpToMessage: (id) => _showPlaySource(context, id),
      stickers: store.stickers.where((s) => s['pending'] != true).toList(),
      sticker: (id) => _ChatStickerArt(
        _withId(store.stickers, id) ??
            {'id': id, 'caption': '双人表情', 'style': 'hug'},
      ),
      saveSticker: store.saveDrawingSticker,
      recordSound: () => _recordPlaySound(context),
      playSound: (bytes) => _playSound(context, bytes),
      readSound: (id) async => base64Decode(
        (await store.bindChatPlugin('chat-play')('POST', 'sound', {
              'code_id': id,
            }))['audio']
            as String,
      ),
    );
    return switch (kind) {
      'dinner' || 'guess' => picksPanel(play),
      'listen' || 'wishes' => wishesPanel(play),
      _ => artPanel(play),
    };
  }

  @override
  Widget build(BuildContext context) {
    if (!foreground) return const SizedBox.shrink();
    final selected = choice?.kind, expanded = choice?.expanded == true;
    final shown = selected != null ? ChatPlugin.values.byName(selected) : null;
    final local = store.messages;
    final hints = tracker.hints.where((h) => _canShowHint(h, local)).toList();
    final chips = <Widget>[];
    void chip(String title, VoidCallback tap, {VoidCallback? remove}) {
      chips.add(
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 3),
          child: InputChip(
            label: Text(title),
            onPressed: tap,
            onDeleted: remove,
            visualDensity: VisualDensity.compact,
          ),
        ),
      );
    }

    for (final h in hints) {
      final isChild = h.kind == 'child';
      final name = isChild ? '邀请小孩' : ChatPlugin.values.byName(h.kind).label;
      chip(
        h.intent == 'draw'
            ? '从愿望罐抽一个'
            : h.kind == 'dinner'
            ? '一起选吃什么'
            : name,
        () {
          setState(() => tracker.dismiss(h));
          if (isChild) {
            _openChildVisit(context);
          } else {
            choice!.open(h.kind, h.id);
          }
        },
        remove: () => setState(() => tracker.dismiss(h)),
      );
    }
    for (final entry in plugins.entries) {
      final p = entry.value;
      if (entry.key == selected ||
          p['enabled'] != true ||
          p['partner_enabled'] != true ||
          p['active'] != true ||
          ['code', 'wishes'].contains(entry.key)) {
        continue;
      }
      final plugin = ChatPlugin.values.byName(entry.key);
      chip(
        p['acknowledged'] == true ? '我在' : plugin.label,
        () => choice!.open(entry.key),
      );
    }
    if (chips.isEmpty && shown == null) return const SizedBox.shrink();
    final title =
        selected == 'listen' && plugins[selected]?['acknowledged'] == true
        ? '我在'
        : shown?.label ?? '';
    return Material(
      color: Theme.of(context).colorScheme.surfaceContainerLow,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!expanded && chips.isNotEmpty)
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(children: chips),
            ),
          if (shown != null) ...[
            SizedBox(
              height: 38,
              child: Row(
                children: [
                  const SizedBox(width: 12),
                  Icon(shown.icon, size: 18),
                  Expanded(
                    child: TextButton(
                      onPressed: expanded
                          ? choice!.collapse
                          : () => choice!.open(selected!, choice!.source),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Text(title),
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: expanded ? '收起面板' : '展开面板',
                    onPressed: expanded
                        ? choice!.collapse
                        : () => choice!.open(selected!, choice!.source),
                    icon: Icon(
                      expanded ? Icons.expand_more : Icons.expand_less,
                      size: 18,
                    ),
                  ),
                  IconButton(
                    tooltip: '移开面板',
                    onPressed: choice!.close,
                    icon: const Icon(Icons.close, size: 18),
                  ),
                ],
              ),
            ),
            if (expanded)
              Flexible(
                child: SingleChildScrollView(
                  key: ValueKey(selected),
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                  child: error != null
                      ? TextButton(
                          onPressed: soon,
                          child: Text('重新连接 · $error'),
                        )
                      : detail['kind'] == selected
                      ? panel(selected!)
                      : plugins[selected]?['partner_enabled'] == false
                      ? const Text('等对方开启这个插件后就能一起玩。')
                      : const LinearProgressIndicator(),
                ),
              ),
          ],
        ],
      ),
    );
  }

  bool _canShowHint(ChatTriggerHint h, List<_Row> messages) {
    if (h.kind == 'child'
        ? !widget.child
        : plugins[h.kind]?['enabled'] != true ||
              plugins[h.kind]?['partner_enabled'] != true) {
      return false;
    }
    final row = _withId(messages, h.id);
    return row != null && _canSelectForChatPlugin(row);
  }
}
