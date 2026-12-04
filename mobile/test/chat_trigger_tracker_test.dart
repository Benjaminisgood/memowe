import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:memowe/plugins/chat_play/triggers.dart';

typedef _Row = Map<String, dynamic>;
_Row _msg(int seq, String text, [_Row more = const {}]) => {
  'id': 'm$seq',
  'seq': seq,
  'text': text,
  ...more,
};
_Row _config(
  List<String> enabled, {
  List<String> recognize = const [],
  List<_Row> codes = const [],
}) => {
  'plugins': {
    for (final kind in enabled)
      kind: {
        'enabled': true,
        'partner_enabled': true,
        'both_recognize': recognize.contains(kind),
      },
  },
  'codes': codes,
};

void main() {
  late ChatTriggerTracker tracker;
  final messages = <_Row>[];
  var session = 'A';
  Future<bool> step(
    _Row overview, {
    bool child = false,
    Future<List<_Row>> Function(List<String> ids)? recognize,
  }) => tracker.update(
    session: session,
    messages: messages,
    overview: overview,
    childEnabled: child,
    recognize:
        recognize ??
        (_) => throw StateError('local-only path called the server'),
  );
  setUp(() {
    tracker = ChatTriggerTracker();
    messages.clear();
    session = 'A';
  });

  test(
    'local commands respect a fresh baseline, exact spellings, card exclusions and withdrawals',
    () async {
      final options = _config(
        ['code', 'draw'],
        codes: [
          {'id': 'r', 'phrase': '月球下班了'},
        ],
      );
      messages.add(_msg(1, '月球下班了'));
      await step(options, child: true);
      messages.addAll([
        _msg(2, '今天月球下班了'),
        _msg(3, '月球下班了'),
        _msg(4, '/接画'),
        _msg(5, '让小朋友来评评理'),
        _msg(6, '不要让小朋友来评评理'),
        _msg(7, '/邀请小孩'),
        _msg(8, '/接画', {'activity_id': 'card'}),
        _msg(9, '月球下班了', {'is_edit_notice': true}),
        _msg(10, '/邀请小孩', {'withdrawn': true}),
        _msg(11, '/接画', {'seq': null, 'pending': true}),
      ]);
      expect(await step(options, child: true), isTrue);
      expect(tracker.hints.map((h) => (h.id, h.kind)), [
        ('m3', 'code'),
        ('m4', 'draw'),
        ('m5', 'child'),
        ('m7', 'child'),
      ]);
      tracker.dismiss(tracker.hints.first);
      messages[3] = _msg(4, '', {'withdrawn': true});
      expect(await step(options, child: true), isTrue);
      expect(tracker.hints.map((h) => h.id), ['m5', 'm7']);
      expect(await step(options, child: true), isFalse);
      session = 'B';
      await step(options, child: true);
      expect(tracker.hints, isEmpty);
    },
  );

  test(
    'each new recognition permission has its own cutoff; unsolicited model results are dropped',
    () async {
      final first = _config(['wishes', 'dinner'], recognize: ['dinner']);
      final both = _config(
        ['wishes', 'dinner'],
        recognize: ['dinner', 'wishes'],
      );
      await step(first);
      messages.add(_msg(1, '下次一起去海边'));
      final waited = Completer<List<_Row>>();
      final firstCall = step(
        first,
        recognize: (ids) {
          expect(ids, ['m1']);
          return waited.future;
        },
      );
      await step(both);
      waited.complete([
        {'id': 'm1', 'kind': 'wishes', 'intent': 'save'},
      ]);
      await firstCall;
      expect(tracker.hints, isEmpty);
      messages.add(_msg(2, '下次一起去听海'));
      await step(
        both,
        recognize: (ids) async => [
          {'id': 'past', 'kind': 'wishes', 'intent': 'save'},
          {'id': 'm2', 'kind': 'listen', 'intent': 'open'},
          {'id': 'm2', 'kind': 'wishes', 'intent': 'save'},
          {'id': 'm2', 'kind': 'dinner', 'intent': 'open'},
        ],
      );
      expect(tracker.hints.map((h) => (h.id, h.kind)), [('m2', 'wishes')]);
      tracker.dismiss(tracker.hints.single);
      await step(both);
      expect(tracker.hints, isEmpty);
    },
  );

  test(
    'offline retry sends at most 16 IDs; revocation and account changes discard delayed replies',
    () async {
      final yes = _config(['dinner'], recognize: ['dinner']);
      await step(yes);
      messages.addAll(List.generate(18, (i) => _msg(i + 1, '晚饭吃什么')));
      int attempts = 0;
      await step(
        yes,
        recognize: (ids) async {
          attempts++;
          throw Exception('offline');
        },
      );
      final chunks = <int>[];
      await step(
        yes,
        recognize: (ids) async {
          chunks.add(ids.length);
          return [
            for (final id in ids)
              {'id': id, 'kind': 'dinner', 'intent': 'open'},
          ];
        },
      );
      expect(attempts, 1);
      expect(chunks, [16, 2]);
      messages.add(_msg(19, '点什么'));
      final late = Completer<List<_Row>>();
      final pending = step(yes, recognize: (_) => late.future);
      messages[18] = _msg(19, '点什么', {'withdrawn': true});
      await step(yes);
      late.complete([
        {'id': 'm19', 'kind': 'dinner', 'intent': 'open'},
      ]);
      await pending;
      expect(tracker.hints.any((h) => h.id == 'm19'), isFalse);
      messages.add(_msg(20, '晚饭吃什么'));
      final stale = Completer<List<_Row>>();
      final old = step(yes, recognize: (_) => stale.future);
      session = 'B';
      await step(yes);
      stale.complete([
        {'id': 'm20', 'kind': 'dinner', 'intent': 'open'},
      ]);
      await old;
      expect(tracker.hints, isEmpty);
    },
  );

  test(
    'child-only mode never queries other plugins or consents for anyone, and newly added codes ignore history',
    () async {
      final empty = _config([]);
      await step(empty, child: true);
      messages.addAll([
        _msg(1, '月球下班了'),
        _msg(2, '让小朋友来评评理'),
        _msg(3, '听我说一会儿'),
      ]);
      await step(empty, child: true);
      expect(tracker.hints.map((h) => (h.kind, h.intent)), [('child', 'open')]);
      final added = _config(
        ['code'],
        codes: [
          {'id': 'r', 'phrase': '月球下班了'},
        ],
      );
      await step(added);
      expect(tracker.hints, isEmpty);
      messages.add(_msg(4, '月球下班了'));
      await step(added);
      expect(tracker.hints.single.id, 'm4');
    },
  );
}
