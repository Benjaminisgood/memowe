part of '../../app.dart';

Future<Uint8List?> _recordPlaySound(BuildContext context) =>
    showModalBottomSheet<Uint8List>(
      context: context,
      showDragHandle: true,
      builder: (_) => const _PlaySoundSheet(),
    );

Future<void> _playSound(BuildContext context, Uint8List bytes) async {
  final route = ModalRoute.of(context);
  if (route?.isCurrent != true) return;
  final clip = _PlayingCodeClip();
  WidgetsBinding.instance.addObserver(clip);
  route!.animation?.addStatusListener(clip.onRoute);
  route.secondaryAnimation?.addStatusListener(clip.onCover);
  try {
    await clip.audio.play(bytes);
  } finally {
    route.animation?.removeStatusListener(clip.onRoute);
    route.secondaryAnimation?.removeStatusListener(clip.onCover);
    WidgetsBinding.instance.removeObserver(clip);
    await clip.audio.dispose();
  }
}

class _PlayingCodeClip with WidgetsBindingObserver {
  final audio = PlaceVoiceAudio();
  void stop() => unawaited(audio.stopPlayback().catchError((_) {}));
  void onRoute(AnimationStatus status) {
    if (status == AnimationStatus.reverse ||
        status == AnimationStatus.dismissed) {
      stop();
    }
  }

  void onCover(AnimationStatus status) {
    if (status == AnimationStatus.forward ||
        status == AnimationStatus.completed) {
      stop();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) stop();
  }
}

class _PlaySoundSheet extends StatefulWidget {
  const _PlaySoundSheet();
  @override
  State<_PlaySoundSheet> createState() => _PlaySoundSheetState();
}

class _PlaySoundSheetState extends State<_PlaySoundSheet>
    with WidgetsBindingObserver {
  final audio = PlaceVoiceAudio();
  Timer? limit;
  bool recording = false, working = false;
  String? error;
  int generation = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) return;
    // A permission dialog can mark the app inactive before recording begins.
    if (state == AppLifecycleState.inactive && working) return;
    if (!recording && !working) return;
    generation++;
    limit?.cancel();
    unawaited(audio.cancelRecording().catchError((_) {}));
    setState(() {
      recording = false;
      working = false;
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    limit?.cancel();
    generation++;
    unawaited(audio.dispose().catchError((_) {}));
    super.dispose();
  }

  Future<void> toggle() async {
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (working ||
        (lifecycle != null && lifecycle != AppLifecycleState.resumed)) {
      return;
    }
    final finishing = recording;
    final attempt = ++generation;
    limit?.cancel();
    setState(() {
      working = true;
      error = null;
    });
    try {
      if (finishing) {
        final bytes = await audio.stopRecording();
        if (mounted &&
            attempt == generation &&
            ModalRoute.of(context)?.isCurrent == true) {
          Navigator.pop(context, bytes);
        }
      } else {
        await audio.startRecording();
        if (!mounted || attempt != generation) return;
        if (WidgetsBinding.instance.lifecycleState ==
                AppLifecycleState.paused ||
            ModalRoute.of(context)?.isCurrent != true) {
          await audio.cancelRecording();
          return;
        }
        setState(() => recording = true);
        limit = Timer(const Duration(seconds: 12), toggle);
      }
    } catch (cause) {
      if (mounted && attempt == generation) {
        setState(() {
          recording = false;
          error = cause is PlatformException
              ? (cause.message ?? '录音暂时无法使用')
              : cause.toString();
        });
      }
    } finally {
      if (mounted && attempt == generation) setState(() => working = false);
    }
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    child: Padding(
      padding: const EdgeInsets.fromLTRB(24, 0, 24, 18),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('给暗号录一段声音', style: Theme.of(context).textTheme.titleMedium),
          const Text('最长 12 秒，录好后会回到暗号设置。'),
          if (error != null) Text(error!),
          const SizedBox(height: 8),
          FilledButton.icon(
            onPressed: working ? null : toggle,
            icon: Icon(recording ? Icons.stop_circle_outlined : Icons.mic_none),
            label: Text(recording ? '录好了' : '开始录音'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
        ],
      ),
    ),
  );
}

Future<void> _showPlaySource(BuildContext context, String id) async {
  final store = _World.of(context);
  final session = store.token;
  await store.refresh();
  if (!context.mounted || session != store.token) return;
  await showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    useSafeArea: true,
    builder: (_) => _PlaySourceSheet(id: id, store: store),
  );
}

class _PlaySourceSheet extends StatelessWidget {
  const _PlaySourceSheet({required this.id, required this.store});
  final String id;
  final MemoweStore store;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: store,
    builder: (context, _) {
      if (store.error.isNotEmpty) {
        return SafeArea(
          child: ListTile(
            title: const Text('暂时无法确认原句'),
            trailing: TextButton(
              onPressed: () => store.refresh(),
              child: const Text('重试'),
            ),
          ),
        );
      }
      final messages =
          store.messages
              .where(
                (m) =>
                    m['pending'] != true &&
                    m['withdrawn'] != true &&
                    _str(m['text']).isNotEmpty,
              )
              .toList()
            ..sort(
              (a, b) =>
                  ((a['seq'] as num?) ?? 0).compareTo((b['seq'] as num?) ?? 0),
            );
      final index = messages.indexWhere((m) => m['id'] == id);
      if (index == -1) {
        return const SafeArea(child: ListTile(title: Text('原句已撤回或无法查看。')));
      }
      final start = math.max(0, index - 1),
          end = math.min(messages.length, index + 2);
      return SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
          children: [
            const ListTile(title: Text('聊天原句')),
            for (var i = start; i < end; i++)
              _row(context, messages[i], i == index),
          ],
        ),
      );
    },
  );

  Widget _row(BuildContext context, _Row row, bool selected) {
    final date = DateTime.tryParse(_str(row['created_at']))?.toLocal();
    final name = _withId(store.members, row['author_id'])?['name'] ?? '成员';
    final localizations = MaterialLocalizations.of(context);
    final time = date == null
        ? ''
        : ' · ${localizations.formatMediumDate(date)} ${localizations.formatTimeOfDay(TimeOfDay.fromDateTime(date))}';
    return ListTile(
      selected: selected,
      selectedTileColor: Theme.of(context).colorScheme.secondaryContainer,
      subtitle: Text('$name$time'),
      title: Text(_str(row['text'])),
    );
  }
}
