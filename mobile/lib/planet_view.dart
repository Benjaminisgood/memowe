part of 'app.dart';

class _SceneCard extends StatelessWidget {
  const _SceneCard({
    required this.title,
    required this.subtitle,
    this.compact = true,
    this.residents = const [],
  });
  final String title, subtitle;
  final bool compact;
  final List<_Row> residents;
  @override
  Widget build(BuildContext context) {
    final h = compact ? 160.0 : 192.0;
    return ClipRRect(
      borderRadius: BorderRadius.circular(24),
      child: SizedBox(
        height: h,
        child: LayoutBuilder(
          builder: (context, box) {
            final center = Offset(box.maxWidth * .80, h * .64);
            final r = h * .47;
            return Stack(
              children: [
                Positioned.fill(
                  child: CustomPaint(painter: _SkyPainter(center, r)),
                ),
                Positioned(
                  left: center.dx - r,
                  top: center.dy - r,
                  width: 2 * r,
                  height: 2 * r,
                  child: _Toy('globe', size: 2 * r),
                ),
                Positioned(
                  left: 17,
                  top: 18,
                  width: box.maxWidth * .53,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 24,
                          height: 1.12,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        subtitle,
                        style: const TextStyle(
                          color: Color(0xFFD4E1E5),
                          fontSize: 13,
                          height: 1.4,
                        ),
                      ),
                    ],
                  ),
                ),
                if (residents.isNotEmpty)
                  Positioned(
                    left: 18,
                    bottom: 13,
                    child: Row(
                      children: [
                        for (final m in residents.take(2))
                          Padding(
                            padding: const EdgeInsets.only(right: 4),
                            child: _Avatar(member: m, radius: 16),
                          ),
                      ],
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _Avatar extends StatelessWidget {
  const _Avatar({required this.member, this.radius = 19, this.npc = false});
  final _Row member;
  final double radius;
  final bool npc;
  @override
  Widget build(BuildContext context) {
    final store = _World.of(context);
    final id = _str(member['id']), name = _str(member['name']);
    final variant = npc
        ? id.runes.fold<int>(0, (a, b) => (a * 31 + b) % 6)
        : _residentModelIndex(store, member);
    final fallback = ColoredBox(
      color: variant.isEven ? _mint : _lilac,
      child: Transform.scale(
        scale: 1.65,
        alignment: const Alignment(0, -.63),
        child: _Toy(
          'resident_$variant',
          size: radius * 2,
          icon: Icons.person_rounded,
        ),
      ),
    );
    final art = npc ? _subjectArt(store, 'npc', id) : null;
    final asset = _str(art?['asset_id']);
    return Tooltip(
      message: name.isEmpty ? '居民' : name,
      child: SizedBox.square(
        dimension: radius * 2,
        child: ClipOval(
          child: art?['status'] == 'ready' && asset.isNotEmpty
              ? Image.network(
                  store.assetUrl(asset).toString(),
                  headers: store.authHeaders,
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => fallback,
                )
              : fallback,
        ),
      ),
    );
  }
}

_Row? _subjectArt(MemoweStore store, String kind, dynamic id) {
  for (final art in store.art.reversed) {
    if (art['kind'] == kind && _str(art['subject_id']) == _str(id)) return art;
  }
  return null;
}

String _artStatus(dynamic s) => switch (s) {
  'ready' => '已完成',
  'failed' => '生成暂未成功',
  'running' => '绘制中',
  'queued' => '等待绘制',
  _ => '尚未解锁',
};

class _Gallery extends StatefulWidget {
  const _Gallery();
  @override
  State<_Gallery> createState() => _GalleryState();
}

class _GalleryState extends State<_Gallery> {
  bool showOriginals = false;
  @override
  Widget build(BuildContext context) {
    final store = _World.of(context),
        scenes = store.art.where((a) => a['kind'] == 'scene').toList();
    final secondWall = (store.wallet['growth'] ?? 0) >= 3;
    final stamps = _milestoneActivities(store, 'awarded');
    final proposed = _milestoneActivities(store, 'proposed');
    final originals = [
      for (final a in store.activities)
        for (final c in _rows(a['contributions']))
          if (_str(c['asset_id']).isNotEmpty) (a, c),
    ];
    return Scaffold(
      appBar: SearchAppBar(title: const Text('双人纪念馆')),
      body: RefreshIndicator(
        onRefresh: () => _action(context, store.refresh),
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(18),
          children: [
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                ChoiceChip(
                  selected: !showOriginals,
                  label: const Text('纪念展墙'),
                  onSelected: (_) => setState(() => showOriginals = false),
                ),
                ChoiceChip(
                  selected: showOriginals,
                  avatar: secondWall
                      ? null
                      : const Icon(Icons.lock_outline, size: 13),
                  label: Text(secondWall ? '原件展墙' : '原件展墙 · 3 情感值'),
                  onSelected: secondWall
                      ? (_) => setState(() => showOriginals = true)
                      : null,
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (showOriginals && originals.isEmpty)
              const _Empty(
                '原件展墙已经开放',
                '在一段活动里添加真实照片或票根，便能在这里一起翻看。',
                Icons.image_outlined,
              ),
            if (showOriginals)
              for (final entry in originals)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: _Panel(
                    onTap: () =>
                        _push(context, _ActivityDetail(_str(entry.$1['id']))),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _Asset(_str(entry.$2['asset_id'])),
                        const SizedBox(height: 8),
                        Text(
                          _str(entry.$1['title']),
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                        Text(
                          _name(store, entry.$2['author_id']),
                          style: const TextStyle(color: _faded),
                        ),
                      ],
                    ),
                  ),
                ),
            if (!showOriginals) ...[
              if (proposed.isNotEmpty) ...[
                const _SectionHeading('待确认的里程碑'),
                const SizedBox(height: 8),
                for (final a in proposed)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: _MilestoneReview(a, showSource: true),
                  ),
                const SizedBox(height: 12),
              ],
              const _SectionHeading('里程碑纪念章'),
              const SizedBox(height: 8),
              if (stamps.isEmpty)
                const _Empty(
                  '还没有纪念章',
                  '拿到第一把共同的家门钥匙，或是另一件对你们意义非凡的事，都可以从当天的共享手记或赴约记录中提议。两人确认后，纪念章会出现在这里。',
                  Icons.approval_outlined,
                ),
              for (final activity in stamps)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: _StampLink(activity),
                ),
              const SizedBox(height: 12),
              const _SectionHeading('双人纪念画'),
              const SizedBox(height: 8),
            ],
            if (!showOriginals && scenes.isEmpty)
              const _Empty(
                '第一幅画等你们来',
                '在同一段已发生的活动里，各自留下一句话或一张图。',
                Icons.photo_library_outlined,
              ),
            if (!showOriginals)
              for (final art in scenes)
                if (_withId(store.activities, art['subject_id']) case final a?)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 14),
                    child: _Panel(
                      onTap: () =>
                          _push(context, _ActivityDetail(_str(a['id']))),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _ArtCard(art),
                          const SizedBox(height: 10),
                          Text(
                            _str(a['title']),
                            style: const TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const Text(
                            '翻面查看真实记录',
                            style: TextStyle(color: _faded),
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
}

class _ArtCard extends StatelessWidget {
  const _ArtCard(this.art);
  final _Row art;
  @override
  Widget build(BuildContext context) {
    final id = _str(art['asset_id']);
    if (art['status'] == 'ready' && id.isNotEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _Asset(id),
          const Padding(
            padding: EdgeInsets.only(top: 6),
            child: _Tag('AI 纪念画', _lilac),
          ),
        ],
      );
    }
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: _lilac,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          const Icon(Icons.palette_outlined),
          const SizedBox(width: 10),
          Expanded(child: Text('AI 纪念画 · ${_artStatus(art['status'])}')),
        ],
      ),
    );
  }
}

class _Shop extends StatefulWidget {
  const _Shop();
  @override
  State<_Shop> createState() => _ShopState();
}

class _ShopState extends State<_Shop> {
  bool working = false;
  @override
  Widget build(BuildContext context) {
    final store = _World.of(context),
        owned = _strings(store.wallet['decorations']);
    return Scaffold(
      appBar: SearchAppBar(title: const Text('共同装饰')),
      body: ListView(
        padding: const EdgeInsets.all(18),
        children: [
          _Heading('我的恋爱币  ${store.wallet['coins'] ?? 0}'),
          const SizedBox(height: 8),
          const Text(
            '每件装饰使用你自己的 3 枚恋爱币兑换，两个人都可以在纪念馆里看到。',
            style: TextStyle(color: _faded),
          ),
          const SizedBox(height: 18),
          for (final item in _items.entries)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: _Panel(
                child: Row(
                  children: [
                    CircleAvatar(
                      radius: 26,
                      backgroundColor: item.key == 'wood_frame'
                          ? _peach
                          : _lilac,
                      child: Icon(
                        item.key == 'wood_frame'
                            ? Icons.filter_frames_outlined
                            : Icons.photo_library_outlined,
                        color: _ink,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        item.value,
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 16,
                        ),
                      ),
                    ),
                    OutlinedButton(
                      onPressed:
                          owned.contains(item.key) ||
                              working ||
                              (store.wallet['coins'] ?? 0) < 3
                          ? null
                          : () async {
                              setState(() => working = true);
                              await _action(context, () async {
                                await store.redeem(item.key);
                                if (context.mounted) {
                                  _notify(context, '兑换请求已提交');
                                }
                              });
                              if (mounted) setState(() => working = false);
                            },
                      child: Text(owned.contains(item.key) ? '已拥有' : '3 恋爱币兑换'),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

const _items = {'wood_frame': '木质相框', 'double_frame': '双人相架'};
