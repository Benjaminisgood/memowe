import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// One foreground visit to a shared square or landmark. Only virtual game positions travel.
class StreetPresence {
  StreetPresence(this.base, this.bearer, this.onPeers, {this.locationId});
  final String? locationId;
  final String base, bearer;
  final void Function(List<Map<String, dynamic>>) onPeers;
  final Map<String, ({DateTime seen, Map<String, dynamic> data})> _sessions =
      {};
  final HttpClient _client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 8);
  WebSocket? _socket;
  Timer? _heartbeat;
  bool _closed = false, _connecting = false;
  Map<String, dynamic>? _pose;
  DateTime _lastSent = DateTime.fromMillisecondsSinceEpoch(0);
  void start() {
    _connect();
    _heartbeat = Timer.periodic(const Duration(seconds: 4), (_) {
      if (_socket == null) {
        _connect();
      } else {
        _send();
      }
      final before = _sessions.length;
      final cutoff = DateTime.now().subtract(const Duration(seconds: 15));
      _sessions.removeWhere((_, v) => v.seen.isBefore(cutoff));
      if (before != _sessions.length) _emit();
    });
  }

  Future<void> _connect() async {
    if (_connecting || _closed || _socket != null) return;
    _connecting = true;
    try {
      final path = locationId == null
          ? 'district/live'
          : 'planet/locations/$locationId/live';
      final http = Uri.parse('$base/api/$path');
      final ws = await WebSocket.connect(
        http.replace(scheme: http.scheme == 'https' ? 'wss' : 'ws').toString(),
        headers: {HttpHeaders.authorizationHeader: 'Bearer $bearer'},
        customClient: _client,
      );
      if (_closed) {
        await ws.close();
        return;
      }
      _socket = ws;
      ws.pingInterval = const Duration(seconds: 8);
      void lost() {
        if (_socket != ws) return;
        _socket = null;
        _sessions.clear();
        if (!_closed) _emit();
      }

      ws.listen(
        (raw) {
          if (_closed || raw is! String) return;
          final msg = jsonDecode(raw);
          if (msg is! Map) return;
          if (msg['type'] == 'joined') {
            _send();
            return;
          }
          final session = msg['session'];
          if (session is! String || msg['member_id'] is! String) return;
          if (msg['type'] == 'left') {
            _sessions.remove(session);
          } else if (msg['type'] == 'pose') {
            _sessions[session] = (
              seen: DateTime.now(),
              data: Map<String, dynamic>.from(msg),
            );
          }
          _emit();
        },
        onDone: lost,
        onError: (_) => lost(),
        cancelOnError: true,
      );
    } catch (_) {
      /* Retry while the square stays open. */
    } finally {
      _connecting = false;
    }
  }

  void pose(double x, double z, double yaw, {double? y}) {
    _pose = {'type': 'pose', 'x': x, 'z': z, 'yaw': yaw, 'y': ?y};
    if (DateTime.now().difference(_lastSent).inMilliseconds >= 160) _send();
  }

  void _send() {
    if (_pose != null && _socket?.readyState == WebSocket.open) {
      _socket!.add(jsonEncode(_pose));
      _lastSent = DateTime.now();
    }
  }

  void _emit() {
    final latest = <String, ({DateTime seen, Map<String, dynamic> data})>{};
    for (final entry in _sessions.values) {
      final id = entry.data['member_id'] as String;
      if (!latest.containsKey(id) || entry.seen.isAfter(latest[id]!.seen)) {
        latest[id] = entry;
      }
    }
    onPeers([for (final entry in latest.values) entry.data]);
  }

  void close() {
    _closed = true;
    _heartbeat?.cancel();
    _socket?.close();
    _client.close(force: true);
    _socket = null;
    _sessions.clear();
  }
}
