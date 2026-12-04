part of 'app.dart';

class _CollectionPage extends StatefulWidget {
  const _CollectionPage();
  @override
  State<_CollectionPage> createState() => _CollectionPageState();
}

class _CollectionPageState extends State<_CollectionPage> {
  Future<List<_Row>>? files;
  bool working = false;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    files ??= _World.of(context).listAssets();
  }

  Future<void> reload() async {
    final store = _World.of(context);
    final current = store.listAssets();
    setState(() => files = current);
    await Future.wait<void>([
      store.refresh(),
      current.then<void>((_) {}, onError: (_) {}),
    ]);
  }

  Future<void> perform(Future<void> Function() operation) async {
    if (working) return;
    setState(() => working = true);
    await _action(context, operation);
    if (mounted) setState(() => working = false);
  }

  @override
  Widget build(BuildContext context) {
    final store = _World.of(context);
    final requests = _rows(store.state['export_requests']);
    final active = requests.where((r) {
      final expires = DateTime.tryParse(_str(r['expires_at']));
      return expires == null || expires.isAfter(DateTime.now());
    }).toList();
    return Scaffold(
      appBar: SearchAppBar(
        title: const Text('我的收藏与导出'),
        actions: [
          IconButton(
            tooltip: '刷新收藏',
            onPressed: reload,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: reload,
        child: ListView(
          padding: const EdgeInsets.all(18),
          physics: const AlwaysScrollableScrollPhysics(),
          children: [
            const _SectionHeading('回忆归档'),
            const SizedBox(height: 8),
            _Panel(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    '保存为 ZIP 文件',
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 5),
                  const Text(
                    '个人归档收录你自己的资料。共同归档需要两位居民确认。',
                    style: TextStyle(color: _faded),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 3,
                    children: [
                      FilledButton.tonalIcon(
                        onPressed: working
                            ? null
                            : () => perform(() => store.exportData()),
                        icon: const Icon(Icons.download_outlined),
                        label: const Text('个人归档'),
                      ),
                      if (store.members.length == 2 &&
                          active.every(
                            (r) => r['requester_id'] != store.me['id'],
                          ))
                        OutlinedButton(
                          onPressed: working
                              ? null
                              : () => perform(store.requestExport),
                          child: const Text('申请共同归档'),
                        ),
                    ],
                  ),
                  for (final r in active)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Wrap(
                        spacing: 12,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            '${_name(store, r['requester_id'])}发起的共同归档',
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                          if (r['status'] == 'approved')
                            TextButton.icon(
                              onPressed: working
                                  ? null
                                  : () => perform(
                                      () => store.exportData(
                                        requestId: _str(r['id']),
                                      ),
                                    ),
                              icon: const Icon(Icons.download_outlined),
                              label: const Text('下载共同归档'),
                            )
                          else if (r['requester_id'] == store.me['id'])
                            const _Tag('等待对方确认', _lilac)
                          else
                            TextButton(
                              onPressed: working
                                  ? null
                                  : () async {
                                      if (await _confirm(
                                            context,
                                            '同意这次共同归档？',
                                            '双方都可以下载这段关系的共享记录与素材。',
                                          ) &&
                                          mounted) {
                                        await perform(
                                          () => store.approveExport(
                                            _str(r['id']),
                                          ),
                                        );
                                      }
                                    },
                              child: const Text('同意归档'),
                            ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 20),
            const _SectionHeading('我的原件与分享件'),
            const SizedBox(height: 8),
            FutureBuilder<List<_Row>>(
              future: files,
              builder: (context, result) {
                if (result.hasError) {
                  return _Panel(
                    child: Column(
                      children: [
                        const Text('暂时无法载入收藏'),
                        TextButton(
                          onPressed: reload,
                          child: const Text('重新加载'),
                        ),
                      ],
                    ),
                  );
                }
                if (!result.hasData) {
                  return const Center(
                    child: Padding(
                      padding: EdgeInsets.all(12),
                      child: CircularProgressIndicator(),
                    ),
                  );
                }
                final rows = result.data!;
                if (rows.isEmpty) {
                  return const _Empty(
                    '还没有保存的附件',
                    '你上传的票根和真实照片会在这里列出。',
                    Icons.collections_bookmark_outlined,
                  );
                }
                return Column(
                  children: [for (final item in rows) _file(store, item)],
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _file(MemoweStore store, _Row item) {
    final id = _str(item['id']),
        original = _str(item['original_id']),
        name = _str(item['name']);
    final generic = item['kind'] == 'file';
    final pdf = item['mime_type'] == 'application/pdf',
        private = item['visibility'] == 'private';
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: _Panel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  generic
                      ? Icons.insert_drive_file_outlined
                      : pdf
                      ? Icons.picture_as_pdf_outlined
                      : Icons.image_outlined,
                  color: _blue,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    name.isNotEmpty
                        ? name
                        : (item['kind'] == 'ticket' ? '真实票根' : '真实照片'),
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
                _Tag(private ? '仅自己' : '分享件', private ? _lilac : _mint),
              ],
            ),
            const SizedBox(height: 3),
            Wrap(
              spacing: 4,
              children: [
                TextButton(
                  onPressed: working
                      ? null
                      : () => perform(
                          () => generic
                              ? store.openChatFile(id, metadata: item)
                              : store.openAsset(
                                  id,
                                  context: context,
                                  privateOriginal: private,
                                ),
                        ),
                  child: Text(generic ? '打开方式' : '打开文件'),
                ),
                if (generic)
                  TextButton(
                    onPressed: working
                        ? null
                        : () => perform(
                            () => store.saveChatFile(id, metadata: item),
                          ),
                    child: const Text('保存文件'),
                  ),
                if (original.isNotEmpty && original != id)
                  TextButton(
                    onPressed: working
                        ? null
                        : () => perform(
                            () => store.openAsset(
                              original,
                              context: context,
                              privateOriginal: true,
                            ),
                          ),
                    child: const Text('查看私存原件'),
                  ),
                TextButton(
                  onPressed: working
                      ? null
                      : () async {
                          if (await _confirm(
                                context,
                                '撤回这个文件？',
                                '服务器将撤回这份素材及其引用。对方已经另存的副本无法收回。',
                              ) &&
                              mounted) {
                            await perform(() async {
                              await store.retractAsset(id);
                              if (mounted) await reload();
                            });
                          }
                        },
                  child: const Text('撤回'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
