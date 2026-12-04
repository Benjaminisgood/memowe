part of 'app.dart';

class PlaceNoteSheet extends StatefulWidget {
  const PlaceNoteSheet({
    super.key,
    required this.store,
    required this.placeId,
    required this.notes,
    required this.modelVersion,
    this.anchor,
    this.noteId,
  });
  final MemoweStore store;
  final LandmarkNotes notes;
  final String placeId;
  final int modelVersion;
  final Json? anchor;
  final String? noteId;
  @override
  State<PlaceNoteSheet> createState() => _PlaceNoteSheetState();
}

class _PlaceNoteSheetState extends State<PlaceNoteSheet>
    with WidgetsBindingObserver {
  final audio = PlaceVoiceAudio();
  final words = TextEditingController();
  List<_Row> get notes => widget.notes.rows;
  String kind = 'text';
  Uint8List? photo;
  String? thread, reply, playing, error;
  Uint8List? draft;
  String draftId = '';
  Timer? limit;
  int seconds = 0, playback = 0;
  bool recording = false, working = false, sending = false, inApp = true;
  bool get composing => widget.anchor != null || reply != null;
  @override
  void initState() {
    super.initState();
    thread = widget.noteId;
    draftId = widget.store.newPlaceOperationId();
    WidgetsBinding.instance.addObserver(this);
    widget.notes.addListener(onNotesChanged);
  }

  @override
  void dispose() {
    widget.notes.removeListener(onNotesChanged);
    words.dispose();
    WidgetsBinding.instance.removeObserver(this);
    limit?.cancel();
    playback++;
    unawaited(audio.dispose().catchError((_) {}));
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      inApp = true;
      return;
    }
    if (state != AppLifecycleState.paused &&
        state != AppLifecycleState.hidden &&
        state != AppLifecycleState.detached) {
      return;
    }
    inApp = false;
    if (recording) {
      limit?.cancel();
      unawaited(audio.cancelRecording().catchError((_) {}));
      setState(() => recording = false);
    }
    if (playing != null) unawaited(stop());
  }

  void onNotesChanged() {
    if (!mounted) return;
    if (playing != null &&
        playing != 'draft' &&
        _withId(notes, playing) == null) {
      unawaited(stop().catchError((_) {}));
    }
    if (reply != null && _withId(notes, reply) == null) {
      if (recording) {
        limit?.cancel();
        unawaited(audio.cancelRecording().catchError((_) {}));
        recording = false;
      }
      reply = null;
    }
    setState(() {});
  }

  String rootOf(_Row n) {
    final seen = <String>{};
    var id = _str(n['id']), parent = n['reply_to'];
    while (parent != null && seen.add(id)) {
      final prev = _withId(notes, parent);
      if (prev == null) break;
      id = _str(prev['id']);
      parent = prev['reply_to'];
    }
    return id;
  }

  void showError(Object e) {
    if (mounted) {
      setState(
        () => error = e is PlatformException
            ? (e.message ?? '音频暂时无法使用')
            : e.toString(),
      );
    }
  }

  Future<void> record() async {
    if (working || recording || !inApp) return;
    setState(() {
      working = true;
      error = null;
    });
    try {
      await stop();
      await audio.startRecording();
      if (!mounted || !inApp) {
        await audio.cancelRecording();
        return;
      }
      setState(() {
        draft = null;
        draftId = widget.store.newPlaceOperationId();
        recording = true;
        seconds = 0;
      });
      limit = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted || !recording) return;
        setState(() => seconds++);
        if (seconds >= 60) unawaited(finish());
      });
    } catch (e) {
      showError(e);
    } finally {
      if (mounted) setState(() => working = false);
    }
  }

  Future<void> finish() async {
    if (!recording || working) return;
    limit?.cancel();
    setState(() {
      recording = false;
      working = true;
    });
    try {
      final bytes = await audio.stopRecording();
      if (mounted && inApp) setState(() => draft = bytes);
    } catch (e) {
      showError(e);
    } finally {
      if (mounted) setState(() => working = false);
    }
  }

  Future<void> stop() async {
    ++playback;
    if (playing == null) return;
    if (mounted) setState(() => playing = null);
    await audio.stopPlayback();
  }

  Future<void> play(String id, {Uint8List? bytes}) async {
    final same = playing == id;
    try {
      await stop();
      if (same || !mounted || recording) return;
      final attempt = ++playback;
      setState(() {
        playing = id;
        error = null;
      });
      try {
        final source =
            bytes ?? await widget.store.readPlaceVoice(widget.placeId, id);
        if (!mounted || attempt != playback || !inApp) return;
        await audio.play(source);
      } finally {
        if (mounted && attempt == playback) setState(() => playing = null);
      }
    } catch (e) {
      showError(e);
    }
  }

  Future<void> save() async {
    final bytes = kind == 'audio' ? draft : photo;
    final text = kind == 'audio' ? '' : words.text.trim();
    if (sending || (kind == 'text' ? text.isEmpty : bytes == null)) return;
    setState(() {
      working = true;
      sending = true;
      error = null;
    });
    try {
      await stop();
      await widget.store.postPlaceNote(
        widget.placeId,
        {
          'id': draftId,
          'model_version': widget.modelVersion,
          ...?widget.anchor,
          if (reply != null) 'reply_to': reply,
        },
        kind,
        text: text,
        media: bytes,
      );
      await widget.notes.refresh();
      if (!mounted) return;
      Navigator.of(context).pop(false);
    } catch (e) {
      showError(e);
    } finally {
      if (mounted) {
        setState(() {
          working = false;
          sending = false;
        });
      }
    }
  }

  Future<void> remove(_Row note) async {
    if (!await _confirm(context, '撤回这条留言？', '这条留言会从两人的地标移除。') || !mounted) {
      return;
    }
    try {
      await stop();
      await widget.notes.remove(_str(note['id']));
      if (!mounted) return;
      if (mounted && _withId(notes, thread) == null) {
        setState(() => thread = null);
      }
    } catch (e) {
      showError(e);
    }
  }

  Future<void> choosePhoto() async {
    setState(() {
      working = true;
      error = null;
    });
    try {
      final picked = await widget.store.choosePlacePhoto();
      if (mounted && picked != null) {
        setState(() {
          photo = picked;
          draftId = widget.store.newPlaceOperationId();
        });
      }
    } catch (cause) {
      showError(cause);
    } finally {
      if (mounted) setState(() => working = false);
    }
  }

  Widget editor() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          reply == null ? '在这个物件上留言' : '回复留言',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const SizedBox(height: 12),
        SegmentedButton<String>(
          segments: const [
            ButtonSegment(
              value: 'text',
              label: Text('文字'),
              icon: Icon(Icons.edit_note),
            ),
            ButtonSegment(
              value: 'photo',
              label: Text('图片'),
              icon: Icon(Icons.photo_outlined),
            ),
            ButtonSegment(
              value: 'audio',
              label: Text('留声'),
              icon: Icon(Icons.mic_none),
            ),
          ],
          selected: {kind},
          showSelectedIcon: false,
          onSelectionChanged: working || recording
              ? null
              : (value) {
                  unawaited(stop().catchError((_) {}));
                  setState(() {
                    kind = value.single;
                    error = null;
                    draftId = widget.store.newPlaceOperationId();
                  });
                },
        ),
        const SizedBox(height: 12),
        if (kind == 'audio')
          recordingBody()
        else ...[
          if (kind == 'photo') ...[
            if (photo != null)
              Image.memory(
                photo!,
                height: 150,
                fit: BoxFit.contain,
                cacheWidth: 650,
              ),
            TextButton.icon(
              onPressed: working ? null : choosePhoto,
              icon: const Icon(Icons.photo_library_outlined),
              label: Text(photo == null ? '从相册选择' : '更换图片'),
            ),
          ],
          TextField(
            key: const ValueKey('place-note-text'),
            controller: words,
            minLines: 2,
            maxLines: 5,
            maxLength: 2000,
            enabled: !sending,
            decoration: InputDecoration(
              hintText: kind == 'text' ? '写给对方的话' : '照片说明（可选）',
            ),
            onChanged: (_) =>
                setState(() => draftId = widget.store.newPlaceOperationId()),
          ),
          FilledButton(
            key: const ValueKey('place-note-save'),
            onPressed:
                working ||
                    (kind == 'text' ? words.text.trim().isEmpty : photo == null)
                ? null
                : save,
            child: Text(
              sending
                  ? '正在保存…'
                  : reply == null
                  ? '留在这里'
                  : '发送回复',
            ),
          ),
        ],
      ],
    );
  }

  Widget recordingBody() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          recording
              ? '录音中 · ${seconds}s / 60s'
              : draft == null
              ? '点录音开始，最长 60 秒。'
              : '可以先听一遍，再放到这里。',
        ),
        const SizedBox(height: 18),
        if (draft == null || recording)
          FilledButton.icon(
            key: const ValueKey('voice-record'),
            onPressed: working
                ? null
                : recording
                ? finish
                : record,
            icon: Icon(recording ? Icons.stop_circle_outlined : Icons.mic_none),
            label: Text(recording ? '结束录音' : '开始录音'),
          ),
        if (draft != null && !recording) ...[
          Row(
            children: [
              Expanded(
                child: TextButton.icon(
                  onPressed: working ? null : () => play('draft', bytes: draft),
                  icon: Icon(
                    playing == 'draft' ? Icons.stop : Icons.play_arrow,
                  ),
                  label: Text(playing == 'draft' ? '停止试听' : '试听'),
                ),
              ),
              Expanded(
                child: TextButton(
                  onPressed: working ? null : record,
                  child: const Text('重新录制'),
                ),
              ),
            ],
          ),
          FilledButton(
            key: const ValueKey('voice-save'),
            onPressed: working ? null : save,
            child: Text(
              sending
                  ? '正在保存…'
                  : reply == null
                  ? '把声音留在这里'
                  : '发送语音回复',
            ),
          ),
        ],
      ],
    );
  }

  Widget noteTile(_Row note) {
    final id = _str(note['id']), type = note['kind'] ?? 'audio';
    final label = type == 'photo'
        ? '图片'
        : type == 'text'
        ? '文字'
        : '留声';
    final time = DateTime.tryParse(_str(note['created_at']))?.toLocal();
    final date = time == null ? '' : _dateLabel(_ymd(time));
    return Column(
      key: ValueKey('place-note-$id'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: type == 'audio'
              ? IconButton(
                  tooltip: playing == id ? '停止播放' : '播放留声',
                  onPressed: () => play(id),
                  icon: Icon(
                    playing == id
                        ? Icons.stop_circle_outlined
                        : Icons.play_circle_outline,
                  ),
                )
              : Icon(type == 'photo' ? Icons.photo_outlined : Icons.edit_note),
          title: Text('${_name(widget.store, note['author_id'])}的$label'),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (_str(note['text']).isNotEmpty) Text(_str(note['text'])),
              Text(
                [
                  date,
                  if (note['model_version'] != widget.modelVersion) '来自之前的模型',
                ].join(' · '),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
          onTap: thread == null
              ? () async {
                  await stop();
                  if (mounted && _withId(notes, id) != null) {
                    setState(() => thread = id);
                  }
                }
              : type == 'audio'
              ? () => play(id)
              : null,
          trailing: note['author_id'] == widget.store.me['id']
              ? IconButton(
                  tooltip: '撤回留言',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () => remove(note),
                )
              : thread == null
              ? const Icon(Icons.chevron_right)
              : null,
        ),
        if (type == 'photo')
          _PlacePhoto(
            key: ValueKey(id),
            notes: widget.notes,
            store: widget.store,
            placeId: widget.placeId,
            id: id,
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final loadError = widget.notes.error;
    final loading = !widget.notes.loaded && loadError == null;
    final roots = notes.where((n) => rootOf(n) == n['id']);
    final selected = _withId(notes, thread);
    final entries = thread == null
        ? roots
        : notes.where((n) => selected != null && rootOf(n) == rootOf(selected));
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * .77,
          ),
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
            children: [
              if (composing)
                editor()
              else ...[
                Text(
                  thread == null ? '这里的留言' : '物件上的留言',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 8),
                if (thread == null)
                  FilledButton.icon(
                    key: const ValueKey('voice-pick'),
                    onPressed: () => Navigator.pop(context, true),
                    icon: const Icon(Icons.add_location_alt_outlined),
                    label: const Text('选个物件留言'),
                  ),
                if (loading) const LinearProgressIndicator(),
                if (!loading && entries.isEmpty && loadError == null)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    child: Text(thread == null ? '这里还没有留言。' : '这条留言已撤回。'),
                  ),
                for (final n in entries) noteTile(n),
                if (selected != null)
                  OutlinedButton.icon(
                    onPressed: () async {
                      await stop();
                      if (mounted) setState(() => reply = _str(selected['id']));
                    },
                    icon: const Icon(Icons.reply),
                    label: const Text('回复留言'),
                  ),
              ],
              if (error != null || loadError != null) ...[
                const SizedBox(height: 10),
                Text(
                  error ?? loadError.toString(),
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
                if (!composing)
                  TextButton(
                    onPressed: widget.notes.refresh,
                    child: const Text('重新读取'),
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _PlacePhoto extends StatefulWidget {
  const _PlacePhoto({
    super.key,
    required this.store,
    required this.notes,
    required this.placeId,
    required this.id,
  });
  final MemoweStore store;
  final LandmarkNotes notes;
  final String placeId, id;
  @override
  State<_PlacePhoto> createState() => _PlacePhotoState();
}

class _PlacePhotoState extends State<_PlacePhoto> {
  late Future<Uint8List> bytes = read();
  Future<Uint8List> read() =>
      widget.store.readPlaceMedia(widget.placeId, widget.id, photo: true);
  @override
  Widget build(BuildContext context) => FutureBuilder<Uint8List>(
    future: bytes,
    builder: (_, result) {
      if (result.hasError) {
        return TextButton(
          onPressed: () => setState(() => bytes = read()),
          child: const Text('重新读取图片'),
        );
      }
      if (!result.hasData) return const LinearProgressIndicator();
      final content = result.requireData,
          source = widget.notes,
          noteId = widget.id;
      return InkWell(
        key: ValueKey('place-photo-$noteId'),
        onTap: () => showDialog<void>(
          context: context,
          builder: (ctx) => Dialog(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: ListenableBuilder(
                    listenable: source,
                    builder: (_, _) => _withId(source.rows, noteId) == null
                        ? const Padding(
                            padding: EdgeInsets.all(20),
                            child: Text('图片已撤回'),
                          )
                        : InteractiveViewer(
                            maxScale: 5,
                            child: Image.memory(content, fit: BoxFit.contain),
                          ),
                  ),
                ),
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('关闭'),
                ),
              ],
            ),
          ),
        ),
        child: Image.memory(
          content,
          width: double.infinity,
          height: 180,
          cacheWidth: 800,
          fit: BoxFit.contain,
          semanticLabel: '查看物件上的图片',
        ),
      );
    },
  );
}
