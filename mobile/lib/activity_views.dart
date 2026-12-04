part of 'app.dart';

class _SectionHeading extends StatelessWidget {
  const _SectionHeading(this.text, {this.action, this.onTap});
  final String text;
  final String? action;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: Text(
          text,
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
        ),
      ),
      if (action != null) TextButton(onPressed: onTap, child: Text(action!)),
    ],
  );
}

Future<void> _editActivity(
  BuildContext context, {
  _Row? activity,
  _Row? source,
  _Row? parent,
  String? initialTitle,
  String? place,
  _Row? person,
  DateTime? date,
}) async {
  final id = await _push<String>(
    context,
    _ActivityForm(
      activity: activity,
      source: source,
      parent: parent,
      initialTitle: initialTitle,
      place: place,
      person: person,
      date: date,
    ),
  );
  if (context.mounted && id != null && activity == null) {
    await _push<void>(context, _ActivityDetail(id));
  }
}

Future<DateTime?> _chooseDate(BuildContext context, DateTime? initial) {
  final now = DateTime.now(), chosen = initial ?? now;
  return showDatePicker(
    context: context,
    initialDate: chosen,
    firstDate: DateTime(math.min(1900, chosen.year)),
    lastDate: DateTime(math.max(2150, chosen.year), 12, 31),
    helpText: '选择日期',
    cancelText: '取消',
    confirmText: '确定',
  );
}

class _ActivityTile extends StatelessWidget {
  const _ActivityTile(this.activity);
  final _Row activity;
  @override
  Widget build(BuildContext context) {
    final date = DateTime.tryParse(_str(activity['date']));
    return Padding(
      padding: const EdgeInsets.only(bottom: 9),
      child: _Panel(
        onTap: () => _push(context, _ActivityDetail(_str(activity['id']))),
        pad: const EdgeInsets.all(12),
        child: Row(
          children: [
            Container(
              width: 50,
              padding: const EdgeInsets.symmetric(vertical: 6),
              decoration: BoxDecoration(
                color: activity['status'] == 'done'
                    ? const Color(0xFFE1F3E4)
                    : const Color(0xFFF1EDFA),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                children: [
                  Text(
                    date == null ? '日期' : '${date.month} 月',
                    style: const TextStyle(fontSize: 11, color: _faded),
                  ),
                  Text(
                    date == null ? '待定' : '${date.day}',
                    style: const TextStyle(
                      fontSize: 19,
                      fontWeight: FontWeight.w800,
                      color: _ink,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _str(activity['title']),
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    [
                      _status(activity['status']),
                      if (activity['pending'] == true) '待同步',
                      ..._strings(activity['places']),
                    ].join(' · '),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: _faded, fontSize: 12),
                  ),
                ],
              ),
            ),
            const Icon(Icons.chevron_right_rounded),
          ],
        ),
      ),
    );
  }
}

class _ContextPage extends StatelessWidget {
  const _ContextPage({required this.label, required this.place});
  final String label;
  final bool place;
  @override
  Widget build(BuildContext context) {
    final store = _World.of(context);
    if (!place) return _NpcDetail(personName: label);
    final activities = store.activities
        .where((a) => _strings(a['places']).contains(label))
        .toList();
    return Scaffold(
      appBar: SearchAppBar(title: const Text('地点足迹')),
      body: ListView(
        padding: const EdgeInsets.all(18),
        children: [
          _Heading(label),
          const SizedBox(height: 10),
          FilledButton.icon(
            onPressed: () => _editActivity(context, place: label),
            icon: const Icon(Icons.event_available_outlined),
            label: const Text('约在这里'),
          ),
          const SizedBox(height: 18),
          _SectionHeading('相关记录 · ${activities.length}'),
          const SizedBox(height: 8),
          for (final a in activities) _ActivityTile(a),
        ],
      ),
    );
  }
}

class _ActivityForm extends StatefulWidget {
  const _ActivityForm({
    this.activity,
    this.source,
    this.parent,
    this.initialTitle,
    this.place,
    this.person,
    this.date,
  });
  final _Row? activity, source, parent, person;
  final String? place, initialTitle;
  final DateTime? date;
  @override
  State<_ActivityForm> createState() => _ActivityFormState();
}

class _ActivityFormState extends State<_ActivityForm> {
  late final TextEditingController title;
  late final TextEditingController timeNote;
  final placeInput = TextEditingController(),
      personInput = TextEditingController();
  late List<String> places;
  final pins = <String, _Row>{};
  late List<_Row> people;
  late String status;
  DateTime? date;
  bool saving = false;
  @override
  void initState() {
    super.initState();
    final original = widget.activity ?? widget.parent;
    title = TextEditingController(
      text: _str(
        original?['title'] ?? widget.initialTitle ?? widget.source?['text'],
      ).characters.take(180).toString(),
    );
    status = _str(widget.activity?['status'] ?? 'planned');
    timeNote = TextEditingController(text: _str(widget.activity?['time_note']));
    date = widget.date ?? DateTime.tryParse(_str(widget.activity?['date']));
    places = {
      ..._strings(original?['places']),
      if (widget.place != null) widget.place!,
    }.toList();
    if (widget.activity == null && original?['locations'] is Map) {
      for (final e in (original!['locations'] as Map).entries) {
        pins[_str(e.key)] = {'location_id': e.value};
      }
    }
    people = [
      ..._rows(original?['people']),
      if (widget.person != null) widget.person!,
    ];
  }

  @override
  void dispose() {
    title.dispose();
    timeNote.dispose();
    placeInput.dispose();
    personInput.dispose();
    super.dispose();
  }

  void addPlace() {
    final v = placeInput.text.trim();
    if (v.isNotEmpty && !places.contains(v)) places.add(v);
    placeInput.clear();
  }

  void addPerson() {
    final name = personInput.text.trim();
    if (name.isNotEmpty && !people.any((p) => p['name'] == name)) {
      people.add({'name': name});
    }
    personInput.clear();
  }

  Future<void> save() async {
    if (title.text.trim().isEmpty) {
      _notify(context, '请填写标题');
      return;
    }
    if (status == 'done' && date == null) {
      _notify(context, '请为已经发生的活动选择日期');
      return;
    }
    final store = _World.of(context);
    setState(() {
      saving = true;
      addPlace();
      addPerson();
    });
    for (final label in places) {
      if (pins.containsKey(label) ||
          widget.activity?['locations']?[label] != null) {
        continue;
      }
      final known = store.mapLocations.where((place) => place['name'] == label);
      if (known.length == 1) pins[label] = {'location_id': known.single['id']};
    }
    final payload = <String, dynamic>{
      'title': title.text.trim(),
      'status': status,
      'date': date == null ? null : _ymd(date!),
      'time_note': status == 'planned' ? timeNote.text.trim() : '',
      'places': places,
      if (pins.isNotEmpty)
        'location_pins': [
          for (final e in pins.entries)
            if (places.contains(e.key))
              {'place': e.key, ...(Map.of(e.value)..remove('label'))},
        ],
      'people': [
        for (final p in people)
          {'name': p['name'], if (p['role'] != null) 'role': p['role']},
      ],
      if (widget.source != null) 'source_id': widget.source!['id'],
      if (widget.parent != null) 'parent_id': widget.parent!['id'],
    };
    await _action(context, () async {
      final id = await store.saveActivity(
        payload,
        activityId: widget.activity?['id']?.toString(),
      );
      if (widget.activity == null) {
        try {
          await store.send('', activityId: id);
        } catch (_) {
          if (mounted) _notify(context, '活动已保存，稍后可在详情页发到聊天。');
        }
      }
      if (mounted) Navigator.pop(context, id);
    });
    if (mounted) setState(() => saving = false);
  }

  @override
  Widget build(BuildContext context) {
    final from = widget.parent;
    return Scaffold(
      appBar: SearchAppBar(
        title: Text(
          widget.activity != null
              ? '编辑约定'
              : from != null
              ? '再约一次'
              : '新建约定',
        ),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(18, 10, 18, 28),
          children: [
            if (from != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(
                  '续自「${from['title']}」',
                  style: const TextStyle(color: _blue),
                ),
              ),
            if (widget.source != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(
                  '来自聊天 · ${widget.source!['text']}',
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: _faded),
                ),
              ),
            TextField(
              controller: title,
              maxLength: 180,
              decoration: const InputDecoration(
                labelText: '标题',
                hintText: '周末在家一起煮面',
              ),
            ),
            const SizedBox(height: 12),
            _Panel(
              pad: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
              child: Row(
                children: [
                  const Icon(Icons.today_rounded),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextButton(
                      onPressed: () async {
                        final d = await _chooseDate(context, date);
                        if (mounted && d != null) setState(() => date = d);
                      },
                      child: Text(
                        date == null ? '选择日期' : _dateLabel(_ymd(date!)),
                      ),
                    ),
                  ),
                  if (date != null)
                    IconButton(
                      tooltip: '清除日期',
                      onPressed: () => setState(() => date = null),
                      icon: const Icon(Icons.clear_rounded),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 20),
            if (status == 'planned') ...[
              TextField(
                controller: timeNote,
                maxLength: 40,
                decoration: const InputDecoration(
                  labelText: '约定时间（选填）',
                  hintText: '例如 下午 或 15:30',
                ),
              ),
              const SizedBox(height: 12),
            ],
            const _SectionHeading('地点'),
            const SizedBox(height: 5),
            if (places.isNotEmpty)
              Wrap(
                spacing: 5,
                children: [
                  for (final p in places)
                    InputChip(
                      label: Text(p),
                      avatar: Icon(
                        pins.containsKey(p) ||
                                widget.activity?['locations']?[p] != null
                            ? Icons.pin_drop
                            : Icons.add_location_alt_outlined,
                        size: 17,
                      ),
                      onPressed: () async {
                        final value = await _pickPlace(
                          context,
                          p,
                          initial:
                              pins[p] ??
                              _existingPin(
                                _World.of(context),
                                widget.activity ?? widget.parent,
                                p,
                              ),
                        );
                        if (mounted && value != null) {
                          setState(() => pins[p] = value);
                        }
                      },
                      onDeleted: () => setState(() {
                        places.remove(p);
                        pins.remove(p);
                      }),
                    ),
                ],
              ),
            TextField(
              controller: placeInput,
              maxLength: 100,
              onSubmitted: (_) => setState(addPlace),
              decoration: InputDecoration(
                counterText: '',
                hintText: '店名、城市或家里的厨房',
                suffixIcon: IconButton(
                  tooltip: '添加这个地点',
                  onPressed: () => setState(addPlace),
                  icon: const Icon(Icons.add_rounded),
                ),
              ),
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                icon: const Icon(Icons.add_location_alt_outlined),
                label: const Text('选择星球上的地点'),
                onPressed: () async {
                  final label = placeInput.text.trim();
                  final pin = await _pickPlace(context, label);
                  if (!mounted || pin == null) return;
                  final name = _str(pin.remove('label'));
                  final key = name.isEmpty ? label : name;
                  if (key.isNotEmpty) {
                    setState(() {
                      if (!places.contains(key)) places.add(key);
                      pins[key] = pin;
                      placeInput.clear();
                    });
                  }
                },
              ),
            ),
            const SizedBox(height: 20),
            const _SectionHeading('相关人物'),
            const SizedBox(height: 5),
            if (people.isNotEmpty)
              Wrap(
                spacing: 5,
                children: [
                  for (final name in {for (final p in people) _str(p['name'])})
                    InputChip(
                      label: Text(name),
                      onDeleted: () => setState(
                        () => people.removeWhere((p) => p['name'] == name),
                      ),
                    ),
                ],
              ),
            TextField(
              controller: personInput,
              maxLength: 60,
              onSubmitted: (_) => setState(addPerson),
              decoration: InputDecoration(
                counterText: '',
                hintText: '朋友或家人的称呼',
                suffixIcon: IconButton(
                  tooltip: '添加这个人',
                  onPressed: () => setState(addPerson),
                  icon: const Icon(Icons.person_add_alt_rounded),
                ),
              ),
            ),
            const SizedBox(height: 22),
            FilledButton.icon(
              onPressed: saving ? null : save,
              icon: const Icon(Icons.check_rounded),
              label: Text(saving ? '正在保存…' : '保存约定'),
            ),
          ],
        ),
      ),
    );
  }
}

class _ActivityDetail extends StatefulWidget {
  const _ActivityDetail(this.id);
  final String id;
  @override
  State<_ActivityDetail> createState() => _ActivityDetailState();
}

class _ActivityDetailState extends State<_ActivityDetail> {
  final input = TextEditingController();
  String? asset;
  bool working = false, showOriginal = false;
  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  Future<void> commit() async {
    final store = _World.of(context);
    if (input.text.trim().isEmpty && asset == null) {
      _notify(context, '写下一句话，或选择一份真实资料');
      return;
    }
    setState(() => working = true);
    await _action(context, () async {
      await store.contribute(widget.id, input.text.trim(), assetId: asset);
      if (mounted) {
        input.clear();
        setState(() => asset = null);
        _notify(context, '你的视角已保存');
      }
    });
    if (mounted) setState(() => working = false);
  }

  Future<void> retract(_Row contribution) async {
    if (!await _confirm(
          context,
          '撤回我的这份记录？',
          contribution['from_memory_card'] == true
              ? '这句话也会从原来的双人回忆卡移除。'
              : '活动和对方独立留下的内容仍可保留。',
        ) ||
        !mounted) {
      return;
    }
    final store = _World.of(context);
    await _action(
      context,
      () => store.retractContribution(widget.id, _str(contribution['id'])),
    );
  }

  Future<void> attach(String kind) async {
    final store = _World.of(context);
    setState(() => working = true);
    await _action(context, () async {
      final id = await store.pickAsset(kind, context: context);
      if (mounted && id != null) setState(() => asset = id);
    });
    if (mounted) setState(() => working = false);
  }

  @override
  Widget build(BuildContext context) {
    final store = _World.of(context), a = _withId(store.activities, widget.id);
    if (a == null) {
      return Scaffold(
        appBar: SearchAppBar(),
        body: const Center(child: Text('此活动已无法查看')),
      );
    }
    final contributions = _rows(a['contributions']),
        people = _rows(a['people']),
        places = _strings(a['places']);
    final participants = contributions
        .map((c) => c['author_id'])
        .toSet()
        .length;
    final art = _subjectArt(store, 'scene', widget.id),
        parent = _withId(store.activities, a['parent_id']);
    final next = store.activities.where((c) => c['parent_id'] == widget.id);
    final isAuthor = a['author_id'] == store.me['id'];
    final related = _withId(store.messages, a['source_id']);
    final journal = a['status'] == 'journal';
    return Scaffold(
      appBar: SearchAppBar(
        title: Text(journal ? '手记' : '约定'),
        actions: [
          IconButton(
            tooltip: journal ? '编辑手记' : '编辑约定',
            onPressed: () => journal
                ? _writeJournal(context, entry: a)
                : _editActivity(context, activity: a),
            icon: const Icon(Icons.edit_outlined),
          ),
          if (isAuthor)
            IconButton(
              tooltip: journal ? '撤回手记' : '撤回约定',
              onPressed: () async {
                if (await _confirm(
                      context,
                      journal ? '撤回这篇手记？' : '撤回这份约定？',
                      '这份记录会从双方的记恋及关联位置移除。',
                    ) &&
                    context.mounted) {
                  await _action(context, () async {
                    await store.retractActivity(widget.id);
                    if (context.mounted) Navigator.pop(context);
                  });
                }
              },
              icon: const Icon(Icons.delete_outline),
            ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(18, 10, 18, 28),
          children: [
            _Heading(_str(a['title'])),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                if (journal)
                  const _Tag('两人可见', Color(0xFFF1EBE2))
                else
                  _Tag(_status(a['status']), _statusColor(a['status'])),
                _Tag(_dateLabel(a['date']), const Color(0xFFF1EBE2)),
                if (_str(a['time_note']).isNotEmpty)
                  _Tag(_str(a['time_note']), const Color(0xFFF1EBE2)),
              ],
            ),
            if (_str(a['body']).isNotEmpty) ...[
              const SizedBox(height: 20),
              SelectableText(
                _str(a['body']),
                style: const TextStyle(fontSize: 18, height: 1.6, color: _ink),
              ),
              const SizedBox(height: 16),
            ],
            if (places.isNotEmpty || people.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Wrap(
                  spacing: 7,
                  runSpacing: 4,
                  children: [
                    for (final p in places)
                      ActionChip(
                        avatar: const Icon(
                          Icons.location_on_outlined,
                          size: 15,
                        ),
                        label: Text(p),
                        onPressed: () =>
                            _push(context, _ContextPage(label: p, place: true)),
                      ),
                    for (final name in {
                      for (final p in people) _str(p['name']),
                    })
                      ActionChip(
                        avatar: const Icon(Icons.person_outline, size: 16),
                        label: Text(name),
                        onPressed: () => _push(
                          context,
                          _ContextPage(label: name, place: false),
                        ),
                      ),
                  ],
                ),
              ),
            if (places.isNotEmpty) ...[
              const SizedBox(height: 8),
              for (final p in places)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    icon: const Icon(Icons.add_location_alt_outlined, size: 19),
                    label: Text(
                      a['locations']?[p] != null ? '查看或调整「$p」的位置' : '把「$p」放进星球',
                    ),
                    onPressed: () => _editPlacePin(context, a, p),
                  ),
                ),
            ],
            if (related != null && related['withdrawn'] != true)
              Padding(
                padding: const EdgeInsets.only(top: 9),
                child: Text(
                  '出自聊天 · ${related['text']}',
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: _faded),
                ),
              ),
            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                if (!journal)
                  FilledButton.tonalIcon(
                    onPressed: () => _editActivity(context, parent: a),
                    icon: const Icon(Icons.event_repeat_outlined),
                    label: const Text('再约一次'),
                  ),
                if (!journal) _PlanStateAction(record: a),
                if (a['status'] == 'done' && a['pending'] != true)
                  OutlinedButton.icon(
                    onPressed: () =>
                        _newChatMemoryCard(context, activityId: widget.id),
                    icon: const Icon(Icons.mark_chat_unread_outlined),
                    label: const Text('双人回忆卡'),
                  ),
                OutlinedButton.icon(
                  onPressed: working
                      ? null
                      : () async {
                          setState(() => working = true);
                          await _action(context, () async {
                            await store.send('', activityId: widget.id);
                            if (context.mounted) _notify(context, '活动卡已加入双人聊天');
                          });
                          if (mounted) setState(() => working = false);
                        },
                  icon: const Icon(Icons.send_outlined),
                  label: const Text('发到聊天'),
                ),
                if (store.members.length == 2 &&
                    _eligibleForMilestone(a) &&
                    a['milestone'] == null)
                  TextButton.icon(
                    onPressed: () => showDialog<void>(
                      context: context,
                      barrierDismissible: false,
                      builder: (_) => _MilestoneProposalDialog(a),
                    ),
                    icon: const Icon(
                      Icons.workspace_premium_outlined,
                      size: 18,
                    ),
                    label: const Text('提议为里程碑'),
                  ),
              ],
            ),
            if (parent != null || next.isNotEmpty) ...[
              const SizedBox(height: 15),
              const _SectionHeading('相连的经历'),
              const SizedBox(height: 5),
              if (parent != null) _ActivityTile(parent),
              for (final n in next) _ActivityTile(n),
            ],
            const SizedBox(height: 20),
            if (_milestone(a)?['status'] == 'proposed') ...[
              _MilestoneReview(a),
              const SizedBox(height: 14),
            ],
            if (_hasStamp(a)) ...[
              const _SectionHeading('里程碑纪念章'),
              const SizedBox(height: 6),
              _StampLink(a),
              const SizedBox(height: 14),
            ],
            if (art != null) ...[
              _SectionHeading(
                '双人纪念画',
                action: showOriginal ? '看画面' : '翻到原件',
                onTap: () => setState(() => showOriginal = !showOriginal),
              ),
              if (!showOriginal) _ArtCard(art),
              if (showOriginal &&
                  contributions.every((c) => _str(c['asset_id']).isEmpty))
                const Text('本段经历的原始记录是下面两人的文字。'),
              if (showOriginal)
                for (final c in contributions.where(
                  (c) => _str(c['asset_id']).isNotEmpty,
                ))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: _Asset(_str(c['asset_id'])),
                  ),
              const SizedBox(height: 14),
            ],
            _SectionHeading(journal ? '补记' : '两个人的视角 · $participants/2'),
            const SizedBox(height: 5),
            if (contributions.isEmpty && !journal)
              const Text(
                '写下你印象最深的一件小事，或把那天的票根贴在这里。',
                style: TextStyle(color: _faded, height: 1.5),
              ),
            for (final c in contributions)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: _Panel(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _name(store, c['author_id']) +
                            (c['pending'] == true ? ' · 待同步' : ''),
                        style: const TextStyle(
                          color: _blue,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      if (_str(c['text']).isNotEmpty) ...[
                        const SizedBox(height: 5),
                        SelectableText(_str(c['text'])),
                      ],
                      if (_str(c['asset_id']).isNotEmpty) ...[
                        const SizedBox(height: 8),
                        _Asset(_str(c['asset_id'])),
                      ],
                      if (c['author_id'] == store.me['id'] &&
                          c['pending'] != true)
                        Align(
                          alignment: Alignment.centerRight,
                          child: TextButton(
                            onPressed: () => retract(c),
                            child: const Text('撤回我的记录'),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            const SizedBox(height: 14),
            TextField(
              controller: input,
              maxLines: 3,
              maxLength: 4000,
              decoration: const InputDecoration(
                labelText: '我的视角',
                hintText: '那天我记得……',
                counterText: '',
              ),
            ),
            Wrap(
              spacing: 4,
              children: [
                TextButton.icon(
                  onPressed: working ? null : () => attach('photo'),
                  icon: const Icon(Icons.photo_outlined),
                  label: const Text('真实照片'),
                ),
                TextButton.icon(
                  onPressed: working ? null : () => attach('receipt'),
                  icon: const Icon(Icons.confirmation_num_outlined),
                  label: const Text('真实票根 / PDF'),
                ),
              ],
            ),
            if (asset != null)
              InputChip(
                label: const Text('附件已选'),
                onDeleted: () => setState(() => asset = null),
              ),
            FilledButton(
              onPressed: working ? null : commit,
              child: Text(working ? '正在处理…' : '留下我的视角'),
            ),
          ],
        ),
      ),
    );
  }
}

class _PlanStateAction extends StatelessWidget {
  const _PlanStateAction({required this.record});
  final _Row record;

  @override
  Widget build(BuildContext context) {
    final planned = record['status'] == 'planned';
    return PopupMenuButton<String>(
      tooltip: '管理约定',
      icon: const Icon(Icons.more_horiz_rounded),
      itemBuilder: (_) => [
        if (record['status'] != 'done')
          const PopupMenuItem(value: 'done', child: Text('记为已赴约')),
        if (!planned)
          const PopupMenuItem(value: 'planned', child: Text('重新安排')),
        if (record['status'] != 'cancelled')
          const PopupMenuItem(value: 'cancelled', child: Text('取消这份约定')),
      ],
      onSelected: (value) async {
        final store = _World.of(context);
        DateTime? actual;
        if (value == 'done') {
          actual = await _chooseDate(
            context,
            DateTime.tryParse(_str(record['date'])),
          );
          if (actual == null || !context.mounted) return;
        }
        if (value == 'cancelled' &&
            (!await _confirm(context, '取消这份约定？', '双方会看到约定已取消。') ||
                !context.mounted)) {
          return;
        }
        if (!context.mounted) return;
        await _action(context, () async {
          await store.saveActivity({
            'status': value,
            if (actual != null) 'date': _ymd(actual),
          }, activityId: _str(record['id']));
        });
      },
    );
  }
}
