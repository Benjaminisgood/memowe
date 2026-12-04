part of 'app.dart';

const _spaceNavy = Color(0xFF172337);
const _skyMint = Color(0xFFBFEDD8);
const _cream = Color(0xFFFFE5AB);

const _placeKinds = <String, (String, String, IconData)>{
  'home': ('家', 'home', Icons.home_rounded),
  'dining': ('餐馆', 'dining', Icons.ramen_dining_rounded),
  'park': ('公园', 'park', Icons.park_rounded),
  'cinema': ('影院', 'cinema', Icons.movie_filter_rounded),
  'station': ('车站', 'station', Icons.train_rounded),
  'museum': ('展馆', 'museum', Icons.museum_rounded),
  'landmark': ('地标', 'landmark', Icons.explore_rounded),
  'other': ('地点', 'landmark', Icons.location_on_rounded),
};

int _residentModelIndex(MemoweStore store, _Row member) {
  final pair = store.members;
  final first = pair.isEmpty ? _str(member['id']) : _str(pair.first['id']);
  var hash = 0;
  for (final ch in first.codeUnits) {
    hash = (hash * 31 + ch) & 0x7fffffff;
  }
  final offset = first == _str(member['id']) ? 0 : 1 + ((hash ~/ 6) % 5);
  return (hash + offset) % 6;
}

class _Spot {
  _Spot(this.data)
    : point = GeoPoint(
        (data['latitude'] as num).toDouble(),
        (data['longitude'] as num).toDouble(),
      );
  final _Row data;
  final GeoPoint point;
  String get id => _str(data['id']);
  String get name => _str(data['name']);
  String get mapAppearance =>
      data['miniature']?['sha256'] as String? ?? theme.$2;
  bool get unlocked => data['unlocked'] == true;
  (String, String, IconData) get theme =>
      _placeKinds[data['kind']] ?? _placeKinds['other']!;
  List<_Row> memories(MemoweStore store) {
    final ids = _strings(data['memory_activity_ids']).toSet();
    return store.activities
        .where(
          (a) =>
              ids.contains(_str(a['id'])) &&
              a['withdrawn'] != true &&
              a['status'] == 'done',
        )
        .toList()
      ..sort(
        (a, b) => _str(
          b['actual_date'] ?? b['date'],
        ).compareTo(_str(a['actual_date'] ?? a['date'])),
      );
  }
}

List<_Spot> _spots(MemoweStore s) {
  final planet = s.state['planet'];
  if (planet is! Map) return [];
  return [
    for (final row in _rows(planet['locations']))
      if (row['latitude'] is num &&
          row['longitude'] is num &&
          (row['latitude'] as num).abs() <= 90 &&
          (row['longitude'] as num).abs() <= 180)
        _Spot(row),
  ];
}

String _coordinates(GeoPoint p) {
  final lat = p.latitude.abs().toStringAsFixed(3);
  final lng = p.longitude.abs().toStringAsFixed(3);
  return '$lat°${p.latitude < 0 ? 'S' : 'N'}   $lng°${p.longitude < 0 ? 'W' : 'E'}';
}

class _Toy extends StatelessWidget {
  const _Toy(
    this.asset, {
    required this.size,
    this.icon = Icons.public_rounded,
  });
  final String asset;
  final double size;
  final IconData icon;
  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: Image.asset(
      'assets/planet3d/$asset.png',
      width: size,
      height: size,
      fit: BoxFit.contain,
      filterQuality: FilterQuality.medium,
      errorBuilder: (_, _, _) => SizedBox.square(
        dimension: size,
        child: Icon(icon, size: size * .54, color: _skyMint),
      ),
    ),
  );
}

class _LandmarkArt extends StatefulWidget {
  const _LandmarkArt(this.spot, {required this.size});
  final _Spot spot;
  final double size;
  @override
  State<_LandmarkArt> createState() => _LandmarkArtState();
}

class _LandmarkArtState extends State<_LandmarkArt> {
  (MemoweStore, String, String)? source;
  Future<Uint8List>? bytes;

  @override
  Widget build(BuildContext context) {
    final spot = widget.spot, size = widget.size;
    final model = spot.data['miniature'];
    if (model is! Map) {
      source = null;
      bytes = null;
      return _Toy(spot.theme.$2, size: size, icon: spot.theme.$3);
    }
    final store = _World.of(context);
    final next = (store, spot.id, _str(model['sha256']));
    if (source != next) {
      source = next;
      bytes = store.readPlaceMiniaturePreview(spot.id);
    }
    return SizedBox.square(
      dimension: size,
      child: FutureBuilder<Uint8List>(
        key: ValueKey(next),
        future: bytes,
        builder: (_, image) => image.hasData
            ? Image.memory(
                image.data!,
                fit: BoxFit.contain,
                excludeFromSemantics: true,
              )
            : Icon(Icons.view_in_ar_rounded, size: size * .55, color: _faded),
      ),
    );
  }
}

class _Planet extends StatefulWidget {
  const _Planet();
  @override
  State<_Planet> createState() => _PlanetState();
}

class _PlanetState extends State<_Planet> {
  String? chosen;
  int focusRequest = 0;

  void choose(String id, {bool focus = true}) => setState(() {
    chosen = id;
    if (focus) focusRequest++;
  });

  Future<void> pick() async {
    final id = await _push<String>(context, const _PlanetAtlas());
    if (mounted && id != null) choose(id);
  }

  @override
  Widget build(BuildContext context) {
    final store = _World.of(context);
    final places = _spots(store).where((e) => e.unlocked).toList()
      ..sort((a, b) {
        final when = _str(
          b.data['first_memory_date'],
        ).compareTo(_str(a.data['first_memory_date']));
        return when == 0 ? a.id.compareTo(b.id) : when;
      });
    final index = places.indexWhere((p) => p.id == chosen);
    final selected = places.isEmpty ? null : places[math.max(0, index)];
    final planet = store.state['planet'];
    final level = planet is Map ? (planet['level'] as int? ?? 1) : 1;
    return LayoutBuilder(
      builder: (context, box) {
        final stageHeight = (box.maxHeight * .65).clamp(335.0, 620.0);
        return ListView(
          key: const PageStorageKey('planet-expedition'),
          padding: EdgeInsets.zero,
          children: [
            SizedBox(
              height: stageHeight,
              child: _OrbitStage(
                places: places,
                selected: selected,
                members: store.members,
                level: level,
                focusRequest: focusRequest,
                onSelect: (id) => choose(id),
                onCatalog: pick,
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
              child: selected == null
                  ? const _EmptyPlanet()
                  : _SelectedPlace(
                      spot: selected,
                      onPrevious: places.length < 2
                          ? null
                          : () => choose(
                              places[(places.indexOf(selected) - 1) %
                                      places.length]
                                  .id,
                            ),
                      onNext: places.length < 2
                          ? null
                          : () => choose(
                              places[(places.indexOf(selected) + 1) %
                                      places.length]
                                  .id,
                            ),
                    ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 18),
              child: LayoutBuilder(
                builder: (context, limits) => Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final venue in _venues)
                      SizedBox(
                        width: (limits.maxWidth - 8) / 2,
                        child: _PlanetDoor(
                          icon: venue.icon,
                          label: venue.title,
                          onTap: () => _enterVenue(context, venue.kind),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _EmptyPlanet extends StatelessWidget {
  const _EmptyPlanet();
  @override
  Widget build(BuildContext context) => _Panel(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          '第一块土地等着你们',
          style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 4),
        const Text('在记恋里给已发生的活动标上真实坐标，它就会长成星球上的地标。'),
      ],
    ),
  );
}

class _PlanetDoor extends StatelessWidget {
  const _PlanetDoor({
    required this.icon,
    required this.label,
    required this.onTap,
  });
  final String label;
  final IconData icon;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => OutlinedButton.icon(
    style: OutlinedButton.styleFrom(
      foregroundColor: _ink,
      minimumSize: const Size(0, 46),
      backgroundColor: const Color(0xFFFFFEFA),
      side: const BorderSide(color: _line),
    ),
    onPressed: onTap,
    icon: Icon(icon, size: 18),
    label: Text(label, style: const TextStyle(fontWeight: FontWeight.w700)),
  );
}

class _SelectedPlace extends StatelessWidget {
  const _SelectedPlace({required this.spot, this.onPrevious, this.onNext});
  final _Spot spot;
  final VoidCallback? onPrevious, onNext;
  @override
  Widget build(BuildContext context) {
    final story = spot.memories(_World.of(context));
    final latest = story.isEmpty ? null : story.first;
    return _Panel(
      pad: const EdgeInsets.fromLTRB(12, 11, 12, 10),
      child: Column(
        children: [
          Row(
            children: [
              DecoratedBox(
                decoration: BoxDecoration(
                  color: const Color(0xFFF3F0DE),
                  borderRadius: BorderRadius.circular(15),
                ),
                child: _LandmarkArt(spot, size: 56),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      spot.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 20,
                      ),
                    ),
                    Text(
                      latest == null ? spot.theme.$1 : _str(latest['title']),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13, color: _faded),
                    ),
                  ],
                ),
              ),
              if (onPrevious != null)
                IconButton(
                  tooltip: '上个地点',
                  onPressed: onPrevious,
                  icon: const Icon(Icons.chevron_left),
                  visualDensity: VisualDensity.compact,
                ),
              if (onNext != null)
                IconButton(
                  tooltip: '下个地点',
                  onPressed: onNext,
                  icon: const Icon(Icons.chevron_right),
                  visualDensity: VisualDensity.compact,
                ),
            ],
          ),
          const SizedBox(height: 9),
          Wrap(
            alignment: WrapAlignment.start,
            spacing: 3,
            runSpacing: 4,
            children: [
              FilledButton.icon(
                onPressed: () => _enterPlaceWorld(context, spot.data),
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFF285B51),
                  minimumSize: const Size(100, 42),
                  padding: const EdgeInsets.symmetric(horizontal: 13),
                ),
                icon: const Icon(Icons.door_front_door_outlined, size: 18),
                label: const Text('进入地点'),
              ),
              TextButton(
                onPressed: () => _editLandmarkModels(context, spot.data),
                child: const Text('定制地标'),
              ),
              TextButton(
                onPressed: () => _openPlaceAtlas(context, spot.data),
                child: const Text('实地地图'),
              ),
              TextButton(
                onPressed: () => _push(context, _PlaceMemories(spot.id)),
                child: const Text('这里的回忆'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _PlanetAtlas extends StatelessWidget {
  const _PlanetAtlas();
  @override
  Widget build(BuildContext context) {
    final places = _spots(
      _World.of(context),
    ).where((spot) => spot.unlocked).toList();
    return Scaffold(
      appBar: SearchAppBar(title: const Text('地点图鉴')),
      body: places.isEmpty
          ? const Padding(
              padding: EdgeInsets.all(24),
              child: _Empty(
                '还没有共同地标',
                '在记恋里给已发生的活动标上地点，就能在这里看到它。',
                Icons.travel_explore_rounded,
              ),
            )
          : ListView.separated(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
              itemCount: places.length,
              separatorBuilder: (_, _) => const Divider(height: 1),
              itemBuilder: (context, index) {
                final spot = places[index];
                return ListTile(
                  key: ValueKey('catalog-${spot.id}'),
                  contentPadding: const EdgeInsets.symmetric(vertical: 5),
                  leading: _LandmarkArt(spot, size: 54),
                  title: Text(spot.name),
                  subtitle: Text(_coordinates(spot.point)),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.pop(context, spot.id),
                );
              },
            ),
    );
  }
}

class _PlaceMemories extends StatelessWidget {
  const _PlaceMemories(this.id);
  final String id;
  @override
  Widget build(BuildContext context) {
    final store = _World.of(context);
    final matching = _spots(store).where((p) => p.id == id);
    if (matching.isEmpty) {
      return Scaffold(
        appBar: SearchAppBar(title: const Text('地点回忆')),
        body: const Center(child: Text('这个地点已移除')),
      );
    }
    final spot = matching.first, memories = spot.memories(store);
    return Scaffold(
      appBar: SearchAppBar(title: Text(spot.name)),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(18, 8, 18, 26),
        children: [
          Row(
            children: [
              _LandmarkArt(spot, size: 78),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      spot.theme.$1,
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 18,
                      ),
                    ),
                    Text(
                      _coordinates(spot.point),
                      style: const TextStyle(fontSize: 12, color: _faded),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          const _SectionHeading('这里的回忆'),
          const SizedBox(height: 8),
          for (final a in memories) _PlaceMemory(a),
          if (memories.isEmpty) const Text('等约定成行，这里就能翻到你们的故事。'),
          const SizedBox(height: 9),
          OutlinedButton.icon(
            onPressed: () => _editActivity(
              context,
              place: spot.name,
              parent: memories.isEmpty ? null : memories.first,
            ),
            icon: const Icon(Icons.event_outlined),
            label: const Text('再约一次'),
          ),
        ],
      ),
    );
  }
}

class _PlaceMemory extends StatelessWidget {
  const _PlaceMemory(this.activity);
  final _Row activity;

  @override
  Widget build(BuildContext context) {
    final store = _World.of(context);
    final source = _withId(store.messages, activity['source_id']);
    final shared = [
      ..._rows(activity['contributions']).reversed,
      if (source != null &&
          (_str(source['activity_id']).isEmpty ||
              source['activity_id'] == activity['id']))
        source,
    ].where((entry) => entry['withdrawn'] != true && entry['pending'] != true);
    final quote = shared
        .where((entry) => _str(entry['text']).trim().isNotEmpty)
        .firstOrNull;
    final hasOriginal = shared.any(
      (entry) => _str(entry['asset_id']).isNotEmpty,
    );
    final people = _rows(
      activity['people'],
    ).map((p) => _str(p['name'])).where((n) => n.isNotEmpty).toSet();
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: _Panel(
        onTap: () => _push(context, _ActivityDetail(_str(activity['id']))),
        pad: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              [
                _str(activity['actual_date'] ?? activity['date']),
                ...people,
              ].where((s) => s.isNotEmpty).join(' · '),
              style: const TextStyle(color: _faded, fontSize: 12),
            ),
            const SizedBox(height: 4),
            Text(
              _str(activity['title']),
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
            ),
            if (quote != null) ...[
              const SizedBox(height: 8),
              Text(
                '“${_str(quote['text']).trim()}”',
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
              ),
            ],
            if (hasOriginal) ...[
              const SizedBox(height: 7),
              const Row(
                children: [
                  Icon(Icons.collections_outlined, size: 15),
                  SizedBox(width: 5),
                  Text('原件收藏', style: TextStyle(fontSize: 12)),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _OrbitStage extends StatefulWidget {
  const _OrbitStage({
    required this.places,
    required this.selected,
    required this.focusRequest,
    required this.members,
    required this.level,
    required this.onSelect,
    required this.onCatalog,
  });
  final List<_Spot> places;
  final _Spot? selected;
  final int focusRequest, level;
  final List<_Row> members;
  final ValueChanged<String> onSelect;
  final VoidCallback onCatalog;
  @override
  State<_OrbitStage> createState() => _OrbitStageState();
}

class _OrbitStageState extends State<_OrbitStage>
    with SingleTickerProviderStateMixin {
  static const _landingZoom = 1.5;
  GeoPoint camera = const GeoPoint(7, 0);
  double zoom = 1, initialZoom = 1;
  bool descending = false;
  late final AnimationController flight;
  ui.FragmentShader? material;
  ui.Image? worldSurface;

  @override
  void initState() {
    super.initState();
    _target();
    flight = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 360),
    );
    _loadMaterial();
  }

  Future<void> _loadMaterial() async {
    ui.FragmentShader? shader;
    ui.Image? world;
    try {
      shader = (await ui.FragmentProgram.fromAsset(
        'shaders/toy_globe.frag',
      )).fragmentShader();
      world = await _earthTexture();
    } catch (_) {
      // The bundled Blender still is available on renderers without runtime shaders.
    }
    if (!mounted) {
      shader?.dispose();
      world?.dispose();
      return;
    }
    setState(() {
      material = shader;
      worldSurface = world;
    });
  }

  @override
  void dispose() {
    flight.dispose();
    material?.dispose();
    worldSurface?.dispose();
    super.dispose();
  }

  void _target() {
    camera = widget.selected?.point ?? const GeoPoint(7, 0);
    initialZoom = zoom = 1;
  }

  @override
  void didUpdateWidget(_OrbitStage old) {
    super.didUpdateWidget(old);
    if (!descending &&
        (widget.focusRequest != old.focusRequest ||
            widget.selected?.id != old.selected?.id)) {
      _target();
    }
  }

  Future<void> _land(_Spot spot) async {
    if (descending) return;
    final from = camera;
    final lon = wrapLongitude(spot.point.longitude - from.longitude);
    final startZoom = zoom;
    setState(() => descending = true);
    if (widget.selected?.id != spot.id) widget.onSelect(spot.id);
    void frame() {
      final t = Curves.easeInOutCubic.transform(flight.value);
      setState(() {
        camera = GeoPoint(
          from.latitude + (spot.point.latitude - from.latitude) * t,
          wrapLongitude(from.longitude + lon * t),
        );
        zoom = startZoom + (3.3 - startZoom) * t;
      });
    }

    flight.addListener(frame);
    try {
      if (!MediaQuery.disableAnimationsOf(context)) {
        await flight.forward(from: 0).orCancel;
      }
      if (!mounted) return;
      final location = _withId(_World.of(context).mapLocations, spot.id);
      if (location != null && location['unlocked'] == true) {
        await _enterDistrict(context, location);
      }
    } on TickerCanceled {
      return;
    } finally {
      if (mounted) {
        flight.removeListener(frame);
        setState(() {
          descending = false;
          _target();
        });
      }
    }
  }

  void _setZoom(double next, _Spot? landing) {
    if (descending) return;
    if (next >= _landingZoom && landing != null) {
      _land(landing);
    } else {
      setState(() => zoom = next.clamp(.7, 1.8));
    }
  }

  Future<void> _openCluster(List<_Spot> group) async {
    if (group.length == 1) {
      widget.onSelect(group.first.id);
      return;
    }
    final result = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 0, 20, 6),
              child: Text(
                '这里的地标',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
              ),
            ),
            for (final spot in group)
              ListTile(
                leading: _LandmarkArt(spot, size: 48),
                title: Text(spot.name),
                subtitle: Text(_coordinates(spot.point)),
                onTap: () => Navigator.pop(context, spot.id),
              ),
          ],
        ),
      ),
    );
    if (mounted && result != null) widget.onSelect(result);
  }

  @override
  Widget build(BuildContext context) {
    final store = _World.of(context);
    final texture = worldSurface;
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(end: planetRadiusFraction(widget.places.length)),
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 650),
      curve: Curves.easeOutCubic,
      builder: (context, sizeFraction, _) => LayoutBuilder(
        builder: (context, box) {
          final width = box.maxWidth, height = box.maxHeight;
          final center = Offset(width * .515, height * .545);
          final radius = math.min(width, height * 1.12) * sizeFraction * zoom;
          final groups = <_MarkerGroup>[];
          for (final place in widget.places) {
            final p = projectGlobe(place.point, camera);
            if (!p.visible) continue;
            final foot = center + Offset(p.x, p.y) * radius;
            _MarkerGroup? near;
            for (final g in groups) {
              if ((g.foot - foot).distance < 44) {
                near = g;
                break;
              }
            }
            if (near == null) {
              groups.add(_MarkerGroup(place, foot, p.depth));
            } else {
              near.spots.add(place);
              if (place.id == widget.selected?.id) {
                near.foot = foot;
                near.depth = p.depth;
                near.representative = place;
              }
            }
          }
          groups.sort((a, b) => a.depth.compareTo(b.depth));
          final planetBounds = Rect.fromCircle(center: center, radius: radius);
          return ClipRect(
            child: Stack(
              children: [
                Positioned.fill(
                  child: Semantics(
                    label: '星球，单指旋转，双指放大进入地标所在的街区',
                    child: GestureDetector(
                      key: const ValueKey('interactive-planet'),
                      behavior: HitTestBehavior.opaque,
                      onScaleStart: (_) => initialZoom = zoom,
                      onScaleUpdate: (d) {
                        if (descending) return;
                        if (d.pointerCount >= 2) {
                          _Spot? landing;
                          var nearest = radius * .75;
                          for (final group in groups) {
                            final distance =
                                (group.foot - d.localFocalPoint).distance;
                            if (distance <= nearest) {
                              nearest = distance;
                              landing = group.representative;
                            }
                          }
                          _setZoom(initialZoom * d.scale, landing);
                        } else {
                          final delta = d.focalPointDelta;
                          setState(() {
                            camera = GeoPoint(
                              (camera.latitude + delta.dy * 95 / radius).clamp(
                                -89.9,
                                89.9,
                              ),
                              wrapLongitude(
                                camera.longitude - delta.dx * 95 / radius,
                              ),
                            );
                          });
                        }
                      },
                      child: Stack(
                        clipBehavior: Clip.hardEdge,
                        children: [
                          Positioned.fill(
                            child: CustomPaint(
                              painter: _SkyPainter(center, radius),
                            ),
                          ),
                          if (texture != null && material != null)
                            Positioned.fill(
                              child: CustomPaint(
                                painter: _GlobePainter(
                                  material!,
                                  texture,
                                  center,
                                  radius,
                                  camera,
                                ),
                              ),
                            )
                          else
                            Positioned.fromRect(
                              rect: planetBounds,
                              child: _Toy('globe', size: radius * 2),
                            ),
                          if (widget.selected case final spot?)
                            Positioned.fill(
                              child: GestureDetector(
                                behavior: HitTestBehavior.translucent,
                                onDoubleTap: () => _land(spot),
                              ),
                            ),
                          for (final g in groups)
                            ..._marker(
                              g,
                              radius,
                              widget.selected?.id == g.representative.id,
                            ),
                          Positioned.fill(
                            child: IgnorePointer(
                              child: CustomPaint(
                                painter: _RingFront(center, radius),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                Positioned(
                  left: 18,
                  top: 13,
                  right: 14,
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                const Flexible(
                                  child: Text(
                                    '我们的星球',
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontSize: 26,
                                      fontWeight: FontWeight.w800,
                                      letterSpacing: -.6,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                DecoratedBox(
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(30),
                                    color: _cream,
                                  ),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 7,
                                      vertical: 3,
                                    ),
                                    child: Text(
                                      'Lv.${widget.level}',
                                      style: const TextStyle(
                                        fontSize: 10,
                                        color: _spaceNavy,
                                        fontWeight: FontWeight.w900,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      _SkyButton(
                        icon: Icons.map_outlined,
                        label: '图鉴',
                        onTap: widget.onCatalog,
                      ),
                    ],
                  ),
                ),
                Positioned(
                  right: 10,
                  bottom: 58,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _SkyButton(
                        icon: Icons.add_rounded,
                        label: '放大星球',
                        compact: true,
                        onTap: () => _setZoom(zoom * 1.25, widget.selected),
                      ),
                      const SizedBox(height: 4),
                      _SkyButton(
                        icon: Icons.remove_rounded,
                        label: '缩小星球',
                        compact: true,
                        onTap: () => _setZoom(zoom / 1.25, null),
                      ),
                      const SizedBox(height: 4),
                      _SkyButton(
                        icon: Icons.my_location_rounded,
                        label: '重新居中',
                        compact: true,
                        onTap: () => setState(_target),
                      ),
                    ],
                  ),
                ),
                if (widget.members.isNotEmpty)
                  Positioned(
                    left: 8,
                    bottom: 40,
                    child: Semantics(
                      button: true,
                      label: '星球居民',
                      child: GestureDetector(
                        onTap: () => _showResidents(context),
                        child: SizedBox(
                          width: 117,
                          height: 86,
                          child: Stack(
                            clipBehavior: Clip.none,
                            children: [
                              Positioned(
                                left: 4,
                                right: 4,
                                bottom: 1,
                                child: Transform.rotate(
                                  angle: -.08,
                                  child: Container(
                                    height: 22,
                                    decoration: BoxDecoration(
                                      borderRadius: BorderRadius.circular(40),
                                      border: Border.all(
                                        color: const Color(0xFFE5CC97),
                                        width: 2,
                                      ),
                                      gradient: const LinearGradient(
                                        begin: Alignment.topCenter,
                                        end: Alignment.bottomCenter,
                                        colors: [
                                          Color(0xFFDCC594),
                                          Color(0xFFA88364),
                                          Color(0xFF786778),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              for (final (i, m)
                                  in widget.members.take(2).indexed)
                                Positioned(
                                  left: i == 0 ? 1 : 43,
                                  bottom: i == 0 ? 5 : 9,
                                  child: _Toy(
                                    'resident_${_residentModelIndex(store, m)}',
                                    size: i == 0 ? 72 : 65,
                                    icon: Icons.person,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                Positioned(
                  left: 15,
                  bottom: 9,
                  child: FilledButton.icon(
                    key: const ValueKey('enter-district'),
                    onPressed: descending
                        ? null
                        : () => _enterTownSquare(context),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(0, 36),
                      foregroundColor: _spaceNavy,
                      backgroundColor: _skyMint,
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                    ),
                    icon: const Icon(Icons.directions_walk_rounded, size: 17),
                    label: const Text(
                      '进入街区',
                      style: TextStyle(fontWeight: FontWeight.w800),
                    ),
                  ),
                ),
                if (widget.selected != null)
                  const Positioned(
                    right: 16,
                    bottom: 19,
                    child: Text(
                      '双指放大，落到街区',
                      style: TextStyle(color: Color(0xFFBBCDD4), fontSize: 11),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }

  List<Widget> _marker(_MarkerGroup g, double radius, bool selected) {
    final s = ((radius * .59).clamp(58.0, 94.0)) * (.62 + .38 * g.depth);
    final foot = g.foot;
    final neighboring = <String>{};
    final otherThemes = g.spots
        .where(
          (spot) =>
              spot.id != g.representative.id &&
              spot.mapAppearance != g.representative.mapAppearance &&
              neighboring.add(spot.mapAppearance),
        )
        .take(2)
        .toList();
    return [
      Positioned(
        left: foot.dx - s * .26,
        top: foot.dy - s * .09,
        width: s * .52,
        height: s * .15,
        child: IgnorePointer(
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: const Color(0x4733342B),
              border: selected ? Border.all(color: _cream, width: 2) : null,
              borderRadius: const BorderRadius.all(Radius.elliptical(45, 12)),
            ),
          ),
        ),
      ),
      Positioned(
        left: foot.dx - s / 2,
        top: foot.dy - s * .90,
        width: s,
        height: s,
        child: Semantics(
          button: true,
          label: g.spots.length > 1 ? '选择相邻地标' : '探索${g.representative.name}',
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => _openCluster(g.spots),
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                for (final entry in otherThemes.indexed)
                  Positioned(
                    left: entry.$1 == 0 ? -s * .17 : s * .65,
                    top: entry.$1 == 0 ? s * .31 : s * .22,
                    child: _LandmarkArt(entry.$2, size: s * .54),
                  ),
                _LandmarkArt(g.representative, size: s),
                if (g.spots.length > 1)
                  Positioned(
                    right: -2,
                    top: 0,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: _cream,
                        borderRadius: BorderRadius.circular(15),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        child: Text(
                          '${g.spots.length}',
                          style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 11,
                            color: _spaceNavy,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
      if (selected)
        Positioned(
          left: foot.dx - 88,
          top: foot.dy + 3,
          width: 176,
          child: IgnorePointer(
            child: Center(
              child: Container(
                constraints: const BoxConstraints(maxWidth: 158),
                decoration: BoxDecoration(
                  color: const Color(0xEE243746),
                  border: Border.all(color: _cream, width: 1),
                  borderRadius: BorderRadius.circular(12),
                ),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                child: Text(
                  g.representative.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                    fontSize: 11,
                  ),
                ),
              ),
            ),
          ),
        ),
    ];
  }
}

class _MarkerGroup {
  _MarkerGroup(this.representative, this.foot, this.depth)
    : spots = [representative];
  _Spot representative;
  Offset foot;
  double depth;
  final List<_Spot> spots;
}

class _SkyButton extends StatelessWidget {
  const _SkyButton({
    required this.icon,
    required this.label,
    required this.onTap,
    this.compact = false,
  });
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool compact;
  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: label,
    child: Tooltip(
      message: label,
      child: Material(
        color: const Color(0xD525394B),
        shape: const StadiumBorder(side: BorderSide(color: Color(0x615E7A89))),
        child: InkWell(
          onTap: onTap,
          customBorder: const StadiumBorder(),
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: compact ? 6 : 11,
              vertical: compact ? 5 : 7,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: compact ? 18 : 16, color: Colors.white),
                if (!compact) ...[
                  const SizedBox(width: 5),
                  Text(
                    label,
                    style: const TextStyle(
                      fontSize: 12,
                      color: Colors.white,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

Future<void> _showResidents(BuildContext context) => showModalBottomSheet<void>(
  context: context,
  showDragHandle: true,
  builder: (context) {
    final store = _World.of(context);
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 0, 18, 22),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const _Heading('星球居民'),
            const SizedBox(height: 12),
            Row(
              children: [
                for (final member in store.members)
                  Expanded(
                    child: Column(
                      children: [
                        _Toy(
                          'resident_${_residentModelIndex(store, member)}',
                          size: 115,
                          icon: Icons.person,
                        ),
                        Text(
                          _str(member['name']),
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 16,
                          ),
                        ),
                        if (_subjectArt(store, 'resident', member['id']) case {
                          'status': 'ready',
                          'asset_id': final String id,
                        } when id.isNotEmpty)
                          TextButton(
                            onPressed: () => _action(
                              context,
                              () => store.openAsset(id, context: context),
                            ),
                            child: const Text('查看 AI 原画'),
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  },
);

class _SkyPainter extends CustomPainter {
  _SkyPainter(this.center, this.radius);
  final Offset center;
  final double radius;
  static final _stars = () {
    final random = math.Random(9913);
    return List.generate(
      84,
      (_) => (random.nextDouble(), random.nextDouble(), random.nextDouble()),
    );
  }();
  @override
  void paint(Canvas c, Size size) {
    final box = Offset.zero & size;
    c.drawRect(
      box,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF172339), Color(0xFF254254), Color(0xFF20304C)],
        ).createShader(box),
    );
    final halo = Rect.fromCircle(center: center, radius: radius * 1.53);
    c.drawOval(
      halo,
      Paint()
        ..shader = const RadialGradient(
          colors: [Color(0x6F7CC7B3), Color(0x3977AFB2), Color(0x0064B6B3)],
          stops: [0, .59, 1],
        ).createShader(halo),
    );
    final p = Paint()..strokeCap = StrokeCap.round;
    for (final star in _stars) {
      final at = Offset(star.$1 * size.width, star.$2 * size.height);
      p.color = star.$3 > .91
          ? _cream
          : Color.lerp(
              const Color(0x4D9DAFB7),
              const Color(0xFFD1EEE0),
              star.$3,
            )!;
      if (star.$3 > .91) {
        p.strokeWidth = 1.1;
        c.drawLine(at - const Offset(3.5, 0), at + const Offset(3.5, 0), p);
        c.drawLine(at - const Offset(0, 3.5), at + const Offset(0, 3.5), p);
      } else {
        c.drawCircle(at, .45 + star.$3 * .8, p);
      }
    }
    c.save();
    c.translate(center.dx, center.dy);
    c.rotate(-.23);
    final orbit = Rect.fromCenter(
      center: Offset.zero,
      width: radius * 2.56,
      height: radius * .57,
    );
    c.drawOval(
      orbit,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.45
        ..color = const Color(0x99BDAF95),
    );
    c.restore();
  }

  @override
  bool shouldRepaint(_SkyPainter old) =>
      old.center != center || old.radius != radius;
}

class _RingFront extends CustomPainter {
  const _RingFront(this.center, this.radius);
  final Offset center;
  final double radius;
  @override
  void paint(Canvas c, Size s) {
    c.save();
    c.translate(center.dx, center.dy);
    c.rotate(-.23);
    final orbit = Rect.fromCenter(
      center: Offset.zero,
      width: radius * 2.56,
      height: radius * .57,
    );
    c.drawArc(
      orbit,
      .08,
      math.pi - .16,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = const Color(0x98E8D3A7),
    );
    c.restore();
  }

  @override
  bool shouldRepaint(_RingFront old) =>
      old.center != center || old.radius != radius;
}

class _GlobePainter extends CustomPainter {
  const _GlobePainter(
    this.shader,
    this.texture,
    this.center,
    this.radius,
    this.camera,
  );
  final ui.FragmentShader shader;
  final ui.Image texture;
  final Offset center;
  final double radius;
  final GeoPoint camera;
  @override
  void paint(Canvas c, Size s) {
    shader.setFloat(0, center.dx);
    shader.setFloat(1, center.dy);
    shader.setFloat(2, radius);
    shader.setFloat(3, camera.longitude * math.pi / 180);
    shader.setFloat(4, camera.latitude * math.pi / 180);
    shader.setImageSampler(0, texture);
    c.drawRect(
      Rect.fromCircle(center: center, radius: radius + 1),
      Paint()..shader = shader,
    );
  }

  @override
  bool shouldRepaint(_GlobePainter old) =>
      old.center != center ||
      old.radius != radius ||
      old.camera != camera ||
      old.texture != texture ||
      old.shader != shader;
}

Future<ui.Image> _earthTexture() async {
  const w = 1024.0, h = 512.0;
  final polygons =
      jsonDecode(await rootBundle.loadString('assets/cartography/land.json'))
          as List;
  final recorder = ui.PictureRecorder(), canvas = Canvas(recorder);
  canvas.drawColor(const Color(0xFF80CBCC), BlendMode.src);
  final coast = Paint()
    ..color = const Color(0xFFBAE8D2)
    ..style = PaintingStyle.stroke
    ..strokeWidth = 3.2
    ..strokeJoin = StrokeJoin.round;
  final land = Paint()..color = const Color(0xFFADD28D);
  for (final polygon in polygons) {
    final ring = polygon as List;
    if (ring.length < 3) continue;
    final path = Path();
    double? previous;
    for (final data in ring) {
      final pair = data as List;
      var lon = (pair[0] as num).toDouble();
      if (previous != null) {
        lon = previous + wrapLongitude(lon - previous);
      }
      final dx = (lon + 180) / 360 * w, dy = (90 - (pair[1] as num)) / 180 * h;
      if (previous == null) {
        path.moveTo(dx, dy);
      } else {
        path.lineTo(dx, dy);
      }
      previous = lon;
    }
    path.close();
    for (final shift in [-w, 0.0, w]) {
      final copy = shift == 0 ? path : path.shift(Offset(shift, 0));
      canvas.drawPath(copy, coast);
      canvas.drawPath(copy, land);
    }
  }
  final picture = recorder.endRecording();
  try {
    return await picture.toImage(w.toInt(), h.toInt());
  } finally {
    picture.dispose();
  }
}
