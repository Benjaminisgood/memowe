part of 'app.dart';

DateTime? _nextAnniversary(_Row item, DateTime today) {
  final origin = DateTime.tryParse(_str(item['date']));
  if (origin == null) return null;
  final day = DateUtils.dateOnly(today);
  if (item['annual'] != true) return origin.isBefore(day) ? null : origin;
  var year = math.max(day.year, origin.year);
  // A February 29 anniversary falls on its actual date in the next leap year.
  while (year <= 9999) {
    final candidate = DateTime(year, origin.month, origin.day);
    if (candidate.month == origin.month &&
        candidate.day == origin.day &&
        !candidate.isBefore(day)) {
      return candidate;
    }
    year++;
  }
  return null;
}

class _Anniversaries extends StatefulWidget {
  const _Anniversaries();
  @override
  State<_Anniversaries> createState() => _AnniversariesState();
}

class _AnniversariesState extends State<_Anniversaries> {
  bool switching = false;
  Future<void> _toggle(MemoweStore store, bool value) async {
    setState(() => switching = true);
    try {
      await _action(context, () => store.setAnniversaryReminders(value));
    } finally {
      if (mounted) setState(() => switching = false);
    }
  }

  Future<void> _delete(_Row item) async {
    final store = _World.of(context);
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删除这个纪念日？'),
        content: Text('“${_str(item['title'])}”将从你们的日历移除。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('保留'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (yes == true && mounted) {
      await _action(context, () => store.removeAnniversary(_str(item['id'])));
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = _World.of(context);
    final today = DateUtils.dateOnly(DateTime.now());
    final sorted = store.anniversaries.toList()
      ..sort((a, b) {
        final x = _nextAnniversary(a, today), y = _nextAnniversary(b, today);
        if (x == null && y == null) {
          return _str(b['date']).compareTo(_str(a['date']));
        }
        if (x == null) return 1;
        if (y == null) return -1;
        return x.compareTo(y);
      });
    return Scaffold(
      appBar: SearchAppBar(
        title: const Text('纪念日'),
        actions: [
          IconButton(
            tooltip: '添加纪念日',
            icon: const Icon(Icons.add),
            onPressed: () => _push<void>(context, const _AnniversaryEditor()),
          ),
        ],
      ),
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: store.refresh,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
            children: [
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('在本机提醒'),
                subtitle: const Text('按本机时间在当天上午 9 点提醒，伴侣可单独设置。'),
                value: store.anniversaryRemindersEnabled,
                onChanged: switching ? null : (v) => _toggle(store, v),
              ),
              if (store.anniversaryReminderError != null)
                Text(
                  store.anniversaryReminderError!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              const Divider(),
              if (sorted.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 32),
                  child: Column(
                    children: [
                      const Text(
                        '想一起记住哪一天？',
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 18,
                        ),
                      ),
                      const SizedBox(height: 12),
                      OutlinedButton.icon(
                        onPressed: () =>
                            _push<void>(context, const _AnniversaryEditor()),
                        icon: const Icon(Icons.add),
                        label: const Text('添加第一个纪念日'),
                      ),
                    ],
                  ),
                ),
              for (final item in sorted)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  onTap: () =>
                      _push<void>(context, _AnniversaryEditor(item: item)),
                  leading: Icon(
                    item['annual'] == true
                        ? Icons.autorenew_rounded
                        : Icons.event_outlined,
                    color: _blue,
                  ),
                  title: Text(_str(item['title'])),
                  subtitle: Text(_caption(item, today)),
                  trailing: PopupMenuButton<String>(
                    tooltip: '纪念日操作',
                    onSelected: (value) {
                      if (value == 'delete') {
                        _delete(item);
                      } else {
                        _push<void>(context, _AnniversaryEditor(item: item));
                      }
                    },
                    itemBuilder: (_) => const [
                      PopupMenuItem(value: 'edit', child: Text('编辑')),
                      PopupMenuItem(value: 'delete', child: Text('删除')),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  String _caption(_Row item, DateTime today) {
    final next = _nextAnniversary(item, today);
    final original = _dateLabel(item['date']);
    final repeat = item['annual'] == true ? '每年' : '一次';
    String? when;
    if (next != null) {
      final days = DateTime.utc(
        next.year,
        next.month,
        next.day,
      ).difference(DateTime.utc(today.year, today.month, today.day)).inDays;
      when = days == 0 ? '就是今天' : '还有 $days 天';
    }
    return [
      original,
      repeat,
      ?when,
      if (item['pending'] == true) '待同步',
    ].join(' · ');
  }
}

class _AnniversaryEditor extends StatefulWidget {
  const _AnniversaryEditor({this.item});
  final _Row? item;
  @override
  State<_AnniversaryEditor> createState() => _AnniversaryEditorState();
}

class _AnniversaryEditorState extends State<_AnniversaryEditor> {
  late final title = TextEditingController(text: _str(widget.item?['title']));
  late DateTime date =
      DateTime.tryParse(_str(widget.item?['date'])) ??
      DateUtils.dateOnly(DateTime.now());
  late bool annual = widget.item?['annual'] != false;
  bool saving = false;
  @override
  void dispose() {
    title.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (saving || title.text.trim().isEmpty) return;
    final store = _World.of(context);
    setState(() => saving = true);
    try {
      await store.saveAnniversary(
        title.text.trim(),
        _ymd(date),
        annual,
        id: widget.item?['id'] as String?,
      );
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        setState(() => saving = false);
        _notify(context, e.toString());
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: SearchAppBar(title: Text(widget.item == null ? '添加纪念日' : '编辑纪念日')),
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
        children: [
          TextField(
            controller: title,
            maxLength: 180,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
              labelText: '名称',
              hintText: '例如，第一次见面的日子',
            ),
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.calendar_today_outlined),
            title: const Text('日期'),
            subtitle: Text(_dateLabel(_ymd(date))),
            onTap: saving
                ? null
                : () async {
                    final chosen = await showDatePicker(
                      context: context,
                      initialDate: date,
                      firstDate: DateTime(math.min(1900, date.year)),
                      lastDate: DateTime(math.max(2150, date.year), 12, 31),
                      helpText: '选择纪念日',
                      cancelText: '取消',
                      confirmText: '确定',
                    );
                    if (chosen != null && mounted) {
                      setState(() => date = chosen);
                    }
                  },
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('每年重复'),
            value: annual,
            subtitle: (annual && date.month == 2 && date.day == 29)
                ? const Text('仅在闰年的 2 月 29 日提醒。')
                : null,
            onChanged: saving ? null : (v) => setState(() => annual = v),
          ),
          const SizedBox(height: 24),
          FilledButton(
            onPressed: saving || title.text.trim().isEmpty ? null : _save,
            child: Text(saving ? '保存中…' : '保存纪念日'),
          ),
        ],
      ),
    ),
  );
}
