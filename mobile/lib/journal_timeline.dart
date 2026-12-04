part of 'app.dart';

class _Timeline extends StatefulWidget {
  const _Timeline({required this.foreground});
  final bool foreground;
  @override
  State<_Timeline> createState() => _TimelineState();
}

class _TimelineState extends State<_Timeline> with WidgetsBindingObserver {
  DateTime? date;
  String? privateError;
  bool loadingPrivate = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.foreground) scheduleRefresh();
  }

  @override
  void didUpdateWidget(_Timeline oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.foreground && widget.foreground) scheduleRefresh();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (widget.foreground && state == AppLifecycleState.resumed) {
      scheduleRefresh();
    }
  }

  void scheduleRefresh() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (mounted && widget.foreground) unawaited(refreshPrivate());
  });

  Future<void> refreshPrivate() async {
    if (loadingPrivate) return;
    loadingPrivate = true;
    String? failure;
    try {
      await _World.of(context).refreshPrivateJournals();
    } catch (_) {
      failure = '暂时无法同步秘密手记';
    } finally {
      loadingPrivate = false;
      if (mounted && privateError != failure) {
        setState(() => privateError = failure);
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final store = _World.of(context);
    final day = date == null ? null : _ymd(date!);
    final entries =
        [
            ...store.activities,
            ...store.privateJournals,
          ].where((entry) => day == null || entry['date'] == day).toList()
          ..sort((a, b) {
            final dates = _str(b['date']).compareTo(_str(a['date']));
            if (dates != 0) return dates;
            final created = _str(
              b['created_at'],
            ).compareTo(_str(a['created_at']));
            return created != 0
                ? created
                : _str(b['id']).compareTo(_str(a['id']));
          });
    return RefreshIndicator(
      onRefresh: () async {
        await Future.wait([store.refresh(), refreshPrivate()]);
      },
      child: ListView.builder(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(18, 10, 18, 28),
        itemCount: 1 + entries.length,
        itemBuilder: (context, index) {
          if (index > 0) return _JournalPreview(entries[index - 1]);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _Heading(
                '记恋',
                trailing: IconButton.filled(
                  tooltip: '写手记',
                  icon: const Icon(Icons.edit_note_rounded),
                  onPressed: () => _writeJournal(context, date: date),
                ),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                children: [
                  TextButton.icon(
                    icon: const Icon(Icons.calendar_month_outlined, size: 18),
                    label: Text(date == null ? '按日期查看' : _dateLabel(day)),
                    onPressed: () async {
                      final value = await _chooseDate(context, date);
                      if (mounted && value != null) {
                        setState(() => date = value);
                      }
                    },
                  ),
                  if (date != null)
                    IconButton(
                      tooltip: '显示所有日期',
                      icon: const Icon(Icons.close, size: 18),
                      onPressed: () => setState(() => date = null),
                    ),
                  TextButton.icon(
                    icon: const Icon(Icons.cake_outlined, size: 18),
                    label: const Text('纪念日'),
                    onPressed: () =>
                        _push<void>(context, const _Anniversaries()),
                  ),
                ],
              ),
              if (privateError != null)
                TextButton.icon(
                  icon: const Icon(Icons.refresh, size: 18),
                  label: Text('$privateError，点此重试'),
                  onPressed: refreshPrivate,
                ),
              const SizedBox(height: 12),
              if (entries.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 36),
                  child: Center(
                    child: Text(
                      day == null ? '还没有手记' : '这一天还没有手记',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _JournalPreview extends StatelessWidget {
  const _JournalPreview(this.entry);
  final _Row entry;

  @override
  Widget build(BuildContext context) {
    final secret = entry['visibility'] == 'private';
    final id = _str(entry['id']);
    final body = _str(entry['body']).trim();
    final note = body.isNotEmpty
        ? body
        : _rows(entry['contributions'])
                  .map((line) => _str(line['text']).trim())
                  .where((s) => s.isNotEmpty)
                  .firstOrNull ??
              '';
    final title = _str(entry['title']);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: _Panel(
        onTap: () => _push<void>(
          context,
          secret ? _PrivateJournalReader(id) : _ActivityDetail(id),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    _dateLabel(entry['date']),
                    style: const TextStyle(color: _faded, fontSize: 13),
                  ),
                ),
                Icon(
                  secret ? Icons.lock_outline : Icons.people_outline,
                  size: 15,
                  color: _faded,
                ),
                const SizedBox(width: 4),
                Text(
                  secret ? '仅自己可见' : '两人可见',
                  style: const TextStyle(color: _faded, fontSize: 12),
                ),
              ],
            ),
            const SizedBox(height: 9),
            Text(
              title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontWeight: FontWeight.w700,
                fontSize: 20,
                color: _ink,
                height: 1.3,
              ),
            ),
            if (note.isNotEmpty && note != title) ...[
              const SizedBox(height: 7),
              Text(
                note,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: _ink, fontSize: 15, height: 1.5),
              ),
            ],
            if (entry['pending'] == true)
              const Padding(
                padding: EdgeInsets.only(top: 6),
                child: Text(
                  '待同步',
                  style: TextStyle(color: _faded, fontSize: 12),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _PrivateJournalReader extends StatelessWidget {
  const _PrivateJournalReader(this.id);
  final String id;

  @override
  Widget build(BuildContext context) {
    final store = _World.of(context);
    final entry = _withId(store.privateJournals, id);
    return Scaffold(
      appBar: SearchAppBar(
        title: const Text('手记'),
        actions: [
          if (entry != null) ...[
            IconButton(
              tooltip: '编辑手记',
              onPressed: () => _writeJournal(context, entry: entry),
              icon: const Icon(Icons.edit_outlined),
            ),
            IconButton(
              tooltip: '删除手记',
              icon: const Icon(Icons.delete_outline),
              onPressed: () async {
                if (!await _confirm(context, '删除这篇秘密手记？', '删除后无法恢复。') ||
                    !context.mounted) {
                  return;
                }
                await _action(context, () async {
                  await store.deletePrivateJournal(id);
                  if (context.mounted) Navigator.pop(context);
                });
              },
            ),
          ],
        ],
      ),
      body: entry == null
          ? const Center(child: Text('这篇手记已无法查看'))
          : SafeArea(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(22, 12, 22, 32),
                children: [
                  Row(
                    children: [
                      const Icon(Icons.lock_outline, size: 16, color: _faded),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          '仅自己可见 · ${_dateLabel(entry['date'])}',
                          style: const TextStyle(color: _faded),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  _Heading(_str(entry['title'])),
                  const SizedBox(height: 16),
                  SelectableText(
                    _str(entry['body']),
                    style: const TextStyle(
                      fontSize: 18,
                      height: 1.6,
                      color: _ink,
                    ),
                  ),
                  if (_strings(entry['places']).isNotEmpty ||
                      _rows(entry['people']).isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 24),
                      child: Wrap(
                        spacing: 12,
                        runSpacing: 6,
                        children: [
                          for (final place in _strings(entry['places']))
                            Text(place, style: const TextStyle(color: _faded)),
                          for (final person in _rows(entry['people']))
                            Text(
                              _str(person['name']),
                              style: const TextStyle(color: _faded),
                            ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
    );
  }
}
