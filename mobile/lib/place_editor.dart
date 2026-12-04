part of 'app.dart';

_Row? _existingPin(MemoweStore store, _Row? activity, String label) {
  final links = activity?['locations'];
  if (links is! Map || links[label] == null) return null;
  return {'location_id': links[label]};
}

Future<_Row?> _pickPlace(BuildContext context, String label, {_Row? initial}) {
  return _push<_Row>(context, _PlaceEditor(label: label, initial: initial));
}

Future<void> _editPlacePin(
  BuildContext context,
  _Row activity,
  String label,
) async {
  final store = _World.of(context);
  final pin = await _pickPlace(
    context,
    label,
    initial: _existingPin(store, activity, label),
  );
  if (pin == null || !context.mounted) return;
  final payload = Map<String, dynamic>.of(pin)..remove('label');
  await _action(
    context,
    () => store.bindMapPlace(_str(activity['id']), label, payload),
  );
}

Future<void> _openPlaceAtlas(BuildContext context, _Row place) async {
  final coordinates = GeoPoint(
    (place['latitude'] as num).toDouble(),
    (place['longitude'] as num).toDouble(),
  );
  await _push<void>(
    context,
    Scaffold(
      appBar: SearchAppBar(title: const Text('实地地图')),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: Builder(
              builder: (context) {
                final current = _withId(
                  _World.of(context).mapLocations,
                  _str(place['id']),
                );
                return _StreetMap(
                  key: ValueKey(current?['miniature']?['sha256']),
                  value: coordinates,
                  miniatureId:
                      current?['unlocked'] == true &&
                          current?['miniature'] != null
                      ? _str(current?['id'])
                      : null,
                );
              },
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(22, 16, 22, 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _str(place['name']),
                    style: const TextStyle(
                      fontSize: 23,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 4),
                  SelectableText(
                    _coordinates(coordinates),
                    style: const TextStyle(color: _faded),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

class _PlaceEditor extends StatefulWidget {
  const _PlaceEditor({required this.label, this.initial});
  final String label;
  final _Row? initial;
  @override
  State<_PlaceEditor> createState() => _PlaceEditorState();
}

class _PlaceEditorState extends State<_PlaceEditor> {
  late final label = TextEditingController(text: widget.label);
  final latitude = TextEditingController(), longitude = TextEditingController();
  GeoPoint? point;
  String? selectedId, error;
  String kind = 'other';
  bool didLoad = false, locating = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (didLoad) return;
    didLoad = true;
    final initial = widget.initial;
    if (initial == null) return;
    final row = initial['location_id'] == null
        ? initial
        : _withId(_World.of(context).mapLocations, initial['location_id']);
    if (row != null && row['latitude'] is num && row['longitude'] is num) {
      loadLocation(row);
    }
  }

  @override
  void dispose() {
    label.dispose();
    latitude.dispose();
    longitude.dispose();
    super.dispose();
  }

  void setCoordinates(GeoPoint value) {
    point = value;
    latitude.text = value.latitude.toStringAsFixed(6);
    longitude.text = value.longitude.toStringAsFixed(6);
    selectedId = null;
    error = null;
  }

  void loadLocation(_Row row) {
    setCoordinates(
      GeoPoint(
        (row['latitude'] as num).toDouble(),
        (row['longitude'] as num).toDouble(),
      ),
    );
    selectedId = row['id'] as String?;
    kind = _placeKinds.containsKey(row['kind'])
        ? row['kind'] as String
        : 'other';
    if (widget.label.trim().isEmpty && _str(row['name']).isNotEmpty) {
      label.text = _str(row['name']);
    }
  }

  GeoPoint? readCoordinates() {
    final lat = double.tryParse(latitude.text.trim());
    final lng = double.tryParse(longitude.text.trim());
    if (lat == null ||
        !lat.isFinite ||
        lat.abs() > 90 ||
        lng == null ||
        !lng.isFinite ||
        lng.abs() > 180) {
      return null;
    }
    return GeoPoint(lat, lng);
  }

  Future<void> locate() async {
    setState(() {
      locating = true;
      error = null;
    });
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        throw const FormatException('位置服务已关闭，可以在地图上点选或输入坐标。');
      }
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission != LocationPermission.always &&
          permission != LocationPermission.whileInUse) {
        throw const FormatException('尚未获得定位权限，可以在地图上点选或输入坐标。');
      }
      final position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 18),
        ),
      );
      if (mounted) {
        setState(
          () => setCoordinates(GeoPoint(position.latitude, position.longitude)),
        );
      }
    } on FormatException catch (e) {
      if (mounted) setState(() => error = e.message);
    } catch (_) {
      if (mounted) setState(() => error = '暂时读不到手机位置，请在地图上点选或输入坐标。');
    } finally {
      if (mounted) setState(() => locating = false);
    }
  }

  void save() {
    final name = label.text.trim();
    final location = readCoordinates();
    if (name.isEmpty || location == null) {
      setState(
        () => error = name.isEmpty
            ? '请填入地点名称。'
            : '请输入有效坐标，纬度为 −90 至 90，经度为 −180 至 180。',
      );
      return;
    }
    Navigator.pop(context, <String, dynamic>{
      'label': name,
      if (selectedId != null)
        'location_id': selectedId
      else ...{
        'latitude': location.latitude,
        'longitude': location.longitude,
        'kind': kind,
      },
    });
  }

  Future<void> chooseKnown() async {
    final places = _World.of(context).mapLocations;
    final value = await showModalBottomSheet<_Row>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text(
                '已收藏的地点',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
              ),
            ),
            for (final row in places)
              ListTile(
                title: Text(_str(row['name'])),
                leading: Icon(
                  (_placeKinds[row['kind']] ?? _placeKinds['other']!).$3,
                ),
                subtitle: Text(
                  _coordinates(
                    GeoPoint(
                      (row['latitude'] as num).toDouble(),
                      (row['longitude'] as num).toDouble(),
                    ),
                  ),
                ),
                onTap: () => Navigator.pop(context, row),
              ),
          ],
        ),
      ),
    );
    if (value != null && mounted) setState(() => loadLocation(value));
  }

  @override
  Widget build(BuildContext context) {
    final saved = _World.of(context).mapLocations;
    return Scaffold(
      appBar: SearchAppBar(
        title: const Text('给地点定位'),
        actions: [TextButton(onPressed: save, child: const Text('保存'))],
      ),
      body: SafeArea(
        top: false,
        child: ListView(
          children: [
            SizedBox(
              height: (MediaQuery.sizeOf(context).height * .37).clamp(220, 360),
              child: _StreetMap(
                value: point,
                onPicked: (value) => setState(() => setCoordinates(value)),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 12, 18, 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 9,
                    children: [
                      OutlinedButton.icon(
                        onPressed: locating ? null : locate,
                        icon: const Icon(Icons.my_location, size: 18),
                        label: Text(locating ? '正在定位…' : '使用当前位置'),
                      ),
                      if (saved.isNotEmpty)
                        TextButton.icon(
                          onPressed: chooseKnown,
                          icon: const Icon(Icons.bookmarks_outlined, size: 17),
                          label: const Text('从已收藏地点选择'),
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  if (widget.label.trim().isEmpty)
                    TextField(
                      controller: label,
                      maxLength: 100,
                      decoration: const InputDecoration(
                        labelText: '地点名称',
                        counterText: '',
                      ),
                    )
                  else
                    Text(
                      widget.label,
                      style: const TextStyle(
                        fontSize: 21,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          key: const ValueKey('pin-latitude'),
                          controller: latitude,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                            signed: true,
                          ),
                          onChanged: (_) => setState(() {
                            selectedId = null;
                            error = null;
                          }),
                          decoration: const InputDecoration(
                            labelText: '纬度',
                            hintText: '−90 … 90',
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: TextField(
                          key: const ValueKey('pin-longitude'),
                          controller: longitude,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                            signed: true,
                          ),
                          onChanged: (_) => setState(() {
                            selectedId = null;
                            error = null;
                          }),
                          decoration: const InputDecoration(
                            labelText: '经度',
                            hintText: '−180 … 180',
                          ),
                        ),
                      ),
                    ],
                  ),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: () {
                        final p = readCoordinates();
                        if (p == null) {
                          setState(() => error = '请先填写有效的纬度和经度。');
                          return;
                        }
                        setState(() => point = p);
                      },
                      child: const Text('在地图上预览坐标'),
                    ),
                  ),
                  const _SectionHeading('地点类型'),
                  const SizedBox(height: 5),
                  Wrap(
                    spacing: 6,
                    children: [
                      for (final k in [
                        'dining',
                        'park',
                        'cinema',
                        'home',
                        'station',
                        'landmark',
                        'other',
                      ])
                        ChoiceChip(
                          label: Text(_placeKinds[k]!.$1),
                          selected: kind == k,
                          onSelected: (_) => setState(() {
                            if (kind != k) selectedId = null;
                            kind = k;
                          }),
                        ),
                    ],
                  ),
                  if (error != null)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Text(
                        error!,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: save,
                    icon: const Icon(Icons.push_pin_outlined, size: 18),
                    label: const Text('使用这个地点'),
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

class _StreetMap extends StatefulWidget {
  const _StreetMap({super.key, this.value, this.onPicked, this.miniatureId});
  final String? miniatureId;
  final GeoPoint? value;
  final ValueChanged<GeoPoint>? onPicked;
  @override
  State<_StreetMap> createState() => _StreetMapState();
}

class _StreetMapState extends State<_StreetMap> {
  WebViewController? web;
  bool loaded = false, unavailable = false;

  @override
  void initState() {
    super.initState();
    setup();
  }

  Future<void> setup() async {
    try {
      final controller = WebViewController();
      await controller.setJavaScriptMode(JavaScriptMode.unrestricted);
      await controller.addJavaScriptChannel(
        'AtlasChannel',
        onMessageReceived: (message) {
          if (!mounted) return;
          try {
            final event = jsonDecode(message.message);
            if (event is! Map) return;
            if (event['type'] == 'unavailable') {
              setState(() => unavailable = true);
              return;
            }
            final lat = event['lat'], lng = event['lng'];
            if (event['type'] == 'pin' &&
                lat is num &&
                lng is num &&
                lat.abs() <= 90 &&
                lng.abs() <= 180) {
              fromMap = true;
              widget.onPicked?.call(GeoPoint(lat.toDouble(), lng.toDouble()));
            }
          } on FormatException {
            return;
          }
        },
      );
      await controller.setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: (event) {
            final uri = Uri.tryParse(event.url);
            final local =
                uri?.scheme == 'file' ||
                uri?.scheme == 'about' ||
                uri?.host == 'appassets.androidplatform.net';
            return local
                ? NavigationDecision.navigate
                : NavigationDecision.prevent;
          },
          onPageFinished: (_) async {
            if (!mounted) return;
            final data = {
              'edit': widget.onPicked != null,
              'lng': widget.value?.longitude,
              'lat': widget.value?.latitude,
            };
            try {
              await controller.runJavaScript(
                'window.startAtlas(${jsonEncode(data)})',
              );
              if (mounted) {
                setState(() => loaded = true);
                final id = widget.miniatureId;
                if (id != null) unawaited(showMiniature(controller, id));
              }
            } catch (_) {
              if (mounted) setState(() => unavailable = true);
            }
          },
        ),
      );
      if (!mounted) return;
      setState(() => web = controller);
      await controller.loadFlutterAsset('assets/explorer/atlas.html');
    } catch (_) {
      if (mounted) setState(() => unavailable = true);
    }
  }

  Future<void> showMiniature(WebViewController view, String id) async {
    final store = _World.of(context);
    try {
      final bytes = await store.readPlaceMiniaturePreview(id);
      if (mounted && widget.miniatureId == id) {
        await view.runJavaScript(
          'window.setLandmarkPin("${base64Encode(bytes)}")',
        );
      }
    } catch (_) {
      // The coordinate pin stays usable while the thumbnail is unavailable.
    }
  }

  // A pick already moved the native map marker and should not change the camera.
  bool fromMap = false;
  @override
  void didUpdateWidget(_StreetMap old) {
    super.didUpdateWidget(old);
    final picked = fromMap;
    fromMap = false;
    final p = widget.value;
    if (loaded && p != null && p != old.value && !picked) {
      web
          ?.runJavaScript(
            'window.showPin(${p.longitude},${p.latitude},true,${widget.onPicked == null})',
          )
          .catchError((Object _) {});
    }
  }

  @override
  Widget build(BuildContext context) {
    if (unavailable) {
      return ColoredBox(
        color: const Color(0xFFE7E9DA),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.map_outlined, size: 34, color: _faded),
              const SizedBox(height: 6),
              const Text('设备暂时无法绘制实地地图'),
              if (widget.onPicked != null) const Text('可以在下方输入经纬度。'),
            ],
          ),
        ),
      );
    }
    final controller = web;
    if (controller == null) {
      return const Center(child: CircularProgressIndicator());
    }
    return WebViewWidget(
      controller: controller,
      gestureRecognizers: {
        Factory<EagerGestureRecognizer>(EagerGestureRecognizer.new),
      },
    );
  }
}
