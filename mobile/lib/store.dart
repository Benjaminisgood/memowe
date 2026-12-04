import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data' show BytesBuilder;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import 'asset_preparer.dart';
import 'landmark_model_cache.dart';
import 'cloud_notifications.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'asset_viewer.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

typedef Json = Map<String, dynamic>;
typedef PickedVenueModel = ({String name, String path});

enum ChatPlugin {
  appointment,
  memoryCard,
  childVisit,
  dinner,
  code,
  wishes,
  draw,
  listen,
  guess,
}

class ApiFailure implements Exception {
  const ApiFailure(this.status, this.message);
  final int status;
  final String message;
  @override
  String toString() => message;
}

List<Json> _rows(dynamic value) => value is List
    ? value.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
    : [];

int newestChatFirst(Json a, Json b) {
  final aSeq = a['seq'], bSeq = b['seq'];
  if (aSeq is num && bSeq is num) return bSeq.compareTo(aSeq);
  if (a['pending'] == true && b['pending'] != true) return -1;
  if (b['pending'] == true && a['pending'] != true) return 1;
  final byDate = (b['created_at'] ?? '').toString().compareTo(
    (a['created_at'] ?? '').toString(),
  );
  return byDate != 0
      ? byDate
      : b['id'].toString().compareTo(a['id'].toString());
}

/// Serializes native changes, including a clear queued behind an OS permission prompt.
class DeviceAnniversaryReminders {
  static const _channel = MethodChannel('app.memowe/notifications');
  static const _preference = 'memowe.anniversary-notifications.v1';
  final _storage = const FlutterSecureStorage();
  Future<void> _pending = Future.value();
  String _owner = '';
  String? _signature;
  bool enabled = false;

  Future<void> _serialize(Future<void> Function() work) {
    final next = _pending.then((_) => work());
    _pending = next.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return next;
  }

  Future<void> restore(String session) async {
    _owner = session;
    _signature = null;
    final pref = await _storage.read(key: _preference);
    if (_owner != session) return;
    enabled = session.isNotEmpty && pref == session;
    if (!enabled) await disable();
  }

  Future<void> apply(
    String session,
    List<Json> entries, {
    bool requestPermission = false,
    bool force = false,
  }) => _serialize(() async {
    if (session.isEmpty ||
        session != _owner ||
        (!enabled && !requestPermission)) {
      return;
    }
    final agenda = [
      for (final row in entries)
        {'id': row['id'], 'date': row['date'], 'annual': row['annual']},
    ]..sort((a, b) => a['id'].toString().compareTo(b['id'].toString()));
    final now = DateTime.now();
    final signature = jsonEncode([
      now.year,
      now.month,
      now.day,
      now.timeZoneOffset.inMinutes,
      agenda,
    ]);
    if (!force && !requestPermission && _signature == signature) return;
    await _channel.invokeMethod<void>('scheduleAnniversaries', {
      'anniversaries': agenda,
      'requestPermission': requestPermission,
    });
    if (session != _owner) return;
    if (requestPermission) {
      try {
        await _storage.write(key: _preference, value: session);
      } catch (_) {
        await _channel.invokeMethod<void>('clearAnniversaries');
        rethrow;
      }
      if (session != _owner) return;
      enabled = true;
    }
    _signature = signature;
  });

  Future<void> disable({bool leave = false}) {
    if (leave) _owner = '';
    enabled = false;
    _signature = null;
    return _serialize(() async {
      enabled = false;
      _signature = null;
      try {
        await _storage.delete(key: _preference);
      } finally {
        await _channel.invokeMethod<void>('clearAnniversaries');
      }
    });
  }
}

class MemoweStore extends ChangeNotifier with WidgetsBindingObserver {
  final _client = http.Client();
  final _secure = const FlutterSecureStorage();
  final _uuid = const Uuid();
  LandmarkModelCache? _landmarkCache, _miniaturePreviewCache;
  final _previewReads = <String, Future<Uint8List>>{};
  late Database _db;
  late Directory _files;
  bool ready = false;
  bool busy = false;
  String error = '';
  String server = '';
  String token = '';
  String? recovery;
  String _sid = '';
  Json _saved = {};
  List<Json> _pending = [];
  ({Json metadata, Uint8List bytes})? _chatFileDraft;
  // Secret entries are held only in memory. Neither the shared SQLite snapshot
  // nor the offline operation log is a destination for this collection.
  List<Json> _privateJournals = [];
  Future<void> _privateJournalQueue = Future.value();
  Set<ChatPlugin> _chatPlugins = {ChatPlugin.appointment};
  bool hasChatPlugin(ChatPlugin plugin) => _chatPlugins.contains(plugin);
  Set<ChatPlugin> _foregroundChatPlugins = {};
  Future<void> _foregroundSave = Future.value();
  bool listensToChatPlugin(ChatPlugin plugin) =>
      _foregroundChatPlugins.contains(plugin);
  WebSocket? _socket;
  bool _connecting = false;
  Timer? _timer;
  Timer? _agentRefresh;
  Future<void>? _syncing;
  bool _again = false;
  late final _cloud = DeviceCloudNotifications((
    base,
    bearer,
    method,
    path,
    body,
  ) async {
    await _request(base, bearer, method, path, body);
  });
  bool cloudNotificationBusy = false;
  String? cloudNotificationError;
  DateTime? _lastCloudCheck;
  bool get cloudNotificationsEnabled => _cloud.enabled;
  bool get cloudNotificationsConfirmed => _cloud.confirmed;
  bool get cloudCleanupPending => _cloud.cleanupPending;
  final _reminders = DeviceAnniversaryReminders();
  bool get anniversaryRemindersEnabled => _reminders.enabled;
  String? anniversaryReminderError;

  Json get me => Map<String, dynamic>.from(_saved['me'] ?? {});
  Json get wallet => Map<String, dynamic>.from(_saved['wallet'] ?? {});
  String? get invite => _saved['invite'] as String?;
  String? get snapshotVersion => _saved['version'] as String?;
  String get agentName => _saved['agent_name'] as String? ?? 'AI';
  List<Json> get members => _rows(_saved['members']);
  List<Json> get art => _rows(_saved['art']);
  List<Json> get privateJournals => List.unmodifiable(_privateJournals);
  Map<String, String> get authHeaders => {'Authorization': 'Bearer $token'};
  Uri assetUrl(String id) => Uri.parse('$server/api/assets/$id');
  Json get state => {
    ..._saved,
    'messages': messages,
    'activities': activities,
    'anniversaries': anniversaries,
  };

  List<Json> get anniversaries {
    final rows = {
      for (final item in _rows(_saved['anniversaries'])) item['id']: item,
    };
    for (final op in _pending) {
      final path = (op['path'] as String).split('/');
      if (path.first != 'anniversaries') continue;
      final body = op['body'] as Json;
      final id = path.length == 1 ? body['id'] : path[1];
      if (op['method'] == 'DELETE') {
        rows.remove(id);
      } else if (path.length == 1 || rows.containsKey(id)) {
        rows[id] = {...?rows[id], ...body, 'id': id, 'pending': true};
      }
    }
    return rows.values.toList()
      ..sort((a, b) => a['date'].toString().compareTo(b['date'].toString()));
  }

  List<Json> get messages {
    final items = {for (final m in _rows(_saved['messages'])) m['id']: m};
    final files = {
      for (final op in _pending.where(
        (o) => o['path'] == 'assets' && o['body']['kind'] == 'file',
      ))
        op['body']['id']: _fileMetadata(op['body'] as Json),
    };
    for (final op in _pending.where((e) => e['path'] == 'messages')) {
      final b = op['body'] as Json;
      items.putIfAbsent(
        b['id'],
        () => {
          ...b,
          'file': ?files[b['asset_id']],
          if (op['method'] == 'UPLOAD')
            'npc_media': {'id': b['id'], 'kind': 'model', 'name': b['name']},
          'author_id': me['id'],
          'created_at': op['created_at'],
          'pending': true,
        },
      );
    }
    for (final op in _pending) {
      final path = (op['path'] as String).split('/');
      if (path.length != 3 ||
          path.first != 'messages' ||
          path.last != 'reaction') {
        continue;
      }
      final message = items[path[1]];
      if (message == null || message['withdrawn'] == true) continue;
      final reactions = _rows(message['reactions'])
        ..removeWhere((r) => r['author_id'] == me['id']);
      if (op['method'] == 'PUT') {
        reactions.add({
          'author_id': me['id'],
          'sticker_id': op['body']['sticker_id'],
          'pending': true,
        });
      }
      items[path[1]] = {...message, 'reactions': reactions};
    }
    return items.values.toList();
  }

  List<Json> get stickers {
    final items = {for (final s in _rows(_saved['stickers'])) s['id']: s};
    for (final op in _pending.where((e) => e['path'] == 'stickers')) {
      final sticker = op['body'] as Json;
      items.putIfAbsent(
        sticker['id'],
        () => {...sticker, 'author_id': me['id'], 'pending': true},
      );
    }
    return items.values.toList();
  }

  List<Json> get activities {
    final items = {for (final a in _rows(_saved['activities'])) a['id']: a};
    for (final op in _pending) {
      final b = op['body'] as Json;
      final path = (op['path'] as String).split('/');
      if (path.first != 'activities') continue;
      if (path.length == 1) {
        items.putIfAbsent(
          b['id'],
          () => {
            'contributions': [],
            ...b,
            'author_id': me['id'],
            'pending': true,
          },
        );
      } else if (items.containsKey(path[1])) {
        final activity = Map<String, dynamic>.from(items[path[1]]!);
        if (path.length == 2) {
          if ([
            'title',
            'date',
            'status',
          ].any((key) => b.containsKey(key) && b[key] != activity[key])) {
            activity['pending'] = true;
            activity['milestone'] = null;
          }
          activity.addAll(b);
        } else if (path.last == 'contributions') {
          final contributions = _rows(activity['contributions']);
          if (!contributions.any((e) => e['id'] == b['id'])) {
            contributions.add({...b, 'author_id': me['id'], 'pending': true});
          }
          activity['contributions'] = contributions;
        }
        items[path[1]] = activity;
      }
    }
    return items.values.toList();
  }

  Future<void> initialize() async {
    try {
      final support = await getApplicationSupportDirectory();
      _files = Directory('${support.path}/memowe_private');
      await _files.create(recursive: true);
      _db = await openDatabase(
        '${_files.path}/client.sqlite3',
        version: 1,
        onCreate: (db, _) async {
          await db.execute(
            'CREATE TABLE cache (session TEXT PRIMARY KEY, snapshot TEXT NOT NULL)',
          );
          await db.execute(
            'CREATE TABLE outbox (seq INTEGER PRIMARY KEY AUTOINCREMENT, session TEXT NOT NULL, operation TEXT NOT NULL)',
          );
        },
      );
      final data = await _secure.read(key: 'memowe.session.v1');
      if (data != null) {
        final session = jsonDecode(data) as Json;
        server = session['server'];
        token = session['token'];
        _sid = session['id'];
        recovery = session['recovery'];
        final plugins = await _secure.read(key: 'memowe.chat.plugins.$_sid');
        if (plugins != null) {
          final names = jsonDecode(plugins) as List;
          _chatPlugins = ChatPlugin.values
              .where((p) => names.contains(p.name))
              .toSet();
        }
        _foregroundChatPlugins = await _restorePluginListeners(_sid);
        final rows = await _db.query(
          'cache',
          where: 'session=?',
          whereArgs: [_sid],
        );
        if (rows.isNotEmpty) {
          _saved = jsonDecode(rows.first['snapshot'] as String) as Json;
        }
        _syncLandmarkCache();
        await _loadQueue();
      }
      await _restoreAnniversaryReminders();
      await _cloud.restore(_sid);
      WidgetsBinding.instance.addObserver(this);
      _timer = Timer.periodic(const Duration(seconds: 12), (_) => _tick());
      ready = true;
      notifyListeners();
      _tick();
    } catch (_) {
      error = '本机私有存储初始化失败，请检查设备可用空间后重新打开。';
      notifyListeners();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_reconcileAnniversaries(force: true));
      _lastCloudCheck = null;
      _tick();
    } else {
      _agentRefresh?.cancel();
    }
  }

  void _scheduleAgentRefresh() {
    _agentRefresh?.cancel();
    if (token.isEmpty ||
        error.isNotEmpty ||
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      return;
    }
    final history = _saved['messages'] as List? ?? const [];
    final waiting = history.reversed.any((message) {
      final status = message['agent_card']?['status'];
      return status == 'queued' || status == 'working';
    });
    if (waiting) {
      _agentRefresh = Timer(
        const Duration(seconds: 2),
        () => unawaited(refresh()),
      );
    }
  }

  void _tick() {
    if (ready) _refreshCloudRegistration();
    if (token.isEmpty || !ready) return;
    unawaited(_reconcileAnniversaries());
    unawaited(refresh());
    if (_socket == null && !_connecting) unawaited(_connect());
  }

  Future<void> _connect() async {
    _connecting = true;
    final id = _sid;
    try {
      final uri = Uri.parse('$server/api/ws');
      final ws = await WebSocket.connect(
        uri.replace(scheme: uri.scheme == 'https' ? 'wss' : 'ws').toString(),
        headers: authHeaders,
      ).timeout(const Duration(seconds: 6));
      if (_sid != id) {
        await ws.close();
        return;
      }
      _socket = ws;
      ws.pingInterval = const Duration(seconds: 22);
      void closed() {
        if (identical(_socket, ws)) _socket = null;
      }

      ws.listen(
        (_) {
          if (_sid == id) unawaited(refresh());
        },
        onError: (_) => closed(),
        onDone: closed,
        cancelOnError: true,
      );
      unawaited(refresh());
    } catch (_) {
      // Polling also catches revocation when a proxy has no WebSocket support.
    } finally {
      _connecting = false;
    }
  }

  String _origin(String input) {
    final uri = Uri.tryParse(input.trim());
    if (uri == null ||
        !['http', 'https'].contains(uri.scheme) ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        (uri.path.isNotEmpty && uri.path != '/')) {
      throw const FormatException('请输入服务器地址，例如 https://memowe.example.com');
    }
    if (uri.scheme != 'https' && !kDebugMode) {
      throw const FormatException('正式版服务器需要 HTTPS');
    }
    return uri.origin;
  }

  Future<Json> _request(
    String base,
    String secret,
    String method,
    String path, [
    Json? body,
    Duration headerTimeout = const Duration(seconds: 9),
  ]) async {
    final req = http.Request(method, Uri.parse('$base/api/$path'))
      ..followRedirects = false;
    if (secret.isNotEmpty) req.headers['Authorization'] = 'Bearer $secret';
    if (body != null) {
      req.headers['Content-Type'] = 'application/json';
      req.body = jsonEncode(body);
    }
    final res = await http.Response.fromStream(
      await _client.send(req).timeout(headerTimeout),
    ).timeout(const Duration(seconds: 12));
    return _jsonResponse(res);
  }

  Json _jsonResponse(http.Response res) {
    dynamic data;
    try {
      data = jsonDecode(utf8.decode(res.bodyBytes));
    } on FormatException {
      data = null;
    }
    if (res.statusCode < 200 || res.statusCode >= 300) {
      final details = data is Map ? data['error'] ?? data['detail'] : null;
      throw ApiFailure(
        res.statusCode,
        details?.toString() ?? '服务器未能完成操作（${res.statusCode}）',
      );
    }
    return data is Map ? Map<String, dynamic>.from(data) : {};
  }

  Future<void> _authenticate(String address, String path, Json input) async {
    if (!ready) throw StateError('本机存储正在准备');
    final origin = _origin(address);
    final result = await _request(origin, '', 'POST', path, input);
    if (result['token'] is! String) throw const ApiFailure(502, '服务器回复中缺少身份令牌');
    await logout();
    _sid = _uuid.v4();
    token = result['token'];
    server = origin;
    recovery = (result['recovery'] ?? result['recovery_code']) as String?;
    await _secure.write(
      key: 'memowe.session.v1',
      value: jsonEncode({
        'id': _sid,
        'server': server,
        'token': token,
        'recovery': recovery,
      }),
    );
    await _restoreAnniversaryReminders();
    await _cloud.restore(_sid);
    _lastCloudCheck = null;
    _saved = {'invite': result['invite']};
    await refresh();
    _tick();
  }

  Future<void> pair(String server, String name, {String? invite}) =>
      _authenticate(server, invite == null ? 'spaces' : 'join', {
        'name': name.trim(),
        if (invite != null) 'invite': invite.trim(),
      });
  Future<void> recover(String server, String code) =>
      _authenticate(server, 'recover', {'recovery': code.trim()});

  Future<void> _loadQueue() async {
    final sid = _sid;
    final rows = await _db.query(
      'outbox',
      where: 'session=?',
      whereArgs: [sid],
      orderBy: 'seq',
    );
    if (sid != _sid) return;
    _pending = rows
        .map(
          (e) => {
            'seq': e['seq'],
            ...jsonDecode(e['operation'] as String) as Json,
          },
        )
        .toList();
  }

  Future<void> _enqueue(
    String method,
    String path,
    Json body, {
    File? stagedFile,
    Json? fileUpload,
  }) async {
    if (token.isEmpty) throw StateError('请先配对');
    final sid = _sid;
    try {
      final batch = _db.batch();
      void queue(String method, String path, Json body) {
        batch.insert('outbox', {
          'session': sid,
          'operation': jsonEncode({
            'method': method,
            'path': path,
            'body': body,
            'created_at': DateTime.now().toUtc().toIso8601String(),
          }),
        });
      }

      if (fileUpload != null) queue('UPLOAD', 'assets', fileUpload);
      queue(method, path, body);
      await batch.commit(noResult: true);
    } catch (_) {
      if (stagedFile != null && await stagedFile.exists()) {
        await stagedFile.delete();
      }
      rethrow;
    }
    if (sid != _sid) return;
    await _loadQueue();
    if (path.startsWith('anniversaries')) unawaited(_reconcileAnniversaries());
    notifyListeners();
    unawaited(refresh());
  }

  Future<void> send(
    String text, {
    String? activityId,
    String? assetId,
    String? replyId,
    String? stickerId,
  }) async {
    final body = {
      'id': _uuid.v4(),
      'text': text,
      'utc_offset_minutes': DateTime.now().timeZoneOffset.inMinutes,
      'activity_id': ?activityId,
      'asset_id': ?assetId,
      'reply_id': ?replyId,
      'sticker_id': ?stickerId,
    };
    final draft = _chatFileDraft;
    if (draft == null || assetId != draft.metadata['id']) {
      await _enqueue('POST', 'messages', body);
      return;
    }
    final sid = _sid;
    if (sid.isEmpty) throw StateError('请先配对');
    final dir = await Directory('${_files.path}/$sid').create(recursive: true);
    final staged = File('${dir.path}/$assetId');
    try {
      await staged.writeAsBytes(draft.bytes, flush: true);
      if (sid != _sid) throw StateError('空间已断开');
    } catch (_) {
      if (await staged.exists()) await staged.delete();
      rethrow;
    }
    await _enqueue(
      'POST',
      'messages',
      body,
      stagedFile: staged,
      fileUpload: {
        ...draft.metadata,
        'kind': 'file',
        'options': {'visibility': 'shared'},
      },
    );
    if (_chatFileDraft == draft) _chatFileDraft = null;
  }

  Future<void> createSticker(String caption, String style, {String? assetId}) =>
      _enqueue('POST', 'stickers', {
        'id': _uuid.v4(),
        'caption': caption,
        'style': style,
        'asset_id': ?assetId,
      });

  Future<void> saveDrawingSticker(Uint8List png, String caption) async {
    final sid = _sid, author = me['id'] as String?, label = caption.trim();
    if (sid.isEmpty || token.isEmpty || author == null) {
      throw StateError('请先配对');
    }
    if (label.isEmpty || label.runes.length > 36) {
      throw const FormatException('表情名字请填写 1 至 36 个字');
    }
    if (png.length > 12 * 1024 * 1024 ||
        png.length < 8 ||
        !listEquals(png.sublist(0, 8), const [
          137,
          80,
          78,
          71,
          13,
          10,
          26,
          10,
        ])) {
      throw const FormatException('请选择 12 MiB 以内的 PNG 画作');
    }
    // Replaying either write after a dropped response recovers the same asset
    // and sticker, including after the app has restarted.
    final assetId = _uuid.v5(author, 'chat-drawing:${base64Encode(png)}');
    final stickerId = _uuid.v5(assetId, label);
    final base = server, secret = token;
    final upload = http.MultipartRequest('POST', Uri.parse('$base/api/assets'))
      ..followRedirects = false
      ..headers['Authorization'] = 'Bearer $secret'
      ..fields.addAll({'id': assetId, 'kind': 'photo', 'visibility': 'shared'})
      ..files.add(
        http.MultipartFile.fromBytes('file', png, filename: '接画.png'),
      );
    final response = await _client
        .send(upload)
        .timeout(const Duration(seconds: 45));
    _jsonResponse(
      await http.Response.fromStream(
        response,
      ).timeout(const Duration(seconds: 12)),
    );
    if (sid != _sid) throw StateError('账号已切换，请重新打开接画');
    await _request(base, secret, 'POST', 'stickers', {
      'id': stickerId,
      'caption': label,
      'style': 'hug',
      'asset_id': assetId,
    });
    if (sid != _sid) throw StateError('账号已切换，请重新打开接画');
    await refresh();
  }

  Future<void> setMessageReaction(String messageId, String? stickerId) =>
      _enqueue(
        stickerId == null ? 'DELETE' : 'PUT',
        'messages/$messageId/reaction',
        {'sticker_id': ?stickerId},
      );

  Future<void> setChatPlugin(ChatPlugin plugin, bool added) async {
    final sid = _sid;
    if (sid.isEmpty) throw StateError('请先配对');
    final next = Set.of(_chatPlugins);
    if (added) {
      next.add(plugin);
    } else {
      next.remove(plugin);
    }
    await _secure.write(
      key: 'memowe.chat.plugins.$sid',
      value: jsonEncode(next.map((p) => p.name).toList()),
    );
    if (sid != _sid) return;
    _chatPlugins = next;
    notifyListeners();
  }

  Future<Set<ChatPlugin>> _restorePluginListeners(String sid) async {
    // A missing or damaged optional preference must not block opening the chat.
    try {
      final value = await _secure.read(key: 'memowe.chat.foreground.$sid');
      final names = value == null ? null : jsonDecode(value);
      if (names is List) {
        return ChatPlugin.values.where((p) => names.contains(p.name)).toSet();
      }
    } on FormatException {
      return {};
    } on PlatformException {
      return {};
    }
    return {};
  }

  Future<void> setChatPluginListening(ChatPlugin plugin, bool enabled) async {
    final sid = _sid;
    if (sid.isEmpty || listensToChatPlugin(plugin) == enabled) return;
    if (enabled) {
      _foregroundChatPlugins.add(plugin);
    } else {
      _foregroundChatPlugins.remove(plugin);
    }
    notifyListeners();
    final value = jsonEncode(
      _foregroundChatPlugins.map((p) => p.name).toList(),
    );
    final write = _foregroundSave.then((_) async {
      if (sid == _sid) {
        await _secure.write(key: 'memowe.chat.foreground.$sid', value: value);
      }
    });
    _foregroundSave = write.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    await write;
  }

  /// Bind an installed plugin to its own URL namespace and the current login.
  Future<Json> Function(String, String, Json?) bindChatPlugin(String slug) {
    final sid = _sid;
    final segment = RegExp(r'^[a-z][a-z0-9-]*$');
    if (!segment.hasMatch(slug)) throw ArgumentError.value(slug);
    return (method, action, body) async {
      if (sid.isEmpty || sid != _sid) throw StateError('请重新打开聊天插件');
      if (!segment.hasMatch(action)) throw ArgumentError.value(action);
      try {
        return await _request(
          server,
          token,
          method,
          'plugins/$slug/$action',
          body,
          const Duration(seconds: 60),
        );
      } finally {
        if (sid != _sid) throw StateError('账号已切换，请重新打开聊天插件');
      }
    };
  }

  Future<void> setAgentName(String name) =>
      _direct('PUT', 'chat/agent/name', {'name': name.trim()});

  Future<void> editChatMessage(
    String id,
    String text,
    int expectedEditVersion,
  ) => _direct('PATCH', 'messages/$id', {
    'text': text,
    'expected_edit_version': expectedEditVersion,
    'utc_offset_minutes': DateTime.now().timeZoneOffset.inMinutes,
  });

  Future<void> reviewAgentTurn(String id, bool approve, int revision) =>
      _direct('POST', 'chat/agent/cards/$id/review', {
        'decision': approve ? 'approve' : 'decline',
        'revision': revision,
      });

  Future<void> retryAgentTurn(String id) =>
      _direct('POST', 'chat/agent/cards/$id/retry', {});

  Future<void> shareExhibit(String exhibitId) =>
      _enqueue('POST', 'messages', {'id': _uuid.v4(), 'exhibit_id': exhibitId});

  /// The current session's snapshot includes the full conversation and its outbox.
  List<Json> searchChatMessages(String query) {
    final text = query.trim().toLowerCase();
    if (text.isEmpty) return [];
    final words = text.split(RegExp(r'\s+')).toSet();
    final matches = <Json>[];
    for (final message in messages) {
      final body = message['text'];
      if (message['withdrawn'] == true || body is! String || body.isEmpty) {
        continue;
      }
      final normalized = body.toLowerCase();
      if (words.every(normalized.contains)) matches.add(message);
    }
    return matches..sort(newestChatFirst);
  }

  Future<List<Json>> searchMemories(String question) async {
    final sid = _sid;
    final result = await _request(
      server,
      token,
      'POST',
      'chat/memories/search',
      {'question': question},
    );
    if (_sid != sid) throw StateError('当前登录已更改');
    return _rows(result['sources']);
  }

  Future<void> shareMemorySource(Json source) {
    final key = source['key'] as String;
    if (source['kind'] == 'activity') {
      return send('', activityId: key.split('/').last);
    }
    return _enqueue('POST', 'messages', {
      'id': _uuid.v4(),
      'memory_source_key': key,
    });
  }

  Future<String> saveActivity(Json fields, {String? activityId}) async {
    if (fields['visibility'] == 'private') {
      throw StateError('秘密手记只能保存到自己的手记空间');
    }
    final id = activityId ?? fields['id'] as String? ?? _uuid.v4();
    await _enqueue(
      activityId == null ? 'POST' : 'PATCH',
      activityId == null ? 'activities' : 'activities/$id',
      {...fields, if (activityId == null) 'id': id},
    );
    return id;
  }

  String newJournalId() => _uuid.v4();

  String newMilestoneId() => _uuid.v4();

  Future<void> updateMilestone(
    String activityId,
    String action,
    String proposalId, {
    String? reason,
    Json? source,
    String? expectedStatus,
  }) => _direct('POST', 'activities/$activityId/milestone', {
    'action': action,
    'id': proposalId,
    'reason': ?reason,
    'source': ?source,
    'expected_status': ?expectedStatus,
  });

  Future<T> _privateJournalRequest<T>(
    String method,
    String path,
    Json? body,
    T Function(Json result) apply,
  ) {
    final sid = _sid, bearer = token, origin = server;
    final operation = _privateJournalQueue.then((_) async {
      void checkAccount() {
        if (bearer.isEmpty ||
            _sid != sid ||
            token != bearer ||
            origin != server) {
          throw StateError('请重新打开当前账号的手记');
        }
      }

      checkAccount();
      Json result;
      try {
        result = await _request(origin, bearer, method, path, body);
      } on ApiFailure catch (error) {
        checkAccount();
        if (error.status == 401) {
          _privateJournals = [];
          notifyListeners();
        }
        rethrow;
      }
      checkAccount();
      final value = apply(result);
      notifyListeners();
      return value;
    });
    // Serve reads and writes in order, so a late list cannot undo a save or
    // deletion. A failed operation does not block retries.
    _privateJournalQueue = operation.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return operation;
  }

  Future<void> refreshPrivateJournals() {
    if (token.isEmpty) return Future.value();
    return _privateJournalRequest<void>('GET', 'private-journals', null, (
      result,
    ) {
      if (result['entries'] is! List) throw const ApiFailure(502, '未能读取秘密手记');
      _privateJournals = _rows(result['entries']);
    });
  }

  Future<String> saveJournalEntry(
    Json fields, {
    required bool isPrivate,
    String? entryId,
  }) async {
    if (!isPrivate) {
      return saveActivity({
        'visibility': 'shared',
        ...fields,
        'status': 'journal',
      }, activityId: entryId);
    }
    final id = entryId ?? fields['id'] as String? ?? newJournalId();
    return _privateJournalRequest<String>(
      entryId == null ? 'POST' : 'PATCH',
      entryId == null ? 'private-journals' : 'private-journals/$id',
      {
        if (entryId == null) 'id': id,
        for (final key in [
          'title',
          'body',
          'date',
          'places',
          'people',
          'revision',
        ])
          if (fields.containsKey(key)) key: fields[key],
      },
      (row) {
        if (row['id'] != id || row['visibility'] != 'private') {
          throw const ApiFailure(502, '服务器未确认保存秘密手记');
        }
        _privateJournals = [
          row,
          ..._privateJournals.where((entry) => entry['id'] != id),
        ];
        return id;
      },
    );
  }

  Future<void> deletePrivateJournal(String id) =>
      _privateJournalRequest<void>('DELETE', 'private-journals/$id', null, (_) {
        _privateJournals.removeWhere((entry) => entry['id'] == id);
      });

  Future<void> contribute(String activityId, String text, {String? assetId}) =>
      _enqueue('POST', 'activities/$activityId/contributions', {
        'id': _uuid.v4(),
        'text': text,
        'asset_id': ?assetId,
      });

  Future<void> refresh() {
    if (token.isEmpty) return Future.value();
    _again = true;
    return _syncing ??= _sync().whenComplete(() {
      _syncing = null;
    });
  }

  Future<void> _sync() async {
    final sid = _sid, base = server, secret = token;
    busy = true;
    notifyListeners();
    try {
      while (_again && _sid == sid) {
        _again = false;
        String? rejected;
        final applied = <int>[];
        final files = <String>[];
        for (final op in List<Json>.from(_pending)) {
          if (_sid != sid) return;
          final b = op['body'] as Json;
          // Container paths can change when iOS updates the app.
          final uploadPath = op['path'] == 'assets' && b['kind'] == 'file'
              ? '${_files.path}/$sid/${b['id']}'
              : b['file'] as String?;
          try {
            if (op['method'] == 'UPLOAD') {
              final model = op['path'] == 'messages';
              if (uploadPath == null || !await File(uploadPath).exists()) {
                throw const ApiFailure(410, '待发附件已丢失，请重新选择文件。');
              }
              final req = http.MultipartRequest(
                'POST',
                Uri.parse('$base/api/${op['path']}'),
              )..followRedirects = false;
              req.headers['Authorization'] = 'Bearer $secret';
              req.fields.addAll({
                'id': b['id'],
                if (model) ...{
                  'text': b['text'],
                  'utc_offset_minutes': b['utc_offset_minutes'].toString(),
                  if (b['reply_id'] != null) 'reply_id': b['reply_id'],
                } else ...{
                  'kind': b['kind'],
                  ...Map<String, String>.from(b['options'] ?? {}),
                },
              });
              req.files.add(
                await http.MultipartFile.fromPath(
                  'file',
                  uploadPath,
                  filename: b['name'],
                ),
              );
              if (b['share_file'] != null) {
                req.files.add(
                  await http.MultipartFile.fromPath(
                    'share_file',
                    b['share_file'],
                    filename: b['share_name'],
                  ),
                );
              }
              _jsonResponse(
                await http.Response.fromStream(
                  await _client.send(req).timeout(const Duration(seconds: 45)),
                ),
              );
            } else {
              await _request(base, secret, op['method'], op['path'], b);
            }
          } on ApiFailure catch (e) {
            if (e.status == 401 || e.status >= 500 || e.status == 429) rethrow;
            rejected = e.message;
          }
          applied.add(op['seq'] as int);
          if (op['method'] == 'UPLOAD') {
            if (uploadPath != null) files.add(uploadPath);
            if (b['share_file'] != null) files.add(b['share_file']);
          }
        }
        final version =
            _saved['wallet']?['balances'] is Map &&
                _saved['venues'] is Map &&
                _saved['pairroom'] is Map
            ? _saved['version']?.toString()
            : null;
        final changed = await _request(
          base,
          secret,
          'GET',
          version == null
              ? 'state'
              : 'state?since=${Uri.encodeQueryComponent(version)}',
        );
        if (changed['unchanged'] == true && applied.isEmpty && _sid == sid) {
          error = '';
          continue;
        }
        final snapshot = changed['unchanged'] == true ? _saved : changed;
        if (sid != _sid) return;
        await _db.transaction((t) async {
          await t.insert('cache', {
            'session': sid,
            'snapshot': jsonEncode(snapshot),
          }, conflictAlgorithm: ConflictAlgorithm.replace);
          for (final seq in applied) {
            await t.delete(
              'outbox',
              where: 'seq=? AND session=?',
              whereArgs: [seq, sid],
            );
          }
        });
        if (_sid != sid) return;
        _saved = snapshot;
        _syncLandmarkCache();
        await _loadQueue();
        unawaited(_reconcileAnniversaries());
        for (final name in files) {
          final f = File(name);
          if (await f.exists()) await f.delete();
        }
        error = rejected ?? '';
      }
    } on ApiFailure catch (e) {
      if (_sid == sid) {
        if (e.status == 401) {
          await logout();
          error = '这个身份已失效，请重新连接。';
        } else {
          error = e.message;
        }
      }
    } catch (_) {
      if (sid == _sid) error = '暂时连不上服务器，已保存的内容仍可查看，待发内容将在重连后同步。';
    } finally {
      busy = false;
      _scheduleAgentRefresh();
      notifyListeners();
    }
  }

  Future<String?> pickAsset(
    String kind, {
    required BuildContext context,
  }) async {
    if (token.isEmpty) throw StateError('请先配对');
    final sid = _sid;
    if (kind == 'file') {
      final picks = await FilePicker.pickFiles(type: FileType.any);
      if (picks.isEmpty || sid != _sid || !context.mounted) return null;
      final picked = picks.single;
      const limit = 12 * 1024 * 1024;
      final declared = await picked.length();
      if (declared != null && declared > limit) {
        throw const FormatException('文件不能超过 12 MiB');
      }
      final data = BytesBuilder(copy: false);
      await for (final part in picked.readAsByteStream()) {
        if (sid != _sid || !context.mounted) return null;
        if (part.length + data.length > limit) {
          throw const FormatException('文件不能超过 12 MiB');
        }
        data.add(part);
      }
      if (sid != _sid || !context.mounted) return null;
      if (data.isEmpty) throw const FormatException('请选择非空文件');
      final id = _uuid.v4();
      _chatFileDraft = (
        metadata: _fileMetadata({
          'id': id,
          'name': _chatFileName(picked.name),
          'size': data.length,
        }),
        bytes: data.takeBytes(),
      );
      return id;
    }
    final sourceKind = kind == 'receipt' ? 'ticket' : kind;
    List<PlatformFile> selected;
    try {
      selected = await FilePicker.pickFiles(
        type: sourceKind == 'photo' ? FileType.image : FileType.custom,
        allowedExtensions: sourceKind == 'photo'
            ? null
            : ['jpg', 'jpeg', 'png', 'webp', 'pdf'],
      );
    } on PlatformException catch (error) {
      if (sourceKind == 'photo' ||
          !Platform.isAndroid ||
          error.code != 'explorer_not_found') {
        rethrow;
      }
      // Some Android images provide a photo picker without a documents app.
      selected = await FilePicker.pickFiles(type: FileType.image);
    }
    if (selected.isEmpty || sid != _sid || !context.mounted) return null;
    final picked = selected.single;
    if (picked.path == null) throw const FormatException('无法读取所选文件');
    final original = File(picked.path!);
    if (await original.length() > 12 * 1024 * 1024) {
      throw const FormatException('请选择小于 12 MB 的文件');
    }
    if (!context.mounted) return null;
    final prepared = await prepareAsset(
      context,
      original.path,
      picked.name,
      sourceKind,
    );
    if (prepared == null || sid != _sid) return null;
    final id = _uuid.v4();
    final dir = await Directory('${_files.path}/$sid').create(recursive: true);
    final rendered = prepared.materializedPath;
    final twoFiles = rendered != null && prepared.keepOriginal;
    final mainFile = rendered != null && !twoFiles ? File(rendered) : original;
    final copy = await mainFile.copy('${dir.path}/$id');
    String? sharePath;
    if (twoFiles) {
      sharePath = (await File(rendered).copy('${dir.path}/$id.share')).path;
    }
    if (rendered != null &&
        rendered != original.path &&
        await File(rendered).exists()) {
      await File(rendered).delete();
    }
    if (sid != _sid) {
      if (await copy.exists()) await copy.delete();
      if (sharePath != null && await File(sharePath).exists()) {
        await File(sharePath).delete();
      }
      return null;
    }
    await _enqueue('UPLOAD', 'assets', {
      'id': id,
      'file': copy.path,
      'kind': sourceKind,
      'name': rendered != null && !twoFiles
          ? prepared.uploadName ?? picked.name
          : picked.name,
      'options': prepared.fields,
      if (twoFiles) 'share_file': sharePath,
      if (twoFiles) 'share_name': prepared.uploadName,
    });
    return prepared.visibility == 'private' ? null : id;
  }

  Future<List<Json>> listAssets() async {
    final results = <Json>[];
    final sid = _sid;
    String? cursor;
    do {
      final page = await _request(
        server,
        token,
        'GET',
        'assets${cursor == null ? '' : '?cursor=${Uri.encodeComponent(cursor)}'}',
      );
      if (_sid != sid) return [];
      results.addAll(_rows(page['assets']));
      cursor = page['next_cursor'] as String?;
    } while (cursor != null);
    return results;
  }

  Future<void> retractAsset(String id) => _direct('DELETE', 'assets/$id');
  Future<void> retractContribution(String activityId, String id) =>
      _direct('DELETE', 'activities/$activityId/contributions/$id');
  Future<void> requestExport() => _direct('POST', 'export/requests', {});
  Future<void> approveExport(String id) =>
      _direct('POST', 'export/requests/$id/approve', {});
  void _refreshCloudRegistration() {
    if (cloudNotificationBusy || (!_cloud.enabled && !_cloud.cleanupPending)) {
      return;
    }
    final now = DateTime.now();
    final interval = _cloud.cleanupPending || !_cloud.confirmed
        ? const Duration(minutes: 1)
        : const Duration(hours: 6);
    if (_lastCloudCheck != null &&
        now.difference(_lastCloudCheck!) < interval) {
      return;
    }
    _lastCloudCheck = now;
    unawaited(_setCloud(null).catchError((Object _) {}));
  }

  Future<void> setCloudNotifications(bool enabled) => _setCloud(enabled);

  Future<void> _setCloud(bool? choice) async {
    if (cloudNotificationBusy) return;
    final owner = _sid;
    cloudNotificationBusy = true;
    if (choice != null) notifyListeners();
    try {
      if (choice == false) {
        await _cloud.disable();
      } else if (owner.isEmpty) {
        await _cloud.retryCleanup();
      } else {
        await _cloud.sync(owner, server, token, optIn: choice == true);
      }
      if (owner == _sid) cloudNotificationError = null;
    } catch (e) {
      if (owner == _sid) {
        cloudNotificationError = e is PlatformException
            ? (e.message ?? '请检查系统通知权限')
            : e is ApiFailure
            ? e.message
            : '暂时无法确认推送登记，请检查网络后重试';
      }
      if (choice != null) throw StateError(cloudNotificationError ?? '当前登录已更改');
    } finally {
      cloudNotificationBusy = false;
      notifyListeners();
    }
  }

  Future<void> exportData({String? requestId}) async {
    final sid = _sid;
    final uri = Uri.parse('$server/api/export').replace(
      queryParameters: {
        'scope': requestId == null ? 'personal' : 'shared',
        'request_id': ?requestId,
      },
    );
    final req = http.Request('GET', uri)
      ..followRedirects = false
      ..headers.addAll(authHeaders);
    await _shareZip(req, sid, requestId == null ? 'personal' : 'shared');
  }

  Future<void> exportByRecovery(String address, String recoveryCode) async {
    final req =
        http.Request(
            'POST',
            Uri.parse('${_origin(address)}/api/export/personal-recovery'),
          )
          ..followRedirects = false
          ..headers['Content-Type'] = 'application/json'
          ..body = jsonEncode({'recovery': recoveryCode.trim()});
    await _shareZip(req, _sid, 'personal');
  }

  Future<void> _shareZip(http.Request req, String sid, String scope) async {
    final response = await _client
        .send(req)
        .timeout(const Duration(seconds: 40));
    if (response.statusCode != 200) {
      _jsonResponse(await http.Response.fromStream(response));
      return;
    }
    if (_sid != sid) {
      await response.stream.drain<void>();
      return;
    }
    final dir = await Directory(
      '${(await getTemporaryDirectory()).path}/memowe/$sid',
    ).create(recursive: true);
    final file = File('${dir.path}/Memowe-$scope-${_uuid.v4()}.zip');
    try {
      await response.stream.pipe(file.openWrite());
      if (_sid != sid) return;
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(file.path, mimeType: 'application/zip')],
          subject: 'Memowe 收藏',
          sharePositionOrigin: const Rect.fromLTWH(20, 20, 1, 1),
        ),
      );
    } finally {
      if (await file.exists()) await file.delete();
    }
  }

  static String _chatFileName(String raw, {bool forDisk = false}) {
    final leaf = raw.split(RegExp(r'[/\\]')).last;
    final clean = leaf
        .replaceAll(
          RegExp(r'[\x00-\x1f\x7f-\x9f<>:"|?*\u202a-\u202e\u2066-\u2069]'),
          '',
        )
        .replaceAll(RegExp(r'^[\s.]+|[\s.]+$'), '');
    if (clean.isEmpty) return '文件';
    if (clean.runes.length <= 160 &&
        (!forDisk || utf8.encode(clean).length <= 255)) {
      return clean;
    }
    final dot = clean.lastIndexOf('.');
    final suffix = dot > 0
        ? String.fromCharCodes(clean.substring(dot).runes.take(20))
        : '';
    final stem = dot > 0 ? clean.substring(0, dot) : clean;
    final kept = <int>[];
    final maxCount = 160 - suffix.runes.length;
    var remainingBytes = 255 - utf8.encode(suffix).length;
    for (final rune in stem.runes) {
      final bytes = utf8.encode(String.fromCharCode(rune)).length;
      if (kept.length >= maxCount || (forDisk && bytes > remainingBytes)) break;
      kept.add(rune);
      remainingBytes -= bytes;
    }
    return String.fromCharCodes(kept) + suffix;
  }

  static Json _fileMetadata(Json source) => {
    'id': source['id'],
    'name': source['name'],
    'size': source['size'],
    'mime_type': 'application/octet-stream',
  };

  Future<void> discardChatFile(String id) async {
    if (_chatFileDraft?.metadata['id'] == id) _chatFileDraft = null;
  }

  Json? chatFile(String id) {
    final draft = _chatFileDraft;
    if (draft != null && draft.metadata['id'] == id) return draft.metadata;
    for (final op in _pending) {
      final body = op['body'];
      if (op['path'] == 'assets' &&
          body['kind'] == 'file' &&
          body['id'] == id) {
        return _fileMetadata(body as Json);
      }
    }
    for (final m in (_saved['messages'] as List? ?? const [])) {
      if (m['withdrawn'] != true && m['asset_id'] == id && m['file'] is Map) {
        return Map<String, dynamic>.from(m['file']);
      }
    }
    return null;
  }

  Future<({String name, Uint8List bytes})> _chatFileContents(
    String id,
    Json? metadata,
  ) async {
    final sid = _sid;
    final info = metadata ?? chatFile(id);
    if (sid.isEmpty ||
        !RegExp(r'^[0-9a-fA-F-]{36}$').hasMatch(id) ||
        info?['id'] != id) {
      throw const FormatException('文件已无法查看');
    }
    final name = _chatFileName(info!['name'] as String? ?? '', forDisk: true);
    final draft = _chatFileDraft;
    if (draft != null && draft.metadata['id'] == id) {
      return (name: name, bytes: draft.bytes);
    }
    final pending = File('${_files.path}/$sid/$id');
    Uint8List? bytes;
    if (_pending.any(
      (op) =>
          op['path'] == 'assets' &&
          op['body']['kind'] == 'file' &&
          op['body']['id'] == id,
    )) {
      try {
        bytes = await pending.readAsBytes();
      } on PathNotFoundException {
        // Sync may have retired the staged local copy while the card was opening.
      }
    }
    if (_sid != sid) throw StateError('空间已断开');
    bytes ??= await _readMedia('assets/$id');
    if (_sid != sid || bytes.length != info['size']) {
      throw StateError('文件下载不完整');
    }
    return (name: name, bytes: bytes);
  }

  Future<void> saveChatFile(String id, {Json? metadata}) async {
    final content = await _chatFileContents(id, metadata);
    await FilePicker.saveFile(
      fileName: content.name,
      bytes: content.bytes,
      dialogTitle: '保存文件',
    );
  }

  Future<void> openChatFile(String id, {Json? metadata}) async {
    final sid = _sid;
    final content = await _chatFileContents(id, metadata);
    final temp = await getTemporaryDirectory();
    final dir = await Directory(
      '${temp.path}/memowe/$sid/${_uuid.v4()}',
    ).create(recursive: true);
    try {
      final file = await File(
        '${dir.path}/${content.name}',
      ).writeAsBytes(content.bytes);
      if (_sid != sid) return;
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(file.path)],
          sharePositionOrigin: const Rect.fromLTWH(20, 20, 1, 1),
        ),
      );
    } finally {
      if (await dir.exists()) await dir.delete(recursive: true);
    }
  }

  Future<void> openAsset(
    String id, {
    required BuildContext context,
    bool privateOriginal = false,
  }) async {
    final chatMetadata = chatFile(id);
    if (chatMetadata != null) return openChatFile(id, metadata: chatMetadata);
    final sid = _sid;
    if (sid.isEmpty || !RegExp(r'^[0-9a-fA-F-]{36}$').hasMatch(id)) {
      throw const FormatException('文件不存在');
    }
    final req = http.Request('GET', assetUrl(id))
      ..followRedirects = false
      ..headers.addAll(authHeaders);
    final res = await http.Response.fromStream(
      await _client.send(req).timeout(const Duration(seconds: 20)),
    );
    if (sid != _sid) return;
    if (res.statusCode != 200) throw ApiFailure(res.statusCode, '附件尚未同步或已撤回');
    final mime = res.headers['content-type']?.split(';').first;
    const types = {
      'application/pdf': 'pdf',
      'image/jpeg': 'jpg',
      'image/png': 'png',
      'image/webp': 'webp',
    };
    if (!types.containsKey(mime)) throw const FormatException('不支持这个附件格式');
    final dir = await Directory(
      '${(await getTemporaryDirectory()).path}/memowe/$sid',
    ).create(recursive: true);
    final file = File('${dir.path}/$id.${types[mime]}');
    await file.writeAsBytes(res.bodyBytes);
    if (_sid != sid) {
      if (await file.exists()) await file.delete();
      return;
    }
    if (!context.mounted) return;
    try {
      await viewAsset(context, file, mime!, privateOriginal: privateOriginal);
    } finally {
      if (await file.exists()) await file.delete();
    }
  }

  String get contentVersion => _saved['version']?.toString() ?? '';
  String newPlaceOperationId() => _uuid.v4();

  Future<void> inviteToPlace(String locationId, String operationId) async {
    final session = _sid;
    await _request(server, token, 'POST', 'messages', {
      'id': operationId,
      'place_invite_id': locationId,
    });
    if (_sid == session) unawaited(refresh());
  }

  Future<List<Json>> placeVoiceNotes(String locationId) async {
    final session = _sid;
    final result = await _request(
      server,
      token,
      'GET',
      'planet/locations/$locationId/notes',
    );
    return _sid == session ? _rows(result['notes']) : [];
  }

  Future<Uint8List?> choosePlacePhoto() async {
    final picks = await FilePicker.pickFiles(
      type: FileType.image,
      darwinOptions: const DarwinOptions(
        assetRepresentationMode: DarwinAssetRepresentationMode.compatible,
      ),
    );
    final path = picks.firstOrNull?.path;
    if (path == null) return null;
    final file = File(path);
    if (await file.length() > 12 * 1024 * 1024) {
      throw const FormatException('图片上限为 12 MiB');
    }
    return file.readAsBytes();
  }

  Future<void> postPlaceVoice(
    String locationId,
    Json fields,
    Uint8List audio,
  ) => postPlaceNote(locationId, fields, 'audio', media: audio);

  Future<void> postPlaceNote(
    String locationId,
    Json fields,
    String kind, {
    String text = '',
    Uint8List? media,
  }) async {
    final session = _sid;
    final path = 'planet/locations/$locationId/notes';
    final data = {...fields, 'kind': kind, if (text.isNotEmpty) 'text': text};
    if (kind == 'text') {
      await _direct('POST', path, data);
      return;
    }
    if (media == null) throw const FormatException('请选择留言附件');
    final isAudio = kind == 'audio';
    final request =
        http.MultipartRequest('POST', Uri.parse('$server/api/$path'))
          ..followRedirects = false
          ..headers.addAll(authHeaders)
          ..fields.addAll({
            for (final e in data.entries)
              if (e.value != null) e.key: e.value.toString(),
          })
          ..files.add(
            http.MultipartFile.fromBytes(
              'file',
              media,
              filename: isAudio ? 'voice.m4a' : 'photo',
              contentType: isAudio
                  ? http.MediaType('audio', 'mp4')
                  : http.MediaType('application', 'octet-stream'),
            ),
          );
    final response = await http.Response.fromStream(
      await _client.send(request).timeout(const Duration(seconds: 35)),
    ).timeout(const Duration(seconds: 12));
    _jsonResponse(response);
    if (_sid == session) unawaited(refresh());
  }

  Future<Uint8List> readPlaceVoice(String locationId, String noteId) =>
      readPlaceMedia(locationId, noteId, photo: false);

  Future<Uint8List> readPlaceMedia(
    String locationId,
    String noteId, {
    required bool photo,
  }) async {
    final session = _sid;
    final request =
        http.Request(
            'GET',
            Uri.parse(
              '$server/api/planet/locations/$locationId/notes/$noteId/media',
            ),
          )
          ..headers.addAll(authHeaders)
          ..followRedirects = false;
    final response = await _client
        .send(request)
        .timeout(const Duration(seconds: 12));
    if (response.statusCode != 200) {
      _jsonResponse(
        await http.Response.fromStream(
          response,
        ).timeout(const Duration(seconds: 12)),
      );
      throw const FormatException('这份留言附件暂时无法打开');
    }
    final bytes = BytesBuilder(copy: false);
    await for (final part in response.stream.timeout(
      const Duration(seconds: 20),
    )) {
      if (_sid != session ||
          bytes.length + part.length > (photo ? 12 : 4) * 1024 * 1024) {
        throw const FormatException('留言附件读取已中止');
      }
      bytes.add(part);
    }
    if (_sid != session) throw const FormatException('已退出当前空间');
    return bytes.takeBytes();
  }

  Future<void> removePlaceVoice(String locationId, String noteId) =>
      _direct('DELETE', 'planet/locations/$locationId/notes/$noteId');

  Future<void> _direct(String method, String path, [Json? body]) async {
    final sid = _sid;
    try {
      await _request(server, token, method, path, body);
    } on ApiFailure catch (error) {
      if (sid == _sid && (error.status == 409 || error.status == 404)) {
        await refresh();
      }
      rethrow;
    }
    if (sid == _sid) await refresh();
  }

  List<Json> _venueRows(String key) => _rows(_saved['venues']?[key]);
  List<Json> get venueExhibits => _venueRows('exhibits');
  List<Json> get shopListings => _venueRows('listings');
  List<Json> get shopInventory => _venueRows('inventory');
  List<Json> get hallTasks => _venueRows('tasks');
  List<Json> get feelingChanges => _venueRows('feelings');
  String newVenueOperationId() => _uuid.v4();
  List<Json> get pairCards => _rows(_saved['pairroom']?['cards']);

  Future<Json> _memoryCardRequest(String path, Json fields) async {
    final sid = _sid;
    final result = await _request(
      server,
      token,
      'POST',
      'chat/memory-cards$path',
      fields,
    );
    if (sid != _sid) throw StateError('当前登录已更改');
    await refresh();
    if (sid != _sid) throw StateError('当前登录已更改');
    return result;
  }

  Future<String> createMemoryCard(
    String id,
    String prompt,
    String date, {
    String? activityId,
  }) async {
    final result = await _memoryCardRequest('', {
      'id': id,
      'prompt': prompt,
      'date': date,
      'activity_id': ?activityId,
    });
    return result['id'] as String;
  }

  Future<void> answerMemoryCard(String id, String text) =>
      _direct('POST', 'chat/memory-cards/$id/answer', {'text': text});

  Future<void> withdrawMemoryCardAnswer(String id) =>
      _direct('DELETE', 'chat/memory-cards/$id/answer');

  Future<String> collectMemoryCard(String id, String title) async =>
      (await _memoryCardRequest('/$id/collect', {'title': title}))['id']
          as String;

  Future<void> teaAction(String id, String action, [Json? fields]) =>
      _direct('POST', 'pairroom/$id/$action', fields ?? {});

  Future<void> _venueRequest(String method, String path, [Json? body]) =>
      _direct(method, 'venues/$path', body);

  Future<void> listShopItem(Json fields) =>
      _venueRequest('POST', 'listings', fields);
  Future<void> withdrawShopListing(String id) =>
      _venueRequest('DELETE', 'listings/$id');
  Future<void> buyShopItem(String listingId, String purchaseId) =>
      _venueRequest('POST', 'listings/$listingId/buy', {'id': purchaseId});
  Future<void> useShopItem(String purchaseId) =>
      _venueRequest('POST', 'items/$purchaseId/use', {});
  Future<void> postHallTask(Json fields) =>
      _venueRequest('POST', 'tasks', fields);
  Future<void> acceptHallTask(String id) =>
      _venueRequest('POST', 'tasks/$id/accept', {});
  Future<void> completeHallTask(String id) =>
      _venueRequest('POST', 'tasks/$id/complete', {});
  Future<void> withdrawHallTask(String id) =>
      _venueRequest('DELETE', 'tasks/$id');
  Future<void> lowerFeelings(String id, int amount, String reason) =>
      _venueRequest('POST', 'feelings', {
        'id': id,
        'amount': amount,
        'reason': reason,
      });
  Future<void> withdrawExhibit(String id) =>
      _venueRequest('DELETE', 'exhibits/$id');
  Future<Uint8List> readExhibitModel(String id) =>
      _readMedia('venues/exhibits/$id/model');

  Future<PickedVenueModel?> pickGlbFile() async {
    final sid = _sid;
    final picks = await FilePicker.pickFiles(type: FileType.any);
    if (picks.isEmpty || sid != _sid) return null;
    final pick = picks.single, path = pick.path;
    if (path == null ||
        !pick.name.toLowerCase().endsWith('.glb') ||
        await File(path).length() > 12 * 1024 * 1024) {
      throw const FormatException('请选择 12 MiB 以内的自包含 GLB 模型');
    }
    return (name: pick.name, path: path);
  }

  Future<void> putExhibit(Json fields, PickedVenueModel? model) async {
    if (model == null) {
      await _venueRequest('POST', 'exhibits', fields);
      return;
    }
    final sid = _sid;
    final request =
        http.MultipartRequest('POST', Uri.parse('$server/api/venues/exhibits'))
          ..followRedirects = false
          ..headers.addAll(authHeaders)
          ..fields.addAll(
            fields.map((key, value) => MapEntry(key, value.toString())),
          );
    request.files.add(
      await http.MultipartFile.fromPath(
        'file',
        model.path,
        filename: model.name,
      ),
    );
    if (sid != _sid) throw StateError('空间已断开');
    final response = await http.Response.fromStream(
      await _client.send(request).timeout(const Duration(seconds: 60)),
    ).timeout(const Duration(seconds: 30));
    if (sid != _sid) throw StateError('空间已断开');
    _jsonResponse(response);
    await refresh();
  }

  List<Json> get mapLocations => _rows(_saved['planet']?['locations']);
  List<Json> get npcEntities => _rows(_saved['npc_entities']);
  List<Json> get npcRelations => _rows(_saved['npc_relations']);
  Future<Uint8List> readNpcMedia(String id) => _readMedia('chat/npc-media/$id');

  List<Json> notesFor(String npcId) {
    final notes = {
      for (final n in _rows(_saved['npc_notes']))
        if (n['npc_id'] == npcId) n['author_id']: n,
    };
    for (final op in _pending.where((o) => o['path'] == 'npcs/$npcId/note')) {
      if (op['method'] == 'DELETE') {
        notes.remove(me['id']);
      } else {
        notes[me['id']] = {
          'author_id': me['id'],
          'npc_id': npcId,
          'text': op['body']['text'],
        };
      }
    }
    return notes.values.toList();
  }

  Future<void> writeNpcNote(String id, String text) => _enqueue(
    text.isEmpty ? 'DELETE' : 'PUT',
    'npcs/$id/note',
    text.isEmpty ? {} : {'text': text},
  );

  Future<void> bindMapPlace(String activityId, String place, Json? pin) =>
      _enqueue(
        pin == null ? 'DELETE' : 'PUT',
        'activities/$activityId/location',
        {'place': place, ...?pin},
      );

  void _syncLandmarkCache() {
    final sid = _sid;
    if (sid.isEmpty) return;
    Future<Directory> directory(String folder) async {
      final tmp = await getTemporaryDirectory();
      return Directory('${tmp.path}/memowe/$sid/$folder');
    }

    final cache = _landmarkCache ??= LandmarkModelCache(
      () => directory('landmarks'),
    );
    final previews = _miniaturePreviewCache ??= LandmarkModelCache(
      () => directory('miniature_previews'),
      suffix: '.png',
    );
    final visible = mapLocations.where((p) => p['unlocked'] == true);
    unawaited(
      cache.retain({
        for (final place in visible)
          for (final slot in ['model', 'miniature'])
            if (place[slot]?['sha256'] case final String digest) digest,
      }),
    );
    unawaited(
      previews.retain({
        for (final place in visible)
          if (place['miniature']?['preview_sha256'] case final String digest)
            digest,
      }),
    );
  }

  Json? _visibleLandmarkModel(String id, String slot) {
    for (final place in mapLocations) {
      if (place['id'] == id && place['unlocked'] == true) {
        return place[slot] as Json?;
      }
    }
    return null;
  }

  Future<Uint8List> readPlaceModel(String id) => _readPlaceAsset(id, 'model');
  Future<Uint8List> readPlaceMiniature(String id) =>
      _readPlaceAsset(id, 'miniature');
  Future<Uint8List> readPlaceMiniaturePreview(String id) {
    final model = _visibleLandmarkModel(id, 'miniature');
    final key = '$_sid/$id/${model?['version']}/${model?['sha256']}';
    return _previewReads.putIfAbsent(
      key,
      () => _readPlaceAsset(id, 'miniature', preview: true).whenComplete(() {
        _previewReads.remove(key);
      }),
    );
  }

  Future<Uint8List> _readPlaceAsset(
    String id,
    String slot, {
    bool preview = false,
  }) async {
    final sid = _sid, model = _visibleLandmarkModel(id, slot);
    if (sid.isEmpty || model == null) {
      throw const ApiFailure(404, '这个地标模型已移除或尚未解锁。');
    }
    final digest = model[preview ? 'preview_sha256' : 'sha256'];
    final size = model[preview ? 'preview_size' : 'size'];
    final base = 'planet/locations/$id/$slot';
    final path = preview ? '$base/preview?sha256=${model['sha256']}' : base;
    final cache = preview ? _miniaturePreviewCache : _landmarkCache;
    try {
      final Uint8List bytes;
      if (cache != null &&
          digest is String &&
          LandmarkModelCache.validDigest(digest) &&
          size is int &&
          size > 0 &&
          size <= 12 * 1024 * 1024) {
        bytes = await cache.read(digest, size, () => _readMedia(path));
      } else {
        // Legacy models expose the preview checksum after the first render.
        final downloaded = await _readMedia(
          path,
          wait: preview
              ? const Duration(seconds: 60)
              : const Duration(seconds: 20),
        );
        if (preview && cache != null && sid == _sid) {
          await refresh();
          final current = _visibleLandmarkModel(id, slot);
          final sha = current?['preview_sha256'],
              len = current?['preview_size'];
          if (current?['sha256'] == model['sha256'] &&
              sha is String &&
              len is int) {
            bytes = await cache.read(sha, len, () async => downloaded);
          } else {
            bytes = downloaded;
          }
        } else {
          bytes = downloaded;
        }
      }
      final current = _visibleLandmarkModel(id, slot);
      if (sid != _sid ||
          current == null ||
          current['version'] != model['version'] ||
          current['sha256'] != model['sha256']) {
        throw StateError('地标已更新或无法访问，请重新进入。');
      }
      return bytes;
    } on FormatException {
      if (sid == _sid) unawaited(refresh());
      rethrow;
    }
  }

  Future<Uint8List> _readMedia(
    String path, {
    Duration wait = const Duration(seconds: 20),
  }) async {
    final sid = _sid;
    final req = http.Request('GET', Uri.parse('$server/api/$path'))
      ..followRedirects = false
      ..headers.addAll(authHeaders);
    final response = await _client.send(req).timeout(wait);
    if (response.statusCode != 200) {
      throw ApiFailure(response.statusCode, '附件暂时无法读取');
    }
    final bytes = BytesBuilder(copy: false);
    await for (final part in response.stream.timeout(
      const Duration(seconds: 25),
    )) {
      if (_sid != sid || bytes.length + part.length > 12 * 1024 * 1024) {
        throw StateError('附件下载已中止');
      }
      bytes.add(part);
    }
    if (_sid != sid) throw StateError('空间已断开');
    return bytes.takeBytes();
  }

  Future<bool> importPlaceModel(String id, int version) =>
      _importPlaceAsset(id, version, 'model');
  Future<bool> importPlaceMiniature(String id, int version) =>
      _importPlaceAsset(id, version, 'miniature');

  Future<bool> _importPlaceAsset(String id, int version, String slot) async {
    final sid = _sid;
    final picked = await pickGlbFile();
    if (picked == null || _sid != sid) return false;
    final req =
        http.MultipartRequest(
            'POST',
            Uri.parse('$server/api/planet/locations/$id/$slot'),
          )
          ..followRedirects = false
          ..headers.addAll(authHeaders)
          ..fields['expected_version'] = version.toString();
    req.files.add(
      await http.MultipartFile.fromPath(
        'file',
        picked.path,
        filename: picked.name,
      ),
    );
    if (_sid != sid) return false;
    final res = await http.Response.fromStream(
      await _client.send(req).timeout(const Duration(seconds: 60)),
    );
    if (_sid != sid) return false;
    if (res.statusCode == 409) await refresh();
    _jsonResponse(res);
    await refresh();
    return true;
  }

  Future<void> removePlaceModel(String id, int version) => _direct(
    'DELETE',
    'planet/locations/$id/model',
    {'expected_version': version},
  );

  Future<void> removePlaceMiniature(String id, int version) => _direct(
    'DELETE',
    'planet/locations/$id/miniature',
    {'expected_version': version},
  );

  Future<void> saveAnniversary(
    String title,
    String date,
    bool annual, {
    String? id,
  }) => _enqueue(
    id == null ? 'POST' : 'PATCH',
    id == null ? 'anniversaries' : 'anniversaries/$id',
    {
      'id': id ?? _uuid.v4(),
      'title': title.trim(),
      'date': date,
      'annual': annual,
    },
  );

  Future<void> removeAnniversary(String id) =>
      _enqueue('DELETE', 'anniversaries/$id', {});

  Future<void> _restoreAnniversaryReminders() async {
    try {
      await _reminders.restore(_sid);
      anniversaryReminderError = null;
    } on MissingPluginException {
      // Dates remain available on hosts without the mobile notification plugin.
    } on PlatformException catch (e) {
      anniversaryReminderError = e.message;
    }
  }

  Future<void> _reconcileAnniversaries({bool force = false}) async {
    if (!_reminders.enabled || _sid.isEmpty) return;
    final owner = _sid;
    String? problem;
    try {
      await _reminders.apply(owner, anniversaries, force: force);
    } on PlatformException catch (e) {
      problem = e.message ?? '请在系统设置中检查通知权限';
    } on MissingPluginException {
      problem = '当前设备未提供本地提醒';
    }
    if (_sid == owner && anniversaryReminderError != problem) {
      anniversaryReminderError = problem;
      notifyListeners();
    }
  }

  Future<void> setAnniversaryReminders(bool enabled) async {
    if (_sid.isEmpty) throw StateError('请先连接你们的空间');
    try {
      if (enabled) {
        await _reminders.apply(_sid, anniversaries, requestPermission: true);
      } else {
        await _reminders.disable();
      }
      anniversaryReminderError = null;
    } on PlatformException catch (e) {
      anniversaryReminderError = e.message ?? '请检查系统的通知权限';
      throw StateError(anniversaryReminderError!);
    } on MissingPluginException {
      anniversaryReminderError = '当前设备未提供本地提醒';
      throw StateError(anniversaryReminderError!);
    } finally {
      notifyListeners();
    }
  }

  Future<void> redeem(String item) =>
      _enqueue('POST', 'wallet/redeem', {'id': _uuid.v4(), 'item': item});
  Future<void> retractMessage(String id) => _direct('DELETE', 'messages/$id');
  Future<void> retractActivity(String id) =>
      _direct('DELETE', 'activities/$id');
  Future<void> disconnect() async {
    await _request(server, token, 'POST', 'disconnect', {});
    await logout();
  }

  Future<void> logout() async {
    _agentRefresh?.cancel();
    final sid = _sid;
    final clearLandmarks = Future.wait([
      if (_landmarkCache case final cache?) cache.clear(),
      if (_miniaturePreviewCache case final previews?) previews.clear(),
    ]);
    _landmarkCache = _miniaturePreviewCache = null;
    final clearCloud = _cloud.disable(leave: true);
    token = '';
    _sid = '';
    cloudNotificationError = null;
    _lastCloudCheck = null;
    final clearReminders = _reminders.disable(leave: true);
    _saved = {};
    _pending = [];
    _chatFileDraft = null;
    _privateJournals = [];
    _privateJournalQueue = Future.value();
    _chatPlugins = {ChatPlugin.appointment};
    _foregroundChatPlugins = {};
    recovery = null;
    error = '';
    final ws = _socket;
    _socket = null;
    if (ws != null) unawaited(ws.close());
    try {
      await clearReminders;
    } on MissingPluginException {
      // Simulator or non-mobile host without notifications.
    } on PlatformException catch (e) {
      anniversaryReminderError = e.message ?? '系统纪念日提醒清理失败';
    }
    await clearLandmarks;
    await clearCloud;
    await _secure.delete(key: 'memowe.session.v1');
    if (sid.isNotEmpty) {
      await _secure.delete(key: 'memowe.chat.plugins.$sid');
      await _foregroundSave;
      await _secure.delete(key: 'memowe.chat.foreground.$sid');
      await _db.transaction((t) async {
        await t.delete('cache', where: 'session=?', whereArgs: [sid]);
        await t.delete('outbox', where: 'session=?', whereArgs: [sid]);
      });
      final tmp = await getTemporaryDirectory();
      for (final dir in [
        Directory('${_files.path}/$sid'),
        Directory('${tmp.path}/memowe/$sid'),
      ]) {
        if (await dir.exists()) await dir.delete(recursive: true);
      }
      PaintingBinding.instance.imageCache
        ..clear()
        ..clearLiveImages();
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _chatFileDraft = null;
    token = '';
    _sid = '';
    _privateJournals = [];
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    _agentRefresh?.cancel();
    _socket?.close();
    _client.close();
    super.dispose();
  }
}
