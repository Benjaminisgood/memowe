part of 'app.dart';

Future<void> _enterDistrict(BuildContext context, _Row location) =>
    _push<void>(context, _DistrictPage(_str(location['id'])));
Future<void> _enterTownSquare(BuildContext context) =>
    _push<void>(context, const _DistrictPage(null));

String _streetModel(String kind) => switch (kind) {
  'park' => 'riverside_park',
  'dining' || 'cinema' || 'home' || 'station' || 'museum' => 'street_$kind',
  _ => 'street_landmark',
};

class _DistrictPage extends StatelessWidget {
  const _DistrictPage(this.originId);
  final String? originId;
  @override
  Widget build(BuildContext context) {
    final store = _World.of(context);
    final places = {
      for (final spot in _spots(store))
        if (spot.unlocked) spot.id: spot,
    };
    final anchor =
        places[originId] ??
        places.values.where((p) => p.data['kind'] == 'home').firstOrNull ??
        places.values.firstOrNull;
    final layout = anchor == null
        ? const DistrictLayout.empty()
        : DistrictLayout.around(anchor.id, {
            for (final entry in places.entries) entry.key: entry.value.point,
          });
    final visible = places.values.toList();
    final role = _residentModelIndex(store, store.me);
    final palette = _strings(store.me['outfit_palette']);
    final residents = jsonEncode([
      store.me['id'],
      role,
      palette,
      for (final m in store.members) [m['id'], m['name'], m['outfit_palette']],
    ]);
    final placesRevision = jsonEncode([
      for (final spot in visible)
        [
          spot.id,
          spot.name,
          spot.data['kind'],
          spot.data['miniature_version'],
          spot.point.latitude,
          spot.point.longitude,
        ],
    ]);
    return Scaffold(
      appBar: SearchAppBar(title: const Text('两人的街区')),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: _DistrictScene(
                key: ValueKey(residents),
                store: store,
                places: visible,
                placesRevision: placesRevision,
                layout: layout,
                originId: originId != null && places.containsKey(originId)
                    ? originId!
                    : "venue:museum",
                role: role,
                palette: palette,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DistrictScene extends StatefulWidget {
  const _DistrictScene({
    super.key,
    required this.store,
    required this.places,
    required this.placesRevision,
    required this.layout,
    required this.originId,
    required this.role,
    required this.palette,
  });
  final MemoweStore store;
  final List<_Spot> places;
  final String placesRevision;
  final DistrictLayout layout;
  final String originId;
  final int role;
  final List<String> palette;
  @override
  State<_DistrictScene> createState() => _DistrictSceneState();
}

class _DistrictSceneState extends State<_DistrictScene>
    with WidgetsBindingObserver {
  WebViewController? view;
  String? error;
  bool ready = false, busy = false, inside = false;
  int generation = 0;
  Timer? timer;
  StreetPresence? presence;
  final models = <String>{};
  bool placesDirty = false;
  StreamSubscription<Position>? positions;
  GeoPoint? position;
  (double, double, double)? myPose;
  int visit = 0, query = 0;
  String geoStatus = '正在查找我们的地标';
  bool foreground = true, locating = false;
  bool showSavedArea = false;
  bool get focusedOnMemory => !widget.originId.startsWith('venue:');
  Future<void> rebuilds = Future.value();
  bool get live => mounted && foreground && !inside && ready && error == null;

  int get slot {
    final ids = widget.store.members.map((m) => _str(m['id'])).toList()..sort();
    return ids.indexOf(_str(widget.store.me['id'])) == 1 ? 1 : 0;
  }

  void joinSquare() {
    if (!live || presence != null) return;
    final network = StreetPresence(widget.store.server, widget.store.token, (
      list,
    ) {
      if (!live) return;
      final peers = <_Row>[];
      for (final data in list) {
        final m = _withId(widget.store.members, _str(data['member_id']));
        if (m == null || m['id'] == widget.store.me['id']) continue;
        final role = _residentModelIndex(widget.store, m);
        peers.add({
          'id': m['id'],
          'name': m['name'],
          'role': role,
          'modelKey': 'resident_$role',
          'palette': _strings(m['outfit_palette']),
          'x': data['x'],
          'z': data['z'],
          'yaw': data['yaw'],
        });
      }
      unawaited(
        view
            ?.runJavaScript(
              'void window.setDistrictResidents(${jsonEncode(peers)})',
            )
            .catchError((_) {}),
      );
    });
    presence = network;
    final pose = myPose ?? (slot == 1 ? .79 : -.79, 0.0, .13);
    network.pose(pose.$1, pose.$2, pose.$3);
    network.start();
    if (placesDirty) refreshPlaces(generation, ++query);
    if (!focusedOnMemory || position != null) {
      unawaited(locate(force: geoStatus.contains('更新')));
    }
  }

  void leaveSquare() {
    visit++;
    query++;
    locating = false;
    unawaited(positions?.cancel());
    positions = null;
    presence?.close();
    presence = null;
    unawaited(
      view
          ?.runJavaScript('void window.setDistrictResidents?.([])')
          .catchError((_) {}),
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      foreground = true;
      if (live) joinSquare();
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      foreground = false;
      leaveSquare();
    }
  }

  Future<void> locate({bool force = false}) async {
    if (!live || locating) return;
    final current = visit;
    bool valid() => live && current == visit;
    void status(String value) {
      if (!valid()) return;
      setState(() => geoStatus = value);
      if (!showSavedArea || position != null) {
        position = null;
        showSavedArea = true;
        refreshPlaces(generation, ++query);
      }
    }

    locating = true;
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        status('定位查看附近的共同地标');
        return;
      }
      var permission = await Geolocator.checkPermission();
      if (!valid()) return;
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (!valid()) return;
      if (permission != LocationPermission.always &&
          permission != LocationPermission.whileInUse) {
        status(
          permission == LocationPermission.deniedForever
              ? '在系统设置中开启定位'
              : '定位查看附近的共同地标',
        );
        return;
      }
      positions ??=
          Geolocator.getPositionStream(
            locationSettings: const LocationSettings(
              accuracy: LocationAccuracy.high,
              distanceFilter: 100,
            ),
          ).listen((p) {
            if (valid()) locateAt(p);
          }, onError: (_) => status('暂时无法定位 · 点此重试'));
      final p = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 10),
        ),
      );
      if (valid()) locateAt(p, force: force);
    } catch (_) {
      if (position == null) status('暂时无法定位 · 点此重试');
    } finally {
      if (current == visit) locating = false;
    }
  }

  void locateAt(Position p, {bool force = false}) {
    if (!live) return;
    final point = GeoPoint(p.latitude, p.longitude);
    if (!force &&
        position != null &&
        greatCircleKm(position!, point) < .095 &&
        !geoStatus.contains('重试')) {
      return;
    }
    position = point;
    setState(() => geoStatus = '正在更新我们的地标');
    refreshPlaces(generation, ++query);
  }

  void refreshPlaces(int gen, int token) {
    rebuilds = rebuilds
        .catchError((_) {})
        .then((_) async {
          if (!active(gen) || !live || token != query) return;
          final c = view!;
          final config = await sceneData(c, gen);
          if (!active(gen) || !live || token != query) return;
          config['query'] = token;
          await c.runJavaScript(
            'void window.updateDistrictPlaces(${jsonEncode(config)})',
          );
        })
        .catchError((_) {
          if (active(gen) && token == query) {
            setState(() => geoStatus = '地标更新失败 · 点此重试');
          }
        });
  }

  @override
  void initState() {
    super.initState();
    if (focusedOnMemory) geoStatus = '查看当前位置的共同地标';
    WidgetsBinding.instance.addObserver(this);
    unawaited(_start());
  }

  @override
  void didUpdateWidget(_DistrictScene oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.placesRevision == oldWidget.placesRevision) return;
    placesDirty = true;
    if (live) refreshPlaces(generation, ++query);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    leaveSquare();
    timer?.cancel();
    super.dispose();
  }

  bool active(int gen) => mounted && generation == gen;
  void failed(int gen, Object message) {
    if (!active(gen)) return;
    timer?.cancel();
    leaveSquare();
    setState(() => error = message.toString());
  }

  Future<void> _start() async {
    final gen = ++generation;
    models.clear();
    position = null;
    showSavedArea = false;
    timer?.cancel();
    timer = Timer(
      const Duration(seconds: 80),
      () => failed(gen, '街区载入超时，请重试。'),
    );
    try {
      final controller = WebViewController();
      await controller.setJavaScriptMode(JavaScriptMode.unrestricted);
      await controller.setBackgroundColor(const Color(0xFFD7EBD9));
      await controller.addJavaScriptChannel(
        'MemoweDistrict',
        onMessageReceived: (message) async {
          if (!active(gen)) return;
          final event = jsonDecode(message.message);
          if (event is! Map) return;
          switch (event['type']) {
            case 'boot':
              if (busy) return;
              busy = true;
              try {
                await _load(controller, gen);
              } catch (e) {
                failed(gen, e);
              }
            case 'ready':
              timer?.cancel();
              setState(() {
                ready = true;
                error = null;
              });
              joinSquare();
            case 'pose':
              if (event['x'] is num &&
                  event['z'] is num &&
                  event['yaw'] is num) {
                myPose = (
                  (event['x'] as num).toDouble(),
                  (event['z'] as num).toDouble(),
                  (event['yaw'] as num).toDouble(),
                );
                final pose = myPose!;
                if (live) presence?.pose(pose.$1, pose.$2, pose.$3);
              }
            case 'placesUpdated':
              if (event['query'] == query && live) {
                placesDirty = false;
                final visible = _strings(event['modelKeys']).toSet();
                final unused = models
                    .where(
                      (k) => k.startsWith('miniature-') && !visible.contains(k),
                    )
                    .toList();
                if (unused.isNotEmpty) {
                  models.removeAll(unused);
                  await controller.runJavaScript(
                    'void window.releaseDistrictModels(${jsonEncode(unused)})',
                  );
                }
              }
              if (event['query'] == query && live && position != null) {
                final n = event['personalCount'] as int? ?? 0;
                setState(
                  () => geoStatus = n == 0 ? '这里还没有我们的地标' : '附近有 $n 个共同地标',
                );
              }
            case 'updateError':
              if (event['query'] == query && live) {
                setState(() => geoStatus = '地标更新失败 · 点此重试');
              }
            case 'enter':
              final id = _str(event['id']);
              final venue = _venues
                  .where((v) => 'venue:${v.kind}' == id)
                  .firstOrNull;
              final location = _withId(widget.store.mapLocations, id);
              if (!ready ||
                  inside ||
                  (venue == null &&
                      (location == null || location['unlocked'] != true))) {
                return;
              }
              inside = true;
              leaveSquare();
              try {
                await controller.runJavaScript(
                  'void window.setDistrictActive?.(false)',
                );
                if (mounted && generation == gen) {
                  if (venue != null) {
                    await _enterVenue(context, venue.kind);
                  } else if (location != null) {
                    await _enterPlaceWorld(
                      context,
                      location,
                      fromDistrict: true,
                    );
                  }
                }
              } finally {
                if (active(gen)) {
                  await controller.runJavaScript(
                    'void window.setDistrictActive?.(true)',
                  );
                }
                inside = false;
                if (active(gen)) joinSquare();
              }
            case 'error':
              failed(gen, event['message'] ?? '街区载入失败');
          }
        },
      );
      if (!active(gen)) return;
      setState(() => view = controller);
      await controller.loadFlutterAsset('assets/explorer/district.html');
    } catch (e) {
      failed(gen, e);
    }
  }

  Future<void> _load(WebViewController controller, int gen) async {
    await _ensureModel(
      controller,
      gen,
      'actor',
      asset: 'resident_${widget.role}',
    );
    for (final member in widget.store.members) {
      if (member['id'] == widget.store.me['id']) continue;
      await _ensureModel(
        controller,
        gen,
        'resident_${_residentModelIndex(widget.store, member)}',
      );
    }
    final config = await sceneData(controller, gen);
    if (active(gen)) {
      await controller.runJavaScript(
        'void window.startDistrict(${jsonEncode(config)})',
      );
    }
  }

  Future<void> _ensureModel(
    WebViewController c,
    int gen,
    String key, {
    String? asset,
    String? place,
  }) async {
    if (models.contains(key) || !active(gen)) return;
    final Uint8List bytes;
    if (place == null) {
      bytes = await _bundledGlb(asset ?? key);
    } else {
      final current = _withId(widget.store.mapLocations, place);
      if (current?['miniature'] is! Map || _customKey(current!) != key) {
        throw StateError('地标模型已更新');
      }
      bytes = await widget.store.readPlaceMiniature(place);
    }
    await _sendSceneBytes(
      c,
      'memoweDistrictChunk',
      key,
      bytes,
      () => active(gen),
    );
    if (active(gen)) models.add(key);
  }

  String _customKey(_Row location) {
    final hash = location['miniature']['sha256'];
    return 'miniature-${hash ?? "${location['id']}-${location['miniature_version']}"}';
  }

  Future<_Row> sceneData(WebViewController c, int gen) async {
    final revision = widget.placesRevision;
    final pins = {for (final p in widget.places) p.id: p};
    final here = position;
    final layout = here == null
        ? (focusedOnMemory || showSavedArea
              ? widget.layout
              : const DistrictLayout.empty())
        : DistrictLayout.near(here, {
            for (final spot in widget.places) spot.id: spot.point,
          });
    final visible = layout.positions;
    final offset = districtStreetOffset(visible.values);
    final rows = <_Row>[];
    for (final v in _venues) {
      final key = 'street_venue_${v.kind}';
      await _ensureModel(c, gen, key);
      rows.add({
        'id': 'venue:${v.kind}',
        'name': v.title,
        'kind': 'venue_${v.kind}',
        'x': v.x,
        'z': v.z,
        'modelKey': key,
      });
    }
    for (final entry in visible.entries) {
      if (!active(gen)) break;
      final id = entry.key, r = pins[id]!.data, kind = _str(r['kind']);
      var key = _streetModel(kind);
      if (r['miniature'] is Map) {
        final custom = _customKey(r);
        try {
          await _ensureModel(c, gen, custom, place: id);
          key = custom;
        } catch (_) {
          if (mounted &&
              generation == gen &&
              widget.placesRevision == revision) {
            _notify(context, '${r['name']}的缩景暂时无法读取，先显示内置外观。');
          }
        }
      }
      await _ensureModel(c, gen, key);
      rows.add({
        'id': id,
        'name': r['name'],
        'kind': kind,
        'x': entry.value.x + offset.x,
        'z': entry.value.z + offset.z,
        'modelKey': key,
      });
    }
    return {
      'originId': widget.originId,
      'centerOnVenues': widget.originId.startsWith('venue:'),
      'localId': widget.store.me['id'],
      'localName': widget.store.me['name'],
      'spawnSlot': slot,
      'places': rows,
      'role': widget.role,
      'palette': widget.palette,
      'metersPerUnit': layout.metersPerUnit,
    };
  }

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      if (view != null)
        WebViewWidget(
          controller: view!,
          gestureRecognizers: {
            Factory<EagerGestureRecognizer>(EagerGestureRecognizer.new),
          },
        ),
      if (ready && error == null)
        Positioned(
          bottom: 5,
          left: 8,
          child: TextButton.icon(
            style: TextButton.styleFrom(
              backgroundColor: const Color(0xF7FFFAED),
              foregroundColor: _ink,
              minimumSize: const Size(0, 34),
            ),
            onPressed: () async {
              if (geoStatus.contains('系统设置')) {
                await Geolocator.openAppSettings();
              } else {
                await locate(force: true);
              }
            },
            icon: const Icon(Icons.near_me_outlined, size: 14),
            label: Text(
              geoStatus,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 11),
            ),
          ),
        ),
      if (!ready || error != null)
        ColoredBox(
          color: const Color(0xFFEBF2DE),
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (error == null) ...[
                    const CircularProgressIndicator(),
                    const SizedBox(height: 16),
                    const Text('正在走进街区…'),
                  ] else ...[
                    Text(error!, textAlign: TextAlign.center),
                    const SizedBox(height: 12),
                    OutlinedButton(
                      onPressed: () {
                        setState(() {
                          ready = false;
                          error = null;
                          view = null;
                          busy = false;
                        });
                        unawaited(_start());
                      },
                      child: const Text('重新进入街区'),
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
