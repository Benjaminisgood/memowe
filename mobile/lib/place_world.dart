part of 'app.dart';

/// The renderer receives local bytes. Authentication stays in the native client.
Future<Uint8List> _bundledGlb(String name) async {
  final raw = await rootBundle.load('assets/explorer_models/$name.glb');
  return raw.buffer.asUint8List(raw.offsetInBytes, raw.lengthInBytes);
}

Future<void> _sendSceneBytes(
  WebViewController view,
  String bridge,
  String key,
  Uint8List bytes,
  bool Function() active,
) async {
  // Multiple of 3 keeps base64 blocks joinable without intermediate padding.
  const blockSize = 72000;
  for (var i = 0; i < bytes.length && active(); i += blockSize) {
    final block = Uint8List.sublistView(
      bytes,
      i,
      math.min(bytes.length, i + blockSize),
    );
    await view.runJavaScript(
      'void window.$bridge(${jsonEncode(key)},"${base64Encode(block)}")',
    );
  }
}

Future<void> _enterPlaceWorld(
  BuildContext context,
  _Row location, {
  bool fromDistrict = false,
}) => _push<void>(
  context,
  _PlaceWorld(_str(location['id']), fromDistrict: fromDistrict),
);

Future<void> _editLandmarkModels(BuildContext context, _Row location) async {
  final store = _World.of(context), id = _str(location['id']);
  final choice =
      await showModalBottomSheet<({bool miniature, bool remove, int version})>(
        context: context,
        showDragHandle: true,
        isScrollControlled: true,
        builder: (sheet) {
          final current = _withId(_World.of(sheet).mapLocations, id);
          if (current == null || current['unlocked'] != true) {
            return const SafeArea(child: ListTile(title: Text('地标已移除')));
          }
          Widget section(bool miniature) {
            final data = current[miniature ? 'miniature' : 'model'] as Map?;
            final version =
                current[miniature ? 'miniature_version' : 'model_version']
                    as int? ??
                0;
            final editable =
                data == null || data['author_id'] == store.me['id'];
            final kind = miniature ? '地图缩景' : '内部场景';
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    if (miniature) ...[
                      _LandmarkArt(_Spot(current), size: 46),
                      const SizedBox(width: 10),
                    ],
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            kind,
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 17,
                            ),
                          ),
                          Text(
                            data == null ? '内置外观' : _str(data['name']),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: _faded),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  miniature
                      ? '显示在星球、图鉴和街区，按统一地块等比缩放。'
                      : '进入后按模型的米制尺寸行走。可以制作房间、庭院或整栋建筑。',
                ),
                if (editable)
                  Wrap(
                    spacing: 8,
                    children: [
                      TextButton.icon(
                        key: ValueKey(
                          miniature ? 'import-miniature' : 'import-interior',
                        ),
                        onPressed: () => Navigator.pop(sheet, (
                          miniature: miniature,
                          remove: false,
                          version: version,
                        )),
                        icon: const Icon(Icons.file_open_outlined, size: 18),
                        label: Text('${data == null ? "导入" : "更换"}$kind'),
                      ),
                      if (data != null)
                        TextButton(
                          onPressed: () => Navigator.pop(sheet, (
                            miniature: miniature,
                            remove: true,
                            version: version,
                          )),
                          child: const Text('恢复内置'),
                        ),
                    ],
                  )
                else
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Text(
                      '由${_name(store, data['author_id'])}维护',
                      style: const TextStyle(color: _faded),
                    ),
                  ),
              ],
            );
          }

          return SafeArea(
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
              children: [
                const _Heading('地标模型'),
                const SizedBox(height: 12),
                section(true),
                const Divider(height: 24),
                section(false),
                const Text(
                  '支持自包含的 GLB 文件，每份最大 12 MiB。',
                  style: TextStyle(color: _faded, fontSize: 12),
                ),
              ],
            ),
          );
        },
      );
  if (choice == null || !context.mounted) return;
  if (choice.remove) {
    final kind = choice.miniature ? '地图缩景' : '内部场景';
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text('恢复「$kind」的内置模型？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('恢复'),
          ),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
  }
  await _action(context, () async {
    if (choice.miniature) {
      if (choice.remove) {
        await store.removePlaceMiniature(id, choice.version);
      } else {
        await store.importPlaceMiniature(id, choice.version);
      }
    } else if (choice.remove) {
      await store.removePlaceModel(id, choice.version);
    } else {
      await store.importPlaceModel(id, choice.version);
    }
  });
}

class _PlaceWorld extends StatelessWidget {
  const _PlaceWorld(this.id, {required this.fromDistrict});
  final String id;
  final bool fromDistrict;
  @override
  Widget build(BuildContext context) {
    final store = _World.of(context),
        location = _withId(store.mapLocations, id);
    if (location == null || location['unlocked'] != true) {
      return Scaffold(
        appBar: SearchAppBar(title: const Text('地点')),
        body: const Center(child: Text('这里的共同回忆已移除')),
      );
    }
    final role = _residentModelIndex(store, store.me);
    final palette = _strings(store.me['outfit_palette']);
    final residents = [
      for (final m in store.members) [m['id'], m['name'], m['outfit_palette']],
    ];
    final revision = location['model_version'] as int? ?? 0;
    final memoryFiles = <String, String>{
      for (final activity in _Spot(location).memories(store))
        for (final contribution in _rows(activity['contributions']))
          if (_str(contribution['asset_id']).isNotEmpty)
            _str(contribution['asset_id']): _str(activity['title']),
    };
    return Scaffold(
      appBar: SearchAppBar(
        title: Text(_str(location['name'])),
        actions: [
          if (memoryFiles.isNotEmpty)
            IconButton(
              tooltip: '现场照片与票根',
              icon: const Icon(Icons.photo_library_outlined),
              onPressed: () => _push<void>(
                context,
                Scaffold(
                  appBar: SearchAppBar(
                    title: Text('${location['name']} · 现场收藏'),
                  ),
                  body: SafeArea(
                    child: ListView.separated(
                      padding: const EdgeInsets.all(16),
                      itemCount: memoryFiles.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 16),
                      itemBuilder: (_, i) {
                        final item = memoryFiles.entries.elementAt(i);
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              item.value,
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            const SizedBox(height: 6),
                            _Asset(item.key),
                          ],
                        );
                      },
                    ),
                  ),
                ),
              ),
            ),
          IconButton(
            icon: const Icon(Icons.view_in_ar_rounded),
            tooltip: '地点模型',
            onPressed: () => _editLandmarkModels(context, location),
          ),
        ],
      ),
      body: SafeArea(
        child: _WalkingScene(
          key: ValueKey(
            '${store.me['id']}/$id/$revision/${jsonEncode(residents)}',
          ),
          store: store,
          location: location,
          role: role,
          palette: palette,
          onStreet: () {
            final navigator = Navigator.of(context);
            if (fromDistrict) {
              navigator.pop();
            } else {
              navigator.pushReplacement<void, void>(
                MaterialPageRoute(builder: (_) => _DistrictPage(id)),
              );
            }
          },
        ),
      ),
    );
  }
}

class _WalkingScene extends StatefulWidget {
  const _WalkingScene({
    super.key,
    required this.store,
    required this.location,
    required this.role,
    required this.palette,
    required this.onStreet,
  });
  final MemoweStore store;
  final _Row location;
  final int role;
  final List<String> palette;
  final VoidCallback onStreet;
  @override
  State<_WalkingScene> createState() => _WalkingSceneState();
}

class _WalkingSceneState extends State<_WalkingScene>
    with WidgetsBindingObserver, RouteAware {
  WebViewController? controller;
  String? error;
  bool rendered = false, loading = false;
  int attempt = 0;
  StreetPresence? presence;
  PageRoute<dynamic>? route;
  bool inFront = true,
      awake = true,
      sendingInvite = false,
      openingVoice = false,
      picking = false;
  String? inviteOperation;
  late final landmarkNotes = LandmarkNotes(widget.store, placeId)
    ..addListener(updateMarkers);
  (double, double, double, double?)? myPose;
  String get placeId => _str(widget.location['id']);
  int get modelVersion => widget.location['model_version'] as int? ?? 0;
  int get slot {
    final ids = widget.store.members.map((m) => _str(m['id'])).toList()..sort();
    return ids.indexOf(_str(widget.store.me['id'])) == 1 ? 1 : 0;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _start();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = ModalRoute.of(context);
    if (next is PageRoute<dynamic> && next != route) {
      if (route != null) _placeRoutes.unsubscribe(this);
      route = next;
      _placeRoutes.subscribe(this, next);
    }
  }

  @override
  void didPushNext() {
    inFront = false;
    suspend();
  }

  @override
  void didPopNext() {
    inFront = true;
    resume();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      awake = true;
      resume();
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      awake = false;
      suspend();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _placeRoutes.unsubscribe(this);
    suspend();
    landmarkNotes.dispose();
    super.dispose();
  }

  void suspend() {
    landmarkNotes.suspend();
    presence?.close();
    presence = null;
    unawaited(
      controller
          ?.runJavaScript('void window.setPlaceResidents?.([])')
          .catchError((_) {}),
    );
  }

  void resume() {
    if (!mounted ||
        !rendered ||
        error != null ||
        !awake ||
        !inFront ||
        presence != null) {
      return;
    }
    final c = controller!;
    final socket = StreetPresence(widget.store.server, widget.store.token, (
      peers,
    ) {
      if (!mounted || !inFront || !awake || controller != c) return;
      final rows = <_Row>[];
      for (final event in peers) {
        final member = _withId(widget.store.members, event['member_id']);
        if (member == null) continue;
        final role = _residentModelIndex(widget.store, member);
        rows.add({
          'id': member['id'],
          'name': member['name'],
          'role': role,
          'palette': _strings(member['outfit_palette']),
          'modelKey': 'resident_$role',
          'x': event['x'],
          'z': event['z'],
          'y': ?event['y'],
          'yaw': event['yaw'],
        });
      }
      unawaited(
        c
            .runJavaScript('void window.setPlaceResidents(${jsonEncode(rows)})')
            .catchError((_) {}),
      );
    }, locationId: placeId);
    presence = socket;
    final pose = myPose;
    if (pose != null) socket.pose(pose.$1, pose.$2, pose.$3, y: pose.$4);
    socket.start();
    landmarkNotes.resume();
  }

  void updateMarkers() {
    if (!mounted || !rendered || !inFront || !awake) return;
    final pins = landmarkNotes.markers(modelVersion);
    unawaited(
      controller
          ?.runJavaScript('void window.setVoiceMarkers(${jsonEncode(pins)})')
          .catchError((_) {}),
    );
  }

  Future<void> invite() async {
    if (sendingInvite) return;
    setState(() => sendingInvite = true);
    final id = inviteOperation ??= widget.store.newPlaceOperationId();
    try {
      await widget.store.inviteToPlace(placeId, id);
      inviteOperation = null;
      if (mounted) _notify(context, '地点邀请已发到两人聊天');
    } on ApiFailure catch (e) {
      if (mounted) _notify(context, e.message);
    } catch (e) {
      if (mounted) _notify(context, '邀请未能确认，可点「来我这里」重试');
    } finally {
      if (mounted) setState(() => sendingInvite = false);
    }
  }

  Future<void> voices({String? noteId, _Row? anchor}) async {
    if (openingVoice || !rendered || !inFront) return;
    openingVoice = true;
    try {
      final choose = await showModalBottomSheet<bool>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        showDragHandle: true,
        builder: (_) => PlaceNoteSheet(
          store: widget.store,
          notes: landmarkNotes,
          placeId: placeId,
          modelVersion: modelVersion,
          anchor: anchor,
          noteId: noteId,
        ),
      );
      if (!mounted) return;
      if (choose == true) {
        setState(() => picking = true);
        await controller?.runJavaScript('void window.pickVoiceAnchor()');
      } else {
        await landmarkNotes.refresh();
      }
    } finally {
      openingVoice = false;
    }
  }

  Future<void> _start() async {
    final current = ++attempt;
    try {
      final view = WebViewController();
      await view.setJavaScriptMode(JavaScriptMode.unrestricted);
      await view.setBackgroundColor(const Color(0xFFF6E4CA));
      await view.addJavaScriptChannel(
        'MemoweScene',
        onMessageReceived: (msg) async {
          if (!mounted || current != attempt) return;
          final data = jsonDecode(msg.message) as Map;
          switch (data['type']) {
            case 'boot':
              await _load(view, current);
            case 'rendered':
              if (mounted) {
                setState(() {
                  rendered = true;
                  error = null;
                });
              }
              resume();
            case 'pose':
              if (data['x'] is num && data['z'] is num && data['yaw'] is num) {
                myPose = (
                  (data['x'] as num).toDouble(),
                  (data['z'] as num).toDouble(),
                  (data['yaw'] as num).toDouble(),
                  (data['y'] as num?)?.toDouble(),
                );
                final pose = myPose!;
                presence?.pose(pose.$1, pose.$2, pose.$3, y: pose.$4);
              }
            case 'voiceCancel':
              if (mounted) setState(() => picking = false);
            case 'voiceAnchor':
              if (!picking) return;
              setState(() => picking = false);
              if (data['x'] is num && data['y'] is num && data['z'] is num) {
                await voices(
                  anchor: {
                    'anchor_x': data['x'],
                    'anchor_y': data['y'],
                    'anchor_z': data['z'],
                  },
                );
              }
            case 'voiceOpen':
              if (_withId(landmarkNotes.rows, data['id']) == null) return;
              if (!picking && data['id'] is String) {
                await voices(noteId: data['id'] as String);
              }
            case 'error':
              suspend();
              if (mounted) setState(() => error = '场景载入失败：${data['message']}');
            case 'street':
              if (rendered && ModalRoute.of(context)?.isCurrent == true) {
                widget.onStreet();
              }
            case 'memory':
              if (rendered) {
                await _push<void>(
                  context,
                  _PlaceMemories(_str(widget.location['id'])),
                );
              }
          }
        },
      );
      if (!mounted || current != attempt) return;
      setState(() => controller = view);
      await view.loadFlutterAsset('assets/explorer/world.html');
    } catch (e) {
      if (mounted && current == attempt) setState(() => error = e.toString());
    }
  }

  Future<void> _load(WebViewController view, int current) async {
    if (loading) return;
    loading = true;
    try {
      Future<void> send(String key, Uint8List bytes) => _sendSceneBytes(
        view,
        'memoweChunk',
        key,
        bytes,
        () => mounted && attempt == current,
      );

      final kind = _str(widget.location['kind']);
      final place = widget.location['model'] != null
          ? await widget.store.readPlaceModel(_str(widget.location['id']))
          : kind == 'dining'
          ? await _bundledGlb('cozy_noodle_house')
          : kind == 'park'
          ? await _bundledGlb('riverside_park')
          : null;
      if (place != null) await send('place', place);
      await send('actor', await _bundledGlb('resident_${widget.role}'));
      for (final member in widget.store.members) {
        if (member['id'] == widget.store.me['id']) continue;
        final key = 'resident_${_residentModelIndex(widget.store, member)}';
        await send(key, await _bundledGlb(key));
      }
      if (mounted && current == attempt) {
        final options = {
          'localId': widget.store.me['id'],
          'localName': widget.store.me['name'],
          'spawnSlot': slot,
          'customInterior': widget.location['model'] != null,
        };
        await view.runJavaScript(
          'void window.startMemoweWorld(${jsonEncode(kind)},${widget.role},${jsonEncode(widget.palette)},${jsonEncode(options)})',
        );
      }
    } catch (e) {
      if (mounted && current == attempt) setState(() => error = e.toString());
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Expanded(
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (controller != null)
              WebViewWidget(
                controller: controller!,
                gestureRecognizers: {
                  Factory<EagerGestureRecognizer>(
                    () => EagerGestureRecognizer(),
                  ),
                },
              ),
            if (!rendered || error != null)
              ColoredBox(
                color: const Color(0xFFF6E4CA),
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (error == null) ...[
                          const CircularProgressIndicator(),
                          const SizedBox(height: 16),
                          const Text('正在进入地点…'),
                        ] else ...[
                          Text(error!, textAlign: TextAlign.center),
                          const SizedBox(height: 12),
                          OutlinedButton(
                            onPressed: () {
                              setState(() {
                                error = null;
                                loading = false;
                                rendered = false;
                                controller = null;
                              });
                              _start();
                            },
                            child: const Text('重新进入'),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
      if (rendered && error == null && !picking)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
          child: Row(
            children: [
              Expanded(
                child: TextButton.icon(
                  key: const ValueKey('place-invite'),
                  onPressed: widget.store.members.length >= 2 && !sendingInvite
                      ? invite
                      : null,
                  icon: const Icon(Icons.meeting_room_outlined),
                  label: const Text('来我这里'),
                ),
              ),
              Expanded(
                child: TextButton.icon(
                  key: const ValueKey('place-sounds'),
                  onPressed: () => voices(),
                  icon: const Icon(Icons.graphic_eq),
                  label: const Text('物件留言'),
                ),
              ),
            ],
          ),
        ),
    ],
  );
}
