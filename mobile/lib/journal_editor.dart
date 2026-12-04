part of 'app.dart';

Future<String?> _writeJournal(
  BuildContext context, {
  _Row? entry,
  String? place,
  _Row? person,
  DateTime? date,
}) => _push<String>(
  context,
  _JournalEditor(entry: entry, place: place, person: person, date: date),
);

class _JournalEditor extends StatefulWidget {
  const _JournalEditor({this.entry, this.place, this.person, this.date});
  final _Row? entry, person;
  final String? place;
  final DateTime? date;

  @override
  State<_JournalEditor> createState() => _JournalEditorState();
}

class _JournalEditorState extends State<_JournalEditor> {
  late final title = TextEditingController(text: _str(widget.entry?['title']));
  late final body = TextEditingController(text: _str(widget.entry?['body']));
  late final List<String> places;
  late final List<_Row> people;
  DateTime? date;
  late bool private;
  late final String originalDetails;
  String? newId;
  bool saving = false, askingToLeave = false;
  String? saveError;

  @override
  void initState() {
    super.initState();
    final entry = widget.entry;
    private = entry == null || entry['visibility'] == 'private';
    date = entry == null
        ? widget.date ?? DateTime.now()
        : DateTime.tryParse(_str(entry['date']));
    places = _strings(entry?['places']).toList();
    if (widget.place != null && !places.contains(widget.place)) {
      places.add(widget.place!);
    }
    people = _rows(entry?['people']).toList();
    final person = widget.person;
    if (person != null &&
        _str(person['name']).isNotEmpty &&
        !people.any((other) => other['name'] == person['name'])) {
      people.add({'name': person['name']});
    }
    originalDetails = details;
  }

  String get details =>
      jsonEncode([private, if (date != null) _ymd(date!), places, people]);

  bool get dirty =>
      title.text != _str(widget.entry?['title']) ||
      body.text != _str(widget.entry?['body']) ||
      details != originalDetails;

  bool get canSave =>
      !saving && (title.text.trim().isNotEmpty || body.text.trim().isNotEmpty);

  @override
  void dispose() {
    title.dispose();
    body.dispose();
    super.dispose();
  }

  Future<void> leave() async {
    if (saving || askingToLeave) return;
    askingToLeave = true;
    final discard = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('放弃这次修改？'),
        content: const Text('还没有保存这篇手记。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('继续写'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('放弃修改'),
          ),
        ],
      ),
    );
    askingToLeave = false;
    if (mounted && discard == true) Navigator.of(context).pop();
  }

  Future<void> chooseVisibility() async {
    final choice = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      builder: (sheet) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final own in [true, false])
              ListTile(
                leading: Icon(own ? Icons.lock_outline : Icons.people_outline),
                title: Text(own ? '仅自己可见' : '两人可见'),
                subtitle: Text(own ? '秘密手记，只有你能打开。' : '保存后，对方也可以在记恋里阅读。'),
                trailing: own == private
                    ? const Icon(Icons.check, color: _blue)
                    : null,
                onTap: () => Navigator.of(sheet).pop(own),
              ),
          ],
        ),
      ),
    );
    if (mounted && choice != null) setState(() => private = choice);
  }

  Future<void> addLabel(bool isPlace) async {
    final label = isPlace ? '地点' : '人物';
    String value = '';
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          title: Text('添加$label'),
          content: TextField(
            autofocus: true,
            enableIMEPersonalizedLearning: !private,
            maxLength: isPlace ? 160 : 80,
            decoration: InputDecoration(
              hintText: isPlace ? '地点名称' : '姓名或称呼',
              counterText: '',
            ),
            textInputAction: TextInputAction.done,
            onChanged: (text) => value = text,
            onSubmitted: (text) => Navigator.of(ctx).pop(text.trim()),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(value.trim()),
              child: const Text('添加'),
            ),
          ],
        );
      },
    );
    if (!mounted || name == null || name.isEmpty) return;
    setState(() {
      if (isPlace) {
        if (!places.contains(name)) places.add(name);
      } else if (!people.any((p) => p['name'] == name)) {
        people.add({'name': name});
      }
    });
  }

  Future<void> save() async {
    if (!canSave) return;
    final store = _World.of(context);
    final entry = widget.entry;
    final explicitTitle = title.text.trim();
    final heading = explicitTitle.isNotEmpty
        ? explicitTitle
        : body.text
              .trimLeft()
              .split('\n')
              .first
              .trim()
              .characters
              .take(32)
              .toString();
    final fields = <String, dynamic>{
      if (entry == null) 'id': newId ??= store.newJournalId(),
      if (private && entry?['revision'] != null) 'revision': entry!['revision'],
      'title': heading,
      'body': body.text,
      'date': date == null ? null : _ymd(date!),
      'places': [...places],
      'people': [
        for (final p in people)
          {
            'name': p['name'],
            if (!private && p['role'] != null) 'role': p['role'],
          },
      ],
    };
    setState(() {
      saving = true;
      saveError = null;
    });
    try {
      final id = await store.saveJournalEntry(
        fields,
        isPrivate: private,
        entryId: entry?['id'] as String?,
      );
      if (mounted) Navigator.of(context).pop(id);
    } catch (e) {
      if (mounted) {
        setState(() {
          saving = false;
          saveError = e.toString();
        });
      }
    }
  }

  InputDecoration writingField(String hint) => InputDecoration.collapsed(
    hintText: hint,
    hintStyle: const TextStyle(color: _faded),
    filled: false,
  );

  @override
  Widget build(BuildContext context) {
    final names = {for (final person in people) _str(person['name'])};
    final visibility = private ? '仅自己可见' : '两人可见';
    final editing = widget.entry != null;
    return PopScope<String>(
      canPop: !saving && !dirty,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) unawaited(leave());
      },
      child: Scaffold(
        appBar: SearchAppBar(
          title: const Text('手记'),
          actions: [
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: TextButton(
                key: const ValueKey('journal-save'),
                onPressed: canSave ? save : null,
                child: saving
                    ? const SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('保存'),
              ),
            ),
          ],
        ),
        body: SafeArea(
          child: Column(
            children: [
              if (saveError != null)
                Semantics(
                  liveRegion: true,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 24,
                      vertical: 8,
                    ),
                    child: Text(
                      saveError!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ),
                ),
              Expanded(
                child: AbsorbPointer(
                  absorbing: saving,
                  child: ListView(
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    padding: const EdgeInsets.fromLTRB(24, 8, 24, 36),
                    children: [
                      Wrap(
                        spacing: 6,
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          TextButton.icon(
                            onPressed: () async {
                              final d = await _chooseDate(context, date);
                              if (mounted && d != null) {
                                setState(() => date = d);
                              }
                            },
                            icon: const Icon(
                              Icons.calendar_today_outlined,
                              size: 16,
                            ),
                            label: Text(
                              date == null ? '选择日期' : _dateLabel(_ymd(date!)),
                            ),
                          ),
                          if (!editing)
                            TextButton.icon(
                              key: const ValueKey('journal-visibility'),
                              onPressed: chooseVisibility,
                              icon: Icon(
                                private
                                    ? Icons.lock_outline
                                    : Icons.people_outline,
                                size: 17,
                              ),
                              label: Text(visibility),
                            )
                          else
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  private
                                      ? Icons.lock_outline
                                      : Icons.people_outline,
                                  size: 16,
                                  color: _faded,
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  visibility,
                                  style: const TextStyle(color: _faded),
                                ),
                              ],
                            ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      TextField(
                        key: const ValueKey('journal-title'),
                        controller: title,
                        enableIMEPersonalizedLearning: !private,
                        style: const TextStyle(
                          fontSize: 28,
                          fontWeight: FontWeight.w600,
                          height: 1.35,
                          color: _ink,
                        ),
                        inputFormatters: [
                          LengthLimitingTextInputFormatter(180),
                        ],
                        decoration: writingField('标题'),
                        textInputAction: TextInputAction.next,
                        onChanged: (_) => setState(() {}),
                      ),
                      const SizedBox(height: 16),
                      TextField(
                        key: const ValueKey('journal-body'),
                        controller: body,
                        enableIMEPersonalizedLearning: !private,
                        minLines: 7,
                        maxLines: null,
                        keyboardType: TextInputType.multiline,
                        inputFormatters: [
                          LengthLimitingTextInputFormatter(40000),
                        ],
                        style: const TextStyle(
                          fontSize: 18,
                          height: 1.65,
                          color: _ink,
                        ),
                        decoration: writingField('写下手记内容…'),
                        onChanged: (_) => setState(() {}),
                      ),
                      const SizedBox(height: 20),
                      const Divider(),
                      Wrap(
                        spacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          for (final place in places)
                            InputChip(
                              avatar: const Icon(
                                Icons.place_outlined,
                                size: 16,
                              ),
                              label: Text(place),
                              onDeleted: () =>
                                  setState(() => places.remove(place)),
                            ),
                          for (final name in names)
                            InputChip(
                              avatar: const Icon(
                                Icons.person_outline,
                                size: 16,
                              ),
                              label: Text(name),
                              onDeleted: () => setState(
                                () => people.removeWhere(
                                  (p) => p['name'] == name,
                                ),
                              ),
                            ),
                          TextButton.icon(
                            onPressed: places.length < 32
                                ? () => addLabel(true)
                                : null,
                            icon: const Icon(
                              Icons.add_location_alt_outlined,
                              size: 18,
                            ),
                            label: const Text('地点'),
                          ),
                          TextButton.icon(
                            onPressed: people.length < 50
                                ? () => addLabel(false)
                                : null,
                            icon: const Icon(
                              Icons.person_add_alt_1_outlined,
                              size: 18,
                            ),
                            label: const Text('人物'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
