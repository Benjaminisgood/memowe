part of 'app.dart';

String _milestoneSourceDate(_Row a) =>
    _str(a['status'] == 'done' ? a['actual_date'] ?? a['date'] : a['date']);

bool _eligibleForMilestone(_Row a) {
  if (a['status'] != 'done' && a['status'] != 'journal') return false;
  if (a['pending'] == true ||
      a['withdrawn'] == true ||
      a['visibility'] == 'private' ||
      _str(a['id']).isEmpty) {
    return false;
  }
  final date = _milestoneSourceDate(a);
  final today = _ymd(DateTime.now().toUtc().add(const Duration(hours: 8)));
  return DateTime.tryParse(date) != null && date.compareTo(today) <= 0;
}

_Row? _milestone(_Row a) {
  final stamp = a['milestone'];
  if (stamp is! _Row ||
      !_eligibleForMilestone(a) ||
      stamp['date'] != _milestoneSourceDate(a) ||
      stamp['title'] != a['title']) {
    return null;
  }
  return stamp;
}

bool _hasStamp(_Row a) => _milestone(a)?['status'] == 'awarded';

List<String> _stampPlaces(_Row a) {
  final pins = a['locations'];
  if (pins is Map && pins.isNotEmpty) return pins.keys.map(_str).toList();
  // Preserve the actual place written on stamps created before map pins existed.
  final historical =
      _rows(a['visits'])
          .map((v) => _str(v['place']))
          .where((p) => p.isNotEmpty)
          .toSet()
          .toList()
        ..sort();
  return historical.isEmpty
      ? _strings(a['places']).toSet().toList()
      : historical;
}

List<_Row> _milestoneActivities(MemoweStore store, String status) =>
    store.activities.where((a) => _milestone(a)?['status'] == status).toList()
      ..sort((a, b) {
        final date = _milestoneSourceDate(b).compareTo(_milestoneSourceDate(a));
        return date != 0 ? date : _str(a['id']).compareTo(_str(b['id']));
      });

int _stampSeed(_Row a) {
  // Compute the same artwork on both devices and after restoring the database.
  var hash = 2166136261;
  for (final value in [
    _str(a['id']),
    _str(a['milestone']['date']),
    _str(a['milestone']['title']),
    ..._stampPlaces(a),
  ]) {
    for (final unit in [...value.codeUnits, 0]) {
      hash = ((hash ^ unit) * 16777619) & 0xffffffff;
    }
  }
  return hash;
}

enum _StampMotif { dining, train, cinema, nature, planet }

_StampMotif _stampMotif(_Row activity) {
  final words = [
    _str(activity['title']),
    ..._stampPlaces(activity),
  ].join(' ').toLowerCase();
  for (final entry in const {
    _StampMotif.train: ['列车', '地铁', '车站', '高铁', 'rail', 'train', 'metro'],
    _StampMotif.cinema: ['电影院', '观影', '电影', 'cinema', 'movie'],
    _StampMotif.dining: [
      '餐',
      '面馆',
      '吃饭',
      '咖啡',
      '甜品',
      '火锅',
      'cafe',
      'dinner',
      'restaurant',
    ],
    _StampMotif.nature: [
      '公园',
      '郊游',
      '散步',
      '植物园',
      '露营',
      '爬山',
      'park',
      'garden',
      'hike',
    ],
  }.entries) {
    if (entry.value.any(words.contains)) return entry.key;
  }
  return _StampMotif.planet;
}

class _StampPainter extends CustomPainter {
  const _StampPainter(this.seed, this.motif);
  final int seed;
  final _StampMotif motif;
  @override
  void paint(Canvas canvas, Size size) {
    final side = math.min(size.width, size.height);
    canvas.save();
    canvas.translate((size.width - side) / 2, (size.height - side) / 2);
    canvas.scale(side / 120);
    final colors = const [
      Color(0xFF307867),
      Color(0xFF9F4D4B),
      Color(0xFF6366A8),
      Color(0xFFA15C29),
    ];
    final ink = colors[seed % colors.length],
        fill = Paint()..color = ink,
        paper = Paint()..color = const Color(0xFFFFF7E5);
    final pen = Paint()
      ..color = ink
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = 2.3;
    for (var i = 0; i < 22; i++) {
      final angle = i * math.pi / 11;
      canvas.drawCircle(
        Offset(60 + 49 * math.cos(angle), 60 + 49 * math.sin(angle)),
        6.4,
        fill,
      );
    }
    canvas.drawCircle(const Offset(60, 60), 51, fill);
    canvas.drawCircle(const Offset(60, 60), 46, paper);
    canvas.drawCircle(const Offset(60, 60), 41, pen);
    for (var i = 0; i < 10; i++) {
      final angle = (i + (seed >> 4) % 10 / 10) * math.pi / 5;
      canvas.drawCircle(
        Offset(60 + 36.7 * math.cos(angle), 60 + 36.7 * math.sin(angle)),
        1,
        fill,
      );
    }
    void eyes(double x, double y) {
      canvas.drawCircle(Offset(x - 5, y), 1.5, fill);
      canvas.drawCircle(Offset(x + 5, y), 1.5, fill);
      canvas.drawArc(
        Rect.fromCenter(center: Offset(x, y + 2), width: 5, height: 3),
        0,
        math.pi,
        false,
        pen..strokeWidth = 1.15,
      );
      pen.strokeWidth = 2.3;
    }

    void line(double x1, double y1, double x2, double y2) =>
        canvas.drawLine(Offset(x1, y1), Offset(x2, y2), pen);
    switch (motif) {
      case _StampMotif.dining:
        final bowl = Path()
          ..moveTo(34, 58)
          ..lineTo(86, 58)
          ..quadraticBezierTo(81, 80, 60, 81)
          ..quadraticBezierTo(39, 80, 34, 58)
          ..close();
        canvas.drawPath(bowl, pen);
        line(45, 83, 74, 83);
        eyes(60, 66);
        for (final x in [50.0, 60.0, 70.0]) {
          canvas.drawPath(
            Path()
              ..moveTo(x, 52)
              ..cubicTo(x + 6, 48, x - 5, 44, x + 1, 40),
            pen,
          );
        }
      case _StampMotif.train:
        final rect = RRect.fromRectAndRadius(
          const Rect.fromLTRB(40, 38, 80, 77),
          const Radius.circular(8),
        );
        canvas.drawRRect(rect, pen);
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            const Rect.fromLTRB(45, 45, 75, 59),
            const Radius.circular(3),
          ),
          pen,
        );
        line(60, 45, 60, 59);
        eyes(60, 66);
        line(46, 77, 40, 84);
        line(74, 77, 80, 84);
        line(44, 81, 76, 81);
      case _StampMotif.cinema:
        canvas.save();
        canvas.translate(60, 60);
        canvas.rotate(-.12);
        canvas.translate(-60, -60);
        final ticket = Path()
          ..moveTo(34, 46)
          ..lineTo(86, 46)
          ..lineTo(86, 54)
          ..quadraticBezierTo(78, 59, 86, 64)
          ..lineTo(86, 74)
          ..lineTo(34, 74)
          ..lineTo(34, 65)
          ..quadraticBezierTo(42, 60, 34, 54)
          ..close();
        canvas.drawPath(ticket, pen);
        for (var y = 49; y < 73; y += 6) {
          line(72, y.toDouble(), 72, y + 2.0);
        }
        eyes(54, 59);
        canvas.restore();
      case _StampMotif.nature:
        final leaf = Path()
          ..moveTo(39, 69)
          ..quadraticBezierTo(35, 44, 77, 37)
          ..quadraticBezierTo(89, 73, 54, 76)
          ..quadraticBezierTo(45, 77, 39, 69);
        canvas.drawPath(leaf, pen);
        line(39, 78, 53, 66);
        eyes(62, 55);
      case _StampMotif.planet:
        canvas.drawCircle(const Offset(56, 60), 17, pen);
        eyes(56, 59);
        canvas.drawArc(
          const Rect.fromLTRB(28, 53, 84, 75),
          .12,
          2.9,
          false,
          pen,
        );
        canvas.drawCircle(const Offset(78, 42), 6, pen);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_StampPainter old) =>
      seed != old.seed || motif != old.motif;
}

class _StampFace extends StatelessWidget {
  const _StampFace(this.activity, {this.large = false});
  final _Row activity;
  final bool large;
  @override
  Widget build(BuildContext context) {
    final places = _stampPlaces(activity);
    final milestone = activity['milestone'] as _Row;
    const placeLabel = '活动地点';
    final emblem = CustomPaint(
      size: Size.square(large ? 130 : 68),
      painter: _StampPainter(_stampSeed(activity), _stampMotif(activity)),
    );
    final text = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: large
          ? CrossAxisAlignment.center
          : CrossAxisAlignment.start,
      children: [
        Text(
          _str(milestone['title']),
          textAlign: large ? TextAlign.center : null,
          maxLines: large ? null : 2,
          overflow: large ? null : TextOverflow.ellipsis,
          style: TextStyle(
            color: _ink,
            fontSize: large ? 23 : 16,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 5),
        Text(
          _str(milestone['reason']),
          textAlign: large ? TextAlign.center : null,
          maxLines: large ? null : 3,
          overflow: large ? null : TextOverflow.ellipsis,
          style: const TextStyle(color: _ink, height: 1.45),
        ),
        const SizedBox(height: 3),
        Text(
          _dateLabel(milestone['date']),
          style: const TextStyle(color: _faded),
        ),
        if (places.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 3),
            child: Text(
              '$placeLabel · ${places.join(' · ')}',
              maxLines: large ? null : 2,
              overflow: large ? null : TextOverflow.ellipsis,
              textAlign: large ? TextAlign.center : null,
            ),
          ),
      ],
    );
    return Container(
      key: ValueKey('stamp-face-${activity['id']}'),
      padding: EdgeInsets.all(large ? 20 : 12),
      decoration: BoxDecoration(
        color: const Color(0xFFFFF9EA),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE3D5B9)),
      ),
      child: large
          ? Column(children: [emblem, const SizedBox(height: 12), text])
          : Row(
              children: [
                emblem,
                const SizedBox(width: 12),
                Expanded(child: text),
                const Icon(Icons.chevron_right, color: _faded),
              ],
            ),
    );
  }
}

class _MilestoneProposalDialog extends StatefulWidget {
  const _MilestoneProposalDialog(this.record);
  final _Row record;

  @override
  State<_MilestoneProposalDialog> createState() =>
      _MilestoneProposalDialogState();
}

class _MilestoneProposalDialogState extends State<_MilestoneProposalDialog> {
  String reason = '';
  String? proposalId, error;
  bool saving = false;

  Future<void> submit() async {
    if (saving || reason.trim().isEmpty) return;
    final store = _World.of(context);
    final a = widget.record;
    setState(() {
      saving = true;
      error = null;
    });
    try {
      await store.updateMilestone(
        _str(a['id']),
        'propose',
        proposalId ??= store.newMilestoneId(),
        reason: reason.trim(),
        source: {
          'title': a['title'],
          'date': _milestoneSourceDate(a),
          'status': a['status'],
        },
      );
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        setState(() {
          saving = false;
          error = e.toString();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => PopScope<void>(
    canPop: !saving,
    child: AlertDialog(
      scrollable: true,
      title: const Text('提议为里程碑'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            _str(widget.record['title']),
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
          Text(
            _dateLabel(_milestoneSourceDate(widget.record)),
            style: const TextStyle(color: _faded),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('milestone-reason'),
            autofocus: true,
            readOnly: saving,
            minLines: 2,
            maxLines: 4,
            maxLength: 200,
            onChanged: (v) => setState(() => reason = v),
            decoration: const InputDecoration(hintText: '这件事为什么值得你们记住？'),
          ),
          if (error != null)
            Semantics(
              liveRegion: true,
              child: Text(
                error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: saving ? null : () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: saving || reason.trim().isEmpty ? null : submit,
          child: const Text('发给对方确认'),
        ),
      ],
    ),
  );
}

class _MilestoneReview extends StatefulWidget {
  const _MilestoneReview(this.record, {this.showSource = false});
  final _Row record;
  final bool showSource;

  @override
  State<_MilestoneReview> createState() => _MilestoneReviewState();
}

class _MilestoneReviewState extends State<_MilestoneReview> {
  bool busy = false;

  Future<void> respond(String action) async {
    if (busy) return;
    final store = _World.of(context);
    final proposal = widget.record['milestone'] as _Row;
    setState(() => busy = true);
    try {
      await _action(
        context,
        () => store.updateMilestone(
          _str(widget.record['id']),
          action,
          _str(proposal['id']),
          expectedStatus: action == 'remove' ? 'proposed' : null,
        ),
      );
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = _World.of(context);
    final proposal = widget.record['milestone'] as _Row;
    final mine = proposal['proposer_id'] == store.me['id'];
    return _Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(mine ? '等对方确认' : '等你确认', style: const TextStyle(color: _faded)),
          const SizedBox(height: 4),
          if (widget.showSource)
            TextButton(
              onPressed: () => _push<void>(
                context,
                _ActivityDetail(_str(widget.record['id'])),
              ),
              child: Text(_str(proposal['title'])),
            ),
          Text(
            '${_name(store, proposal['proposer_id'])}提议 · ${_dateLabel(proposal['date'])}',
            style: const TextStyle(fontSize: 13, color: _faded),
          ),
          const SizedBox(height: 5),
          Text(
            _str(proposal['reason']),
            style: const TextStyle(fontSize: 16, color: _ink, height: 1.45),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            children: [
              if (!mine)
                FilledButton.tonal(
                  onPressed: busy ? null : () => respond('confirm'),
                  child: const Text('确认里程碑'),
                ),
              TextButton(
                onPressed: busy ? null : () => respond('remove'),
                child: Text(mine ? '撤回提议' : '婉拒'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _StampLink extends StatelessWidget {
  const _StampLink(this.activity);
  final _Row activity;
  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: '查看纪念章',
    child: InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: () => _push(
        context,
        _StampDetail(_str(activity['id']), _str(activity['milestone']['id'])),
      ),
      child: _StampFace(activity),
    ),
  );
}

class _StampDetail extends StatefulWidget {
  const _StampDetail(this.id, this.proposalId);
  final String id, proposalId;
  @override
  State<_StampDetail> createState() => _StampDetailState();
}

class _StampDetailState extends State<_StampDetail> {
  bool back = false;
  bool removing = false;

  Future<void> remove() async {
    if (removing) return;
    final store = _World.of(context);
    setState(() => removing = true);
    try {
      if (await _confirm(context, '撤下这枚纪念章？', '这枚章将从你们的纪念馆移除，原记录会保留。') &&
          mounted) {
        await _action(
          context,
          () => store.updateMilestone(
            widget.id,
            'remove',
            widget.proposalId,
            expectedStatus: 'awarded',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => removing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = _World.of(context);
    final a = _withId(store.activities, widget.id);
    if (a == null ||
        !_hasStamp(a) ||
        a['milestone']['id'] != widget.proposalId) {
      return Scaffold(
        appBar: SearchAppBar(title: const Text('里程碑纪念章')),
        body: const Center(child: Text('这枚纪念章已不在展墙上。')),
      );
    }
    final milestone = a['milestone'] as _Row;
    final source = _withId(store.messages, a['source_id']);
    final entries = <({String label, _Row row})>[
      if (source != null &&
          (_str(source['activity_id']).isEmpty ||
              source['activity_id'] == widget.id) &&
          source['withdrawn'] != true &&
          source['pending'] != true &&
          (_str(source['text']).isNotEmpty ||
              _str(source['asset_id']).isNotEmpty))
        (label: '收藏的聊天', row: source),
      for (final row in _rows(a['contributions']))
        if (row['withdrawn'] != true &&
            row['pending'] != true &&
            (_str(row['text']).isNotEmpty || _str(row['asset_id']).isNotEmpty))
          (label: '补记', row: row),
    ];
    return Scaffold(
      appBar: SearchAppBar(
        title: const Text('里程碑纪念章'),
        actions: [
          IconButton(
            tooltip: '撤下纪念章',
            onPressed: removing ? null : remove,
            icon: const Icon(Icons.remove_circle_outline),
          ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 28),
          children: [
            if (!back)
              _StampFace(a, large: true)
            else ...[
              Text(
                _str(milestone['title']),
                style: const TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                ),
              ),
              Text(
                '票背 · ${_dateLabel(milestone['date'])}',
                style: const TextStyle(color: _faded),
              ),
              const SizedBox(height: 12),
              SelectableText(
                _str(milestone['reason']),
                style: const TextStyle(fontSize: 18, height: 1.5),
              ),
              Text(
                '${_name(store, milestone['proposer_id'])}提议 · ${_name(store, milestone['confirmed_by_id'])}确认',
                style: const TextStyle(color: _faded),
              ),
              if (_str(a['body']).isNotEmpty) ...[
                const SizedBox(height: 16),
                SelectableText(
                  _str(a['body']),
                  style: const TextStyle(height: 1.5),
                ),
              ],
              const SizedBox(height: 12),
              if (entries.isEmpty)
                const Text('还没有补记', style: TextStyle(color: _faded)),
              for (final e in entries)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: _Panel(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${_name(store, e.row['author_id'])} · ${e.label}',
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        if (_str(e.row['text']).isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: SelectableText(_str(e.row['text'])),
                          ),
                        if (_str(e.row['asset_id']).isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: _Asset(_str(e.row['asset_id'])),
                          ),
                      ],
                    ),
                  ),
                ),
            ],
            const SizedBox(height: 16),
            OutlinedButton.icon(
              onPressed: () => setState(() => back = !back),
              icon: const Icon(Icons.flip_to_back_outlined),
              label: Text(back ? '翻回章面' : '翻看票背'),
            ),
            if (back)
              TextButton(
                onPressed: () => _push(context, _ActivityDetail(widget.id)),
                child: const Text('打开记录'),
              ),
          ],
        ),
      ),
    );
  }
}
