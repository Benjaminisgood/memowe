part of 'app.dart';

// Activities from older snapshots, including unsynced journals, may only carry a name.
List<_Row> _npcDirectory(MemoweStore store) {
  final memberIds = {for (final member in store.members) member['id']};
  final entries = store.npcEntities
      .where((row) => !memberIds.contains(row['id']))
      .toList();
  final ids = {...memberIds, for (final row in entries) row['id']};
  final knownNames = {
    for (final row in entries)
      if (row['kind'] == 'person') row['name'],
  };
  final nameOnly = <String>{};
  for (final activity in store.activities) {
    for (final person in _rows(activity['people'])) {
      final name = _str(person['name']), id = _str(person['id']);
      if (name.isEmpty) continue;
      if (id.isEmpty) {
        nameOnly.add(name);
      } else if (ids.add(id)) {
        entries.add({...person, 'kind': 'person'});
        knownNames.add(name);
      }
    }
  }
  for (final name in nameOnly.where((name) => !knownNames.contains(name))) {
    entries.add({'kind': 'person', 'name': name});
  }
  return entries;
}

class _People extends StatelessWidget {
  const _People();
  @override
  Widget build(BuildContext context) {
    final store = _World.of(context);
    final directory = _npcDirectory(store);
    return RefreshIndicator(
      onRefresh: () => _action(context, store.refresh),
      child: ListView(
        key: const ValueKey('npc-directory'),
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(18, 10, 18, 24),
        children: [
          const _Heading('人物与物件'),
          if (directory.isEmpty)
            const _Empty(
              '还没有人物或物件',
              '在聊天里告诉 AI 你想记住谁，或想收下哪件东西。',
              Icons.collections_bookmark_outlined,
            ),
          for (final kind in ['person', 'object'])
            if (directory.any((row) => row['kind'] == kind)) ...[
              const SizedBox(height: 20),
              _SectionHeading(kind == 'person' ? '我们认识的人' : '我们的物件'),
              const SizedBox(height: 8),
              for (final row in directory.where((row) => row['kind'] == kind))
                Padding(
                  padding: const EdgeInsets.only(bottom: 7),
                  child: _Panel(
                    pad: EdgeInsets.zero,
                    child: ListTile(
                      leading: _NpcPortrait(row),
                      title: Text(_str(row['name'])),
                      subtitle: _str(row['bio']).isEmpty
                          ? null
                          : Text(
                              _str(row['bio']),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => _push<void>(
                        context,
                        _NpcDetail(
                          id: _str(row['id']),
                          personName: _str(row['name']),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
        ],
      ),
    );
  }
}

class _NpcPortrait extends StatelessWidget {
  const _NpcPortrait(this.row, {this.radius = 21});
  final _Row row;
  final double radius;
  @override
  Widget build(BuildContext context) {
    if (row['kind'] == 'object') {
      return CircleAvatar(
        radius: radius,
        backgroundColor: const Color(0xFFF9E8CE),
        child: Icon(Icons.category_outlined, size: radius),
      );
    }
    return _Avatar(member: row, npc: row['kind'] == 'person', radius: radius);
  }
}

class _NpcDetail extends StatelessWidget {
  const _NpcDetail({this.id, this.personName});
  final String? id, personName;
  @override
  Widget build(BuildContext context) {
    final store = _World.of(context);
    final directory = _npcDirectory(store);
    final entry = id != null && id!.isNotEmpty
        ? _withId(directory, id!)
        : directory
              .where(
                (row) => row['kind'] == 'person' && row['name'] == personName,
              )
              .firstOrNull;
    if (entry == null) {
      return Scaffold(
        appBar: SearchAppBar(title: const Text('人物与物件')),
        body: const Center(child: Text('这张卡片已无法查看。')),
      );
    }
    final nodeId = _str(entry['id']), kind = _str(entry['kind']);
    final name = _str(entry['name']);
    final media = _rows(entry['media']);
    final firstPhoto = media
        .where((item) => item['kind'] == 'photo')
        .firstOrNull;
    final nodes = {
      for (final member in store.members)
        member['id']: {...member, 'kind': 'member'},
      for (final row in directory) row['id']: row,
    };
    final relations = store.npcRelations.where(
      (row) => row['source_id'] == nodeId || row['target_id'] == nodeId,
    );
    final records = kind == 'person'
        ? store.activities
              .where(
                (activity) => _rows(activity['people']).any(
                  (p) => nodeId.isNotEmpty && _str(p['id']).isNotEmpty
                      ? p['id'] == nodeId
                      : p['name'] == name,
                ),
              )
              .toList()
        : <_Row>[];
    return Scaffold(
      appBar: SearchAppBar(title: Text(kind == 'object' ? '物件卡' : '人物关系')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(18, 8, 18, 28),
        children: [
          Row(
            children: [
              _NpcPortrait(entry, radius: 29),
              const SizedBox(width: 12),
              Expanded(child: _Heading(name)),
            ],
          ),
          if (_str(entry['bio']).isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: SelectableText(_str(entry['bio'])),
            ),
          if (media.isNotEmpty) ...[
            const SizedBox(height: 20),
            const _SectionHeading('照片与模型'),
            if (firstPhoto != null)
              _NpcPhoto(
                key: ValueKey(firstPhoto['id']),
                id: _str(firstPhoto['id']),
                store: store,
                previewLabel: _str(firstPhoto['name']).isEmpty
                    ? '查看照片'
                    : _str(firstPhoto['name']),
                onOpen: (bytes) => _openNpcMedia(
                  context,
                  firstPhoto,
                  ownerId: nodeId,
                  photo: bytes,
                ),
              ),
            for (final item in media.where((item) => item != firstPhoto))
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  item['kind'] == 'model'
                      ? Icons.view_in_ar_outlined
                      : Icons.photo_outlined,
                ),
                title: Text(
                  _str(item['name']).isNotEmpty
                      ? _str(item['name'])
                      : item['kind'] == 'model'
                      ? '查看模型'
                      : '查看照片',
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => _openNpcMedia(context, item, ownerId: nodeId),
              ),
          ],
          const SizedBox(height: 18),
          const _SectionHeading('关系'),
          if (relations.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 8),
              child: Text('还没有记录关系。', style: TextStyle(color: _faded)),
            ),
          for (final relation in relations)
            if (nodes[relation['source_id']] case final source?)
              if (nodes[relation['target_id']] case final target?)
                _NpcRelationTile(
                  source: source,
                  target: target,
                  label: _str(relation['label']),
                  currentId: nodeId,
                ),
          if (kind == 'person') ...[
            const SizedBox(height: 12),
            if (nodeId.isNotEmpty) _NpcNotes(nodeId),
            const SizedBox(height: 10),
            _SectionHeading('相关记录 · ${records.length}'),
            const SizedBox(height: 8),
            for (final activity in records) _ActivityTile(activity),
          ],
        ],
      ),
    );
  }
}

class _NpcRelationTile extends StatelessWidget {
  const _NpcRelationTile({
    required this.source,
    required this.target,
    required this.label,
    required this.currentId,
  });

  final _Row source, target;
  final String label, currentId;

  @override
  Widget build(BuildContext context) {
    final other = source['id'] == currentId ? target : source;
    final hasCard = other['kind'] != 'member';
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: _NpcPortrait(other, radius: 18),
      title: Text("${source['name']} · $label · ${target['name']}"),
      trailing: hasCard ? const Icon(Icons.chevron_right) : null,
      onTap: hasCard
          ? () => _push<void>(context, _NpcDetail(id: _str(other['id'])))
          : null,
    );
  }
}

void _openNpcMedia(
  BuildContext context,
  _Row media, {
  String? ownerId,
  Uint8List? photo,
}) {
  _push<void>(
    context,
    _NpcMediaPage(id: _str(media['id']), ownerId: ownerId, photo: photo),
  );
}

class _NpcMediaPage extends StatelessWidget {
  const _NpcMediaPage({required this.id, this.ownerId, this.photo});
  final String id;
  final String? ownerId;
  final Uint8List? photo;
  @override
  Widget build(BuildContext context) {
    final store = _World.of(context);
    final message = _withId(store.messages, id);
    final owner = ownerId == null ? null : _withId(store.npcEntities, ownerId);
    // A withdrawn attachment must disappear even from an already open WebView.
    final media = message?['withdrawn'] == true
        ? null
        : ownerId != null
        ? _withId(_rows(owner?['media']), id)
        : message?['npc_media'];
    if (media is! _Row) {
      return Scaffold(
        appBar: SearchAppBar(title: const Text('附件')),
        body: const Center(child: Text('这份附件已撤回或移除。')),
      );
    }
    final isModel = media['kind'] == 'model';
    return Scaffold(
      appBar: SearchAppBar(
        title: Text(
          _str(media['name']).isNotEmpty
              ? _str(media['name'])
              : isModel
              ? '模型'
              : '照片',
        ),
      ),
      body: isModel
          ? _VenueCanvas(kind: 'model', items: [media], store: store)
          : _NpcPhoto(id: id, store: store, initial: photo),
    );
  }
}

class _NpcPhoto extends StatefulWidget {
  const _NpcPhoto({
    super.key,
    required this.id,
    required this.store,
    this.initial,
    this.previewLabel,
    this.onOpen,
  });
  final Uint8List? initial;
  final String? previewLabel;
  final ValueChanged<Uint8List>? onOpen;
  final String id;
  final MemoweStore store;
  @override
  State<_NpcPhoto> createState() => _NpcPhotoState();
}

class _NpcPhotoState extends State<_NpcPhoto> {
  late Future<Uint8List> photo = widget.initial == null
      ? widget.store.readNpcMedia(widget.id)
      : Future.value(widget.initial);
  @override
  Widget build(BuildContext context) => FutureBuilder<Uint8List>(
    future: photo,
    builder: (context, result) {
      Widget error() => Center(
        child: TextButton.icon(
          onPressed: () =>
              setState(() => photo = widget.store.readNpcMedia(widget.id)),
          icon: const Icon(Icons.refresh),
          label: const Text('无法显示照片，点此重试'),
        ),
      );
      final preview = widget.onOpen != null;
      final image = result.hasData
          ? Image.memory(
              result.requireData,
              cacheWidth: preview ? 640 : null,
              fit: preview ? BoxFit.cover : BoxFit.contain,
              width: preview ? double.infinity : null,
              errorBuilder: (_, _, _) => error(),
            )
          : null;
      final content = result.hasError
          ? error()
          : image ?? const Center(child: CircularProgressIndicator());
      if (!preview) {
        return image == null
            ? content
            : InteractiveViewer(
                minScale: 1,
                maxScale: 8,
                child: Center(child: content),
              );
      }
      return InkWell(
        onTap: result.hasData ? () => widget.onOpen!(result.requireData) : null,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: double.infinity,
              height: 150,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: content,
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(widget.previewLabel!),
            ),
          ],
        ),
      );
    },
  );
}
