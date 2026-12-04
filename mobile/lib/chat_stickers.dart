part of 'app.dart';

const _stickerStyles = {
  'hug': ('抱抱', Icons.favorite_rounded, Color(0xFFF9DDDC), Color(0xFFB74354)),
  'night': ('晚安', Icons.bedtime_rounded, Color(0xFFE1DDF5), Color(0xFF605395)),
  'cheer': (
    '打气',
    Icons.auto_awesome_rounded,
    Color(0xFFFFE8B7),
    Color(0xFF9B6329),
  ),
};

typedef _StickerChoice = ({String? stickerId});

Future<_StickerChoice?> _chooseChatSticker(
  BuildContext context, {
  bool reaction = false,
  String? currentStickerId,
}) {
  return showModalBottomSheet<_StickerChoice>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (ctx) {
      final stickers = _World.of(ctx).stickers;
      final ordered = [
        ...stickers.where((s) => s['author_id'] != null),
        ...stickers.where((s) => s['author_id'] == null),
      ];
      return SafeArea(
        child: SizedBox(
          height: math.min(MediaQuery.sizeOf(ctx).height * .58, 450),
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 12, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        reaction ? '贴表情回应' : '双人表情',
                        style: Theme.of(ctx).textTheme.titleLarge,
                      ),
                    ),
                    TextButton.icon(
                      onPressed: () => _push(ctx, const _CreateChatSticker()),
                      icon: const Icon(Icons.add_rounded),
                      label: const Text('自制表情'),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: GridView.builder(
                  padding: const EdgeInsets.fromLTRB(14, 4, 14, 16),
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 158,
                    crossAxisSpacing: 8,
                    mainAxisSpacing: 8,
                  ),
                  itemCount: ordered.length,
                  itemBuilder: (_, index) {
                    final sticker = ordered[index];
                    return Semantics(
                      button: true,
                      label:
                          '${reaction ? '贴上' : '发送'}表情，${sticker['caption']}',
                      selected: reaction && sticker['id'] == currentStickerId,
                      excludeSemantics: true,
                      child: InkWell(
                        borderRadius: BorderRadius.circular(20),
                        onTap: () => Navigator.pop<_StickerChoice>(ctx, (
                          stickerId: _str(sticker['id']),
                        )),
                        child: FittedBox(
                          fit: BoxFit.contain,
                          child: Stack(
                            children: [
                              _ChatStickerArt(sticker),
                              if (reaction && sticker['id'] == currentStickerId)
                                const Positioned(
                                  right: 4,
                                  top: 4,
                                  child: Icon(Icons.check_circle, color: _blue),
                                ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
              if (reaction && currentStickerId != null)
                TextButton.icon(
                  onPressed: () =>
                      Navigator.pop<_StickerChoice>(ctx, (stickerId: null)),
                  icon: const Icon(Icons.undo_rounded),
                  label: const Text('收回我的表情'),
                ),
            ],
          ),
        ),
      );
    },
  );
}

class _ChatStickerArt extends StatelessWidget {
  const _ChatStickerArt(this.sticker);
  final _Row sticker;

  @override
  Widget build(BuildContext context) {
    final store = _World.of(context);
    final style = _stickerStyles[sticker['style']] ?? _stickerStyles['hug']!;
    final caption = _str(sticker['caption']);
    final photo = _str(sticker['asset_id']);
    final pair = store.members.take(2).toList();
    return Semantics(
      image: true,
      label: '表情，$caption',
      excludeSemantics: true,
      child: Container(
        width: 144,
        height: 140,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: style.$3,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Column(
          children: [
            Expanded(
              child: photo.isNotEmpty
                  ? Image.network(
                      store.assetUrl(photo).toString(),
                      key: ValueKey((photo, store.busy)),
                      headers: store.authHeaders,
                      width: double.infinity,
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) =>
                          const Center(child: Icon(Icons.photo_outlined)),
                    )
                  : Stack(
                      alignment: Alignment.center,
                      children: [
                        Positioned(
                          top: 6,
                          right: 19,
                          child: Transform.rotate(
                            angle: .12,
                            child: Icon(style.$2, size: 28, color: style.$4),
                          ),
                        ),
                        for (var i = 0; i < pair.length; i++)
                          Positioned(
                            left: pair.length == 1
                                ? 30
                                : i == 0
                                ? 4
                                : 57,
                            bottom: -5,
                            child: Transform.rotate(
                              angle:
                                  (i == 0 ? .10 : -.10) *
                                  (sticker['style'] == 'cheer' ? -1 : 1),
                              child: _Toy(
                                'resident_${_residentModelIndex(store, pair[i])}',
                                size: 84,
                              ),
                            ),
                          ),
                      ],
                    ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(7, 3, 7, 7),
              child: Text(
                caption,
                maxLines: caption.characters.length > 14 ? 4 : 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: style.$4,
                  height: 1.12,
                  fontSize: caption.characters.length > 14 ? 13 : 17,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CreateChatSticker extends StatefulWidget {
  const _CreateChatSticker();
  @override
  State<_CreateChatSticker> createState() => _CreateChatStickerState();
}

class _CreateChatStickerState extends State<_CreateChatSticker> {
  final caption = TextEditingController();
  String style = 'hug';
  String? asset;
  bool busy = false;

  @override
  void dispose() {
    caption.dispose();
    super.dispose();
  }

  Future<void> pickPhoto() async {
    final store = _World.of(context);
    setState(() => busy = true);
    await _action(context, () async {
      final id = await store.pickAsset('photo', context: context);
      if (mounted && id != null) setState(() => asset = id);
    });
    if (mounted) setState(() => busy = false);
  }

  Future<void> save() async {
    final text = caption.text.trim();
    if (busy || text.isEmpty) return;
    final store = _World.of(context);
    setState(() => busy = true);
    await _action(context, () async {
      await store.createSticker(text, style, assetId: asset);
      if (mounted) Navigator.pop(context);
    });
    if (mounted) setState(() => busy = false);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: SearchAppBar(title: const Text('自制表情')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
          children: [
            Center(
              child: _ChatStickerArt({
                'caption': caption.text.trim().isEmpty
                    ? '你们的暗号'
                    : caption.text.trim(),
                'style': style,
                'asset_id': asset,
              }),
            ),
            const SizedBox(height: 18),
            Center(
              child: Wrap(
                spacing: 8,
                children: [
                  for (final entry in _stickerStyles.entries)
                    ChoiceChip(
                      label: Text(entry.value.$1),
                      selected: entry.key == style,
                      onSelected: busy
                          ? null
                          : (_) => setState(() => style = entry.key),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: caption,
              enabled: !busy,
              maxLength: 36,
              decoration: const InputDecoration(
                labelText: '表情配字',
                hintText: '写一句只有你们懂的话',
              ),
              onChanged: (_) => setState(() {}),
            ),
            Row(
              children: [
                TextButton.icon(
                  onPressed: busy ? null : pickPhoto,
                  icon: const Icon(Icons.add_photo_alternate_outlined),
                  label: Text(asset == null ? '用自己的照片' : '换张照片'),
                ),
                if (asset != null)
                  TextButton(
                    onPressed: busy ? null : () => setState(() => asset = null),
                    child: const Text('用双人形象'),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            FilledButton(
              onPressed: busy || caption.text.trim().isEmpty ? null : save,
              child: const Text('加入双人表情'),
            ),
          ],
        ),
      ),
    );
  }
}
