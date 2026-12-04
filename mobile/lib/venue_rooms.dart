part of 'app.dart';

class _TownVenue {
  const _TownVenue(
    this.kind,
    this.title,
    this.icon,
    this.counter,
    this.x,
    this.z,
  );
  final String kind, title, counter;
  final IconData icon;
  final double x, z;
}

const _venues = <_TownVenue>[
  _TownVenue('museum', '纪念馆', Icons.museum_outlined, '展品', -8, -6),
  _TownVenue('shop', '星球商店', Icons.storefront_outlined, '货架与道具', 8, -6),
  _TownVenue('tasks', '任务大厅', Icons.assignment_outlined, '任务板', -8, 7),
  _TownVenue(
    'paired',
    '双人茶室',
    Icons.emoji_food_beverage_outlined,
    '今天的互动',
    8,
    7,
  ),
];

Future<void> _enterVenue(BuildContext context, String kind) =>
    _push<void>(context, _VenuePage(kind));

class _VenuePage extends StatefulWidget {
  const _VenuePage(this.initial, {this.initialItemId});
  final String initial;
  final String? initialItemId;
  @override
  State<_VenuePage> createState() => _VenuePageState();
}

class _VenuePageState extends State<_VenuePage> {
  late String kind = widget.initial;
  int page = 0;
  final canvas = GlobalKey<_VenueCanvasState>();
  static const perPage = 3;
  late String? pendingItemId = widget.initialItemId;
  void open(String next) {
    if (next != kind && _venues.any((v) => v.kind == next)) {
      setState(() {
        kind = next;
        page = 0;
        pendingItemId = null;
      });
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final id = pendingItemId;
    if (id == null) return;
    final index = _World.of(
      context,
    ).venueExhibits.indexWhere((row) => row['id'] == id);
    if (index < 0) return;
    pendingItemId = null;
    page = index ~/ perPage;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && kind == 'museum') canvas.currentState?.focusAfterLoad(id);
    });
  }

  @override
  Widget build(BuildContext context) {
    final store = _World.of(context);
    final venue = _venues.firstWhere((v) => v.kind == kind);
    final rows = switch (kind) {
      'museum' => store.venueExhibits,
      'shop' => store.shopListings,
      'paired' => store.pairCards,
      _ => store.hallTasks.where((r) => r['status'] != 'done').toList(),
    };
    final pages = math.max(1, (rows.length / perPage).ceil());
    final current = page.clamp(0, pages - 1);
    final items = rows.skip(current * perPage).take(perPage).toList();
    void focus(String id) {
      final index = rows.indexWhere((r) => _str(r['id']) == id);
      if (index < 0) return;
      setState(() => page = index ~/ perPage);
      canvas.currentState?.focusAfterLoad(id);
    }

    return Scaffold(
      appBar: SearchAppBar(
        centerTitle: false,
        title: Text(venue.title),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 10),
            child: _WalletBar(wallet: store.wallet, compact: true),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: _VenueCanvas(
                key: canvas,
                kind: kind,
                store: store,
                items: items,
                onDoor: open,
                onItem: (id) =>
                    _venueActions(context, kind, itemId: id, onFocus: focus),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
              child: Row(
                children: [
                  if (pages > 1) ...[
                    IconButton(
                      tooltip: '上一组',
                      icon: const Icon(Icons.chevron_left),
                      onPressed: current > 0
                          ? () => setState(() => page = current - 1)
                          : null,
                    ),
                    Text('${current + 1}/$pages'),
                    IconButton(
                      tooltip: '下一组',
                      icon: const Icon(Icons.chevron_right),
                      onPressed: current + 1 < pages
                          ? () => setState(() => page = current + 1)
                          : null,
                    ),
                  ],
                  Expanded(
                    child: FilledButton.icon(
                      key: ValueKey('venue-counter-$kind'),
                      onPressed: () =>
                          _venueActions(context, kind, onFocus: focus),
                      icon: Icon(venue.icon),
                      label: Text(venue.counter),
                    ),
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

class _VenueCanvas extends StatefulWidget {
  const _VenueCanvas({
    super.key,
    required this.kind,
    required this.items,
    required this.store,
    this.onItem,
    this.onDoor,
  });
  final String kind;
  final List<_Row> items;
  final MemoweStore store;
  final ValueChanged<String>? onDoor;
  final Future<void> Function(String?)? onItem;
  String get revision => jsonEncode([kind, items]);
  @override
  State<_VenueCanvas> createState() => _VenueCanvasState();
}

class _VenueCanvasState extends State<_VenueCanvas> {
  WebViewController? controller;
  Completer<void>? rendered;
  String? error;
  bool booted = false, busy = false, painted = false, interaction = false;
  String displayed = '';
  int attempt = 0;
  Timer? bootTimer;

  @override
  void initState() {
    super.initState();
    unawaited(_start());
  }

  @override
  void didUpdateWidget(_VenueCanvas old) {
    super.didUpdateWidget(old);
    if (widget.revision != old.revision && booted) unawaited(_pump());
  }

  @override
  void dispose() {
    bootTimer?.cancel();
    final waiting = rendered;
    if (waiting != null && !waiting.isCompleted) waiting.complete();
    super.dispose();
  }

  Future<void> _start() async {
    final gen = ++attempt;
    try {
      final c = WebViewController();
      await c.setJavaScriptMode(JavaScriptMode.unrestricted);
      await c.setBackgroundColor(const Color(0xFFF0E5D3));
      await c.addJavaScriptChannel(
        'MemoweVenue',
        onMessageReceived: (m) async {
          if (!mounted || gen != attempt) return;
          final e = jsonDecode(m.message);
          if (e is! Map) return;
          switch (e['type']) {
            case 'boot':
              bootTimer?.cancel();
              booted = true;
              unawaited(_pump());
            case 'ready':
              final waiting = rendered;
              if (waiting != null && !waiting.isCompleted) waiting.complete();
            case 'error':
              final waiting = rendered;
              final reason = _str(e['message']);
              if (waiting != null && !waiting.isCompleted) {
                waiting.completeError(StateError(reason));
              } else {
                setState(() => error = reason);
              }
            case 'door':
              if (painted &&
                  !busy &&
                  !interaction &&
                  ModalRoute.of(context)?.isCurrent == true) {
                widget.onDoor?.call(_str(e['kind']));
              }
            case 'select':
            case 'manage':
              if (busy ||
                  !painted ||
                  interaction ||
                  ModalRoute.of(context)?.isCurrent != true) {
                return;
              }
              final id = e['id']?.toString();
              if (id != null && !widget.items.any((r) => _str(r['id']) == id)) {
                return;
              }
              interaction = true;
              try {
                await widget.onItem?.call(id);
              } finally {
                interaction = false;
              }
          }
        },
      );
      if (!mounted || gen != attempt) return;
      setState(() => controller = c);
      bootTimer = Timer(const Duration(seconds: 20), () {
        if (mounted && !booted && gen == attempt) {
          setState(
            () => error = widget.kind == 'model'
                ? '模型查看器暂未打开，请重试。'
                : '场馆暂未打开，请重试。',
          );
        }
      });
      await c.loadFlutterAsset('assets/explorer/venue.html');
    } catch (e) {
      if (mounted && gen == attempt) setState(() => error = e.toString());
    }
  }

  String? requestedFocus;
  void focusAfterLoad(String id) {
    requestedFocus = id;
    WidgetsBinding.instance.addPostFrameCallback((_) => _applyFocus());
  }

  Future<void> _applyFocus() async {
    final id = requestedFocus, c = controller;
    if (!mounted || id == null || c == null || displayed != widget.revision) {
      return;
    }
    if (!widget.items.any((r) => r['id'] == id)) return;
    requestedFocus = null;
    await c.runJavaScript('void window.focusVenueItem(${jsonEncode(id)})');
  }

  Future<void> _pump() async {
    final c = controller, gen = attempt;
    if (c == null || busy || !mounted || displayed == widget.revision) return;
    bool active() => mounted && gen == attempt;
    Future<void> send(String key, Uint8List bytes) =>
        _sendSceneBytes(c, 'memoweVenueChunk', key, bytes, active);
    busy = true;
    try {
      while (active() && displayed != widget.revision) {
        final rev = widget.revision, kind = widget.kind, items = widget.items;
        final rows = <_Row>[], missing = <String>[], transferred = <String>{};
        final preview = kind == 'model';
        final room = preview
            ? await widget.store.readNpcMedia(_str(items.single['id']))
            : await _bundledGlb('venue_$kind');
        await send('room', room);
        for (final item in items.where((_) => !preview)) {
          if (!active()) return;
          final row = Map<String, dynamic>.of(item);
          final model = item['model'];
          if (kind == 'museum' && model is Map) {
            final key = 'exhibit-${model['sha256']}';
            try {
              if (!transferred.contains(key)) {
                await send(
                  key,
                  await widget.store.readExhibitModel(_str(item['id'])),
                );
                transferred.add(key);
              }
              row['modelKey'] = key;
            } on Exception {
              missing.add(_str(item['title']));
            }
          }
          if (item.containsKey('growth')) row['effect'] = item['growth'];
          rows.add(row);
        }
        if (!active()) return;
        final completion = Completer<void>();
        rendered = completion;
        // Register the listener before JS can synchronously report an error.
        await Future.wait<void>([
          completion.future.timeout(const Duration(seconds: 35)),
          c.runJavaScript(
            'void window.startVenue(${jsonEncode({'kind': kind, 'items': rows})})',
          ),
        ], eagerError: true);
        if (!active()) return;
        displayed = rev;
        await _applyFocus();
        setState(() {
          painted = true;
          error = null;
        });
        if (mounted && missing.isNotEmpty) {
          _notify(context, '${missing.join('、')}的模型暂时无法读取。');
        }
      }
    } catch (e) {
      if (active()) setState(() => error = e.toString());
    } finally {
      if (gen == attempt) {
        busy = false;
        rendered = null;
      }
    }
  }

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      if (controller != null)
        WebViewWidget(
          controller: controller!,
          gestureRecognizers: {
            Factory<EagerGestureRecognizer>(EagerGestureRecognizer.new),
          },
        ),
      if (!painted || error != null)
        ColoredBox(
          color: const Color(0xFFF1E8D7),
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (error == null) ...[
                    const CircularProgressIndicator(),
                    const SizedBox(height: 12),
                    Text(widget.kind == 'model' ? '正在打开模型…' : '正在开门…'),
                  ] else ...[
                    Text(error!, textAlign: TextAlign.center),
                    OutlinedButton(
                      onPressed: () {
                        bootTimer?.cancel();
                        setState(() {
                          controller = null;
                          error = null;
                          busy = false;
                          booted = false;
                          painted = false;
                          displayed = '';
                        });
                        unawaited(_start());
                      },
                      child: Text(widget.kind == 'model' ? '重新打开模型' : '重新开门'),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
    ],
  );
}
