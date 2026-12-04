import 'dart:async';
import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:memowe/store.dart';

http.Response _json(Object body, [int status = 200]) => http.Response.bytes(
  utf8.encode(jsonEncode(body)),
  status,
  headers: {'Content-Type': 'application/json'},
);

MemoweStore _store(MockClientHandler handle) => http.runWithClient(
  () => MemoweStore()
    ..server = 'https://journal.test'
    ..token = 'first',
  () => MockClient(handle),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  test(
    'secret read / write / retry stays separate from all shared data',
    () async {
      final methods = <String>[];
      var failed = false;
      final store = _store((req) async {
        expect(req.url.path, startsWith('/api/private-journals'));
        expect(req.headers['authorization'], 'Bearer first');
        methods.add(req.method);
        if (req.method == 'GET') return _json({'entries': []});
        if (req.method == 'DELETE') return _json({});
        final body = jsonDecode(req.body) as Json;
        expect(body.containsKey('location_pins'), false);
        if (req.method == 'POST' && !failed) {
          failed = true;
          return _json({'error': '暂时无法确认保存'}, 503);
        }
        return _json({
          ...body,
          'id': 'one',
          'visibility': 'private',
          'revision': req.method == 'POST' ? 1 : 2,
        });
      });
      addTearDown(store.dispose);
      const secret = {
        'id': 'one',
        'title': '私人的一天',
        'body': '从头到尾只有我能看',
        'location_pins': [],
      };
      await expectLater(
        store.saveJournalEntry(secret, isPrivate: true),
        throwsA(isA<ApiFailure>()),
      );
      expect(store.privateJournals, isEmpty);
      expect(await store.saveJournalEntry(secret, isPrivate: true), 'one');
      expect(store.privateJournals.single['body'], secret['body']);
      await store.saveJournalEntry(
        {'body': '只有我能修改', 'revision': 1},
        entryId: 'one',
        isPrivate: true,
      );
      expect(store.privateJournals.single['revision'], 2);
      await expectLater(
        store.saveJournalEntry(store.privateJournals.single, isPrivate: false),
        throwsStateError,
      );
      expect(store.activities, isEmpty);
      expect(jsonEncode(store.state), isNot(contains('只有我能修改')));
      await store.deletePrivateJournal('one');
      expect(store.privateJournals, isEmpty);
      expect(methods, ['POST', 'POST', 'PATCH', 'DELETE']);
    },
  );

  test(
    'a delayed old account response cannot restore a secret after logout',
    () async {
      final started = Completer<void>();
      final delayed = Completer<http.Response>();
      final store = _store((req) async {
        if (req.headers['authorization'] == 'Bearer first') {
          started.complete();
          return delayed.future;
        }
        return _json({
          'entries': [
            {'id': 'second-id', 'title': '新账户', 'visibility': 'private'},
          ],
        });
      });
      addTearDown(store.dispose);
      final oldRead = store.refreshPrivateJournals();
      await started.future;
      await store.logout();
      store.token = 'second';
      await store.refreshPrivateJournals();
      delayed.complete(
        _json({
          'entries': [
            {'id': 'old-id', 'title': '上一位用户的秘密', 'visibility': 'private'},
          ],
        }),
      );
      await expectLater(oldRead, throwsStateError);
      expect(store.privateJournals.single['id'], 'second-id');
    },
  );

  test(
    'slow refresh cannot restore an entry after an acknowledged deletion',
    () async {
      final begun = Completer<void>();
      final delayed = Completer<http.Response>();
      final methods = <String>[];
      final store = _store((req) async {
        methods.add(req.method);
        if (req.method == 'GET') {
          begun.complete();
          return delayed.future;
        }
        return _json({});
      });
      addTearDown(store.dispose);
      final refresh = store.refreshPrivateJournals();
      await begun.future;
      final delete = store.deletePrivateJournal('old');
      delayed.complete(
        _json({
          'entries': [
            {'id': 'old', 'visibility': 'private', 'body': '旧正文'},
          ],
        }),
      );
      await Future.wait([refresh, delete]);
      expect(methods, ['GET', 'DELETE']);
      expect(store.privateJournals, isEmpty);
    },
  );
}
