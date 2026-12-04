part of 'app.dart';

const _venueListTitles = {'museum': '展品', 'shop': '货架与道具', 'tasks': '任务板'};
const _venuePublishLabels = {'museum': '陈列展品', 'shop': '上架道具', 'tasks': '发布任务'};

Future<void> _venueActions(
  BuildContext context,
  String kind, {
  String? itemId,
  ValueChanged<String>? onFocus,
}) async {
  if (kind == 'paired') {
    await _push<void>(context, _TeaDesk(itemId: itemId));
    return;
  }
  final chosen = await _push<String>(
    context,
    _VenueCatalogue(kind: kind, itemId: itemId, canFocus: onFocus != null),
  );
  if (chosen != null && context.mounted) onFocus?.call(chosen);
}

class _VenueCatalogue extends StatefulWidget {
  const _VenueCatalogue({
    required this.kind,
    this.itemId,
    required this.canFocus,
  });
  final bool canFocus;
  final String kind;
  final String? itemId;
  @override
  State<_VenueCatalogue> createState() => _VenueCatalogueState();
}

class _VenueCatalogueState extends State<_VenueCatalogue> {
  late String? focus = widget.itemId;
  bool bag = false, working = false;
  String? feedback;
  final purchases = <String, String>{};

  Future<void> act(
    Future<void> Function() operation,
    String success, {
    VoidCallback? then,
  }) async {
    if (working) return;
    setState(() {
      working = true;
      feedback = null;
    });
    try {
      await operation();
      if (!mounted) return;
      setState(() {
        feedback = success;
        then?.call();
      });
    } catch (e) {
      if (mounted) setState(() => feedback = e.toString());
    } finally {
      if (mounted) setState(() => working = false);
    }
  }

  Future<void> publish() async {
    final store = _World.of(context);
    final title = await _push<String>(
      context,
      _VenueForm(kind: widget.kind, operationId: store.newVenueOperationId()),
    );
    if (title != null && mounted) {
      setState(() {
        focus = null;
        bag = false;
        feedback = switch (widget.kind) {
          'shop' => '「$title」已上架',
          'tasks' => '已发布「$title」',
          _ => '「$title」已陈列',
        };
      });
    }
  }

  Future<void> remove(String title, Future<void> Function() operation) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('撤下「$title」？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('保留'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('撤下'),
          ),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    await act(operation, '已撤下「$title」', then: () => focus = null);
  }

  @override
  Widget build(BuildContext context) {
    final store = _World.of(context), kind = widget.kind, me = store.me['id'];
    final rows = switch (kind) {
      'shop' => bag ? store.shopInventory : store.shopListings,
      'tasks' => store.hallTasks,
      _ => store.venueExhibits,
    };
    final visible = focus == null
        ? rows
        : rows.where((r) => r['id'] == focus).toList();
    final title = _venueListTitles[kind]!;
    final active = visible.where(
      (r) => r['owner_id'] == me && r['used_at'] == null,
    );
    final used = visible.where((r) => r['used_at'] != null);
    return Scaffold(
      appBar: SearchAppBar(title: Text(title)),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(18, 0, 18, 32),
        children: [
          if (kind == 'shop') ...[
            _VenueBalance(
              coins: store.wallet['coins'] as int? ?? 0,
              growth: store.wallet['growth'] as int? ?? 0,
            ),
            const SizedBox(height: 12),
            SegmentedButton<bool>(
              segments: const [
                ButtonSegment(
                  value: false,
                  label: Text('货架'),
                  icon: Icon(Icons.storefront_outlined),
                ),
                ButtonSegment(
                  value: true,
                  label: Text('我的道具'),
                  icon: Icon(Icons.wallet_giftcard_outlined),
                ),
              ],
              selected: {bag},
              onSelectionChanged: working
                  ? null
                  : (v) => setState(() {
                      bag = v.single;
                      focus = null;
                      feedback = null;
                    }),
            ),
            const SizedBox(height: 12),
          ],
          if (feedback != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Semantics(
                liveRegion: true,
                child: Material(
                  color: const Color(0xFFE6EBEB),
                  borderRadius: BorderRadius.circular(12),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text(feedback!),
                  ),
                ),
              ),
            ),
          if (focus != null)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: working ? null : () => setState(() => focus = null),
                icon: const Icon(Icons.grid_view_rounded),
                label: Text('查看全部$title'),
              ),
            ),
          if (kind == 'shop' && bag) ...[
            const _SectionHeading('可使用'),
            if (active.isEmpty)
              const Text('你还没有可使用的道具。', style: TextStyle(color: _faded)),
            for (final row in active) _inventoryItem(store, row),
            if (used.isNotEmpty) ...[
              const SizedBox(height: 14),
              const _SectionHeading('使用记录'),
              for (final row in used) _inventoryItem(store, row),
            ],
          ] else ...[
            if (focus == null)
              Align(
                alignment: Alignment.centerLeft,
                child: FilledButton.icon(
                  key: ValueKey('publish-$kind'),
                  onPressed: working ? null : publish,
                  icon: const Icon(Icons.add_rounded),
                  label: Text(_venuePublishLabels[kind]!),
                ),
              ),
            const SizedBox(height: 12),
            if (visible.isEmpty)
              Text(
                focus != null
                    ? '这件内容已经撤下。'
                    : switch (kind) {
                        'shop' => '货架还空着，可以给伴侣上一张免打扫卫生卡。',
                        'tasks' => '发布一件希望对方帮忙的小事，并写下恋爱币奖励。',
                        _ => '把两个人想珍藏的东西放上展台。',
                      },
                style: const TextStyle(color: _faded),
              ),
            for (final row in visible)
              switch (kind) {
                'shop' => _listing(store, row),
                'tasks' => _task(store, row),
                _ => _exhibit(store, row),
              },
          ],
          if (kind == 'shop' && !bag && focus == null) ...[
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: () => _push(context, const _Shop()),
              icon: const Icon(Icons.chair_outlined),
              label: const Text('兑换共同装饰'),
            ),
          ],
          if (kind == 'museum' && focus == null) ...[
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: () => _push(context, const _Gallery()),
              icon: const Icon(Icons.auto_stories_outlined),
              label: const Text('纪念章与纪念画'),
            ),
          ],
        ],
      ),
    );
  }

  Widget _listing(MemoweStore store, _Row row) {
    final id = _str(row['id']),
        mine = row['author_id'] == store.me['id'],
        title = _str(row['title']);
    final price = row['price'] as int, effect = row['growth'] as int;
    final canPay = (store.wallet['coins'] as int? ?? 0) >= price;
    return _VenueCard(
      title: title,
      description: _str(row['description']),
      icon: Icons.confirmation_number_rounded,
      tint: const Color(0xFFFFE7C4),
      byline: '${_name(store, row['author_id'])} 上架',
      facts: ['$price 恋爱币', if (effect > 0) '使用时情感值 +$effect'],
      action: mine
          ? TextButton(
              onPressed: working
                  ? null
                  : () => remove(title, () => store.withdrawShopListing(id)),
              child: const Text('下架'),
            )
          : FilledButton(
              onPressed: working || !canPay
                  ? null
                  : () => act(
                      () async {
                        final op = purchases.putIfAbsent(
                          id,
                          store.newVenueOperationId,
                        );
                        await store.buyShopItem(id, op);
                        purchases.remove(id);
                      },
                      '已购入「$title」',
                      then: () {
                        bag = true;
                        focus = null;
                      },
                    ),
              child: Text(canPay ? '购买 · $price 恋爱币' : '余额不足'),
            ),
    );
  }

  Widget _inventoryItem(MemoweStore store, _Row row) {
    final id = _str(row['id']),
        used = row['used_at'] != null,
        title = _str(row['title']),
        effect = row['growth'] as int? ?? 0;
    final when = DateTime.tryParse(_str(row['used_at']))?.toLocal();
    return _VenueCard(
      title: title,
      description: _str(row['description']),
      icon: used ? Icons.check_circle_outline : Icons.redeem_outlined,
      tint: const Color(0xFFE9E4F8),
      byline: used
          ? '${_name(store, row['owner_id'])} 已使用${when == null ? '' : ' · ${_ymd(when)}'}'
          : '我的道具',
      facts: [if (effect > 0) used ? '共同情感值 +$effect' : '使用时情感值 +$effect'],
      action: used
          ? null
          : FilledButton(
              onPressed: working
                  ? null
                  : () => act(
                      () => store.useShopItem(id),
                      effect > 0 ? '已使用「$title」，共同情感值 +$effect' : '已使用「$title」',
                    ),
              child: const Text('使用道具'),
            ),
    );
  }

  Widget _task(MemoweStore store, _Row row) {
    final id = _str(row['id']),
        title = _str(row['title']),
        mine = row['author_id'] == store.me['id'],
        reward = row['reward'] as int;
    final status = row['status'];
    Widget? action;
    if (status == 'open') {
      action = mine
          ? TextButton(
              onPressed: working
                  ? null
                  : () => remove(title, () => store.withdrawHallTask(id)),
              child: const Text('撤回任务'),
            )
          : FilledButton(
              onPressed: working
                  ? null
                  : () => act(() => store.acceptHallTask(id), '已接下「$title」'),
              child: const Text('接下任务'),
            );
    } else if (status == 'accepted' && row['assignee_id'] == store.me['id']) {
      action = FilledButton(
        onPressed: working
            ? null
            : () => act(
                () => store.completeHallTask(id),
                '任务已完成，已获得 $reward 枚恋爱币',
              ),
        child: const Text('完成并领取奖励'),
      );
    }
    return _VenueCard(
      title: title,
      description: _str(row['description']),
      icon: Icons.assignment_outlined,
      tint: const Color(0xFFE4EEDD),
      byline: '${_name(store, row['author_id'])} 发布',
      facts: [
        switch (status) {
          'accepted' => '${_name(store, row['assignee_id'])} 进行中',
          'done' => '${_name(store, row['assignee_id'])} 已完成',
          _ => '待接取',
        },
        '奖励 $reward 恋爱币',
      ],
      action: action,
    );
  }

  Widget _exhibit(MemoweStore store, _Row row) {
    final model = row['model'] as Map?,
        title = _str(row['title']),
        id = _str(row['id']);
    return _VenueCard(
      title: title,
      description: _str(row['description']),
      icon: Icons.view_in_ar_outlined,
      tint: const Color(0xFFF3E2D2),
      byline: '${_name(store, row['author_id'])} 陈列',
      facts: [if (model != null) '${model['name']}'],
      action: Wrap(
        spacing: 8,
        alignment: WrapAlignment.end,
        children: [
          TextButton.icon(
            onPressed: working
                ? null
                : () => act(() => store.shareExhibit(id), '展品卡已加入聊天'),
            icon: const Icon(Icons.send_outlined),
            label: const Text('发到聊天'),
          ),
          if (model != null && widget.canFocus)
            FilledButton.icon(
              onPressed: working ? null : () => Navigator.pop(context, id),
              icon: const Icon(Icons.view_in_ar_outlined),
              label: const Text('近看模型'),
            ),
          if (row['author_id'] == store.me['id'])
            TextButton(
              onPressed: working
                  ? null
                  : () => remove(title, () => store.withdrawExhibit(id)),
              child: const Text('撤下展品'),
            ),
        ],
      ),
    );
  }
}

class _VenueBalance extends StatelessWidget {
  const _VenueBalance({required this.coins, required this.growth});
  final int coins, growth;
  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 9,
    runSpacing: 6,
    children: [
      _Tag('我的恋爱币  $coins', const Color(0xFFFFE9B8)),
      _Tag('共同情感值  $growth', const Color(0xFFF7D8D4)),
    ],
  );
}

class _VenueCard extends StatelessWidget {
  const _VenueCard({
    required this.title,
    required this.description,
    required this.icon,
    required this.tint,
    required this.byline,
    required this.facts,
    required this.action,
  });
  final String title, description, byline;
  final IconData icon;
  final Color tint;
  final List<String> facts;
  final Widget? action;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 8, bottom: 4),
    child: _Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              CircleAvatar(
                backgroundColor: tint,
                foregroundColor: _ink,
                child: Icon(icon),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 19,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    Text(
                      byline,
                      style: const TextStyle(fontSize: 12, color: _faded),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (description.isNotEmpty) ...[
            const SizedBox(height: 10),
            SelectableText(description),
          ],
          if (facts.isNotEmpty) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [for (final fact in facts) _Tag(fact, tint)],
            ),
          ],
          if (action != null)
            Align(alignment: Alignment.centerRight, child: action),
        ],
      ),
    ),
  );
}

class _VenueForm extends StatefulWidget {
  const _VenueForm({required this.kind, required this.operationId});
  final String kind, operationId;
  @override
  State<_VenueForm> createState() => _VenueFormState();
}

class _VenueFormState extends State<_VenueForm> {
  final form = GlobalKey<FormState>();
  String title = '', description = '', price = '', reward = '', growth = '0';
  PickedVenueModel? model;
  bool working = false;
  String? error;
  String? number(String? value, int low, int high) {
    final n = int.tryParse((value ?? '').trim());
    return n != null && n >= low && n <= high ? null : '请输入 $low 至 $high 的整数';
  }

  Future<void> submit() async {
    if (working || !form.currentState!.validate()) return;
    final store = _World.of(context), kind = widget.kind;
    final fields = <String, dynamic>{
      'id': widget.operationId,
      'title': title.trim(),
      'description': description.trim(),
    };
    setState(() {
      working = true;
      error = null;
    });
    try {
      switch (kind) {
        case 'shop':
          await store.listShopItem({
            ...fields,
            'price': int.parse(price.trim()),
            'growth': int.parse(growth.trim()),
          });
        case 'tasks':
          await store.postHallTask({
            ...fields,
            'reward': int.parse(reward.trim()),
          });
        case 'museum':
          await store.putExhibit(fields, model);
      }
      if (mounted) Navigator.pop(context, title.trim());
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
    } finally {
      if (mounted) setState(() => working = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = _World.of(context), kind = widget.kind;
    Widget amount(
      String label,
      String initial,
      int minimum,
      ValueChanged<String> save,
    ) => Padding(
      padding: const EdgeInsets.only(top: 12),
      child: TextFormField(
        decoration: InputDecoration(labelText: label),
        initialValue: initial,
        enabled: !working,
        keyboardType: TextInputType.number,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        validator: (v) => number(v, minimum, 10000),
        onChanged: save,
      ),
    );
    return Scaffold(
      appBar: SearchAppBar(title: Text(_venuePublishLabels[kind]!)),
      body: Form(
        key: form,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 5, 20, 30),
          children: [
            TextFormField(
              autofocus: true,
              maxLength: 100,
              enabled: !working,
              decoration: InputDecoration(
                labelText: switch (kind) {
                  'shop' => '道具名称',
                  'tasks' => '任务名称',
                  _ => '展品名称',
                },
              ),
              onChanged: (s) => title = s,
              validator: (v) => v == null || v.trim().isEmpty ? '请填写名称' : null,
            ),
            const SizedBox(height: 8),
            TextFormField(
              maxLength: 1200,
              maxLines: 3,
              enabled: !working,
              decoration: InputDecoration(
                labelText: switch (kind) {
                  'shop' => '使用约定（选填）',
                  'tasks' => '想请对方做什么（选填）',
                  _ => '展品故事（选填）',
                },
              ),
              onChanged: (s) => description = s,
            ),
            if (kind == 'shop') ...[
              amount('售价 · 恋爱币', '', 1, (s) => price = s),
              amount('使用后增加的共同情感值', '0', 0, (s) => growth = s),
            ],
            if (kind == 'tasks') amount('完成奖励 · 恋爱币', '', 1, (s) => reward = s),
            if (kind == 'museum') ...[
              const SizedBox(height: 12),
              OutlinedButton.icon(
                icon: const Icon(Icons.view_in_ar_outlined),
                label: Text(
                  model == null ? '从文件选择 3D 模型' : '更换模型 · ${model!.name}',
                ),
                onPressed: working
                    ? null
                    : () async {
                        try {
                          final picked = await store.pickGlbFile();
                          if (picked != null && mounted) {
                            setState(() => model = picked);
                          }
                        } catch (e) {
                          if (mounted) setState(() => error = e.toString());
                        }
                      },
              ),
              if (model == null)
                const Text(
                  '可上传带材质的 GLB 文件，最大 12 MiB。',
                  style: TextStyle(fontSize: 12, color: _faded),
                )
              else
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    onPressed: working
                        ? null
                        : () => setState(() => model = null),
                    child: const Text('移除已选文件'),
                  ),
                ),
            ],
            if (error != null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(
                  error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            const SizedBox(height: 18),
            FilledButton(
              onPressed: working ? null : submit,
              child: Text(working ? '正在保存…' : _venuePublishLabels[kind]!),
            ),
          ],
        ),
      ),
    );
  }
}
