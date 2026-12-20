import 'dart:async';
import 'dart:convert';
import 'dart:io';

typedef ChaloEvent = ({String ref, String key, Map<String, dynamic>? data});

/// Chalo's live feed speaks Socket.IO v2 (Engine.IO 3); no maintained Dart client supports it on Dart 3,
/// so the framing is done by hand: `0` open, `40` namespace connect, `2`/`3` ping/pong, `42[...]` events.
class ChaloSocket {
  static final _chalo = Uri.parse('wss://crtslb.chalo.com/products/live/partitions/0/'
      '?city=bengaluru&userId=bmtc-web&language=en&EIO=3&transport=websocket');

  final Uri _uri;
  ChaloSocket({Uri? uri}) : _uri = uri ?? _chalo;

  final _events = StreamController<ChaloEvent>.broadcast();
  final _refs = <String, int>{};
  final _last = <String, Map<String, Map<String, dynamic>>>{};
  WebSocket? _ws;
  Timer? _ping, _retry;
  bool _connecting = false, _open = false;
  int _backoff = 1;

  Stream<ChaloEvent> get events => _events.stream;

  /// Chalo sends a ref's snapshot once per subscription, so a second listener of the same ref starts from here.
  Map<String, Map<String, dynamic>> snapshot(String ref) => Map.of(_last[ref] ?? const {});

  void subscribe(String ref) {
    final n = (_refs[ref] ?? 0) + 1;
    _refs[ref] = n;
    if (n == 1) _emit('subscribe', ref);
    _ensure();
  }

  void unsubscribe(String ref) {
    final n = (_refs[ref] ?? 0) - 1;
    if (n > 0) {
      _refs[ref] = n;
      return;
    }
    if (_refs.remove(ref) != null) _emit('unsubscribe', ref);
    _last.remove(ref);
    if (_refs.isEmpty) _close();
  }

  // Before the namespace is open nothing is sent: `40` subscribes every ref that is wanted by then.
  void _emit(String event, String ref) {
    if (_open) _ws?.add('42${jsonEncode([event, jsonEncode({'ref': ref})])}');
  }

  Future<void> _ensure() async {
    if (_ws != null || _connecting || _refs.isEmpty) return;
    _connecting = true;
    _retry?.cancel();
    try {
      final ws = await WebSocket.connect(_uri.toString()).timeout(const Duration(seconds: 15));
      if (_refs.isEmpty) {
        // Everything was unsubscribed while connecting.
        ws.close();
        return;
      }
      _ws = ws;
      _open = false;
      _backoff = 1;
      ws.listen((f) {
        if (identical(_ws, ws)) _onFrame(f);
      }, onDone: () => _onDrop(ws), onError: (_) => _onDrop(ws), cancelOnError: true);
    } catch (_) {
      _scheduleRetry();
    } finally {
      _connecting = false;
    }
  }

  void _onFrame(dynamic frame) {
    if (frame is! String || frame.isEmpty) return;
    switch (frame[0]) {
      case '0':
        final open = jsonDecode(frame.substring(1)) as Map<String, dynamic>;
        final interval = (open['pingInterval'] as num?)?.toInt() ?? 25000;
        _ping?.cancel();
        _ping = Timer.periodic(Duration(milliseconds: interval), (_) => _ws?.add('2'));
      case '4':
        if (frame.startsWith('40')) {
          _open = true;
          for (final ref in _refs.keys) {
            _emit('subscribe', ref);
          }
        } else if (frame.startsWith('42')) {
          _onEvent(frame.substring(2));
        }
    }
  }

  void _onEvent(String body) {
    final List<dynamic> arr;
    try {
      arr = jsonDecode(body) as List<dynamic>;
    } catch (_) {
      return;
    }
    if (arr.length < 2 || arr[0] != 'message') return;
    var m = arr[1];
    if (m is String) {
      try {
        m = jsonDecode(m);
      } catch (_) {
        return;
      }
    }
    if (m is! Map || m['ref'] is! String || m['res'] is! Map) return;
    final ref = m['ref'] as String;
    (m['res'] as Map).forEach((key, val) {
      var d = val;
      if (d is String) {
        try {
          d = jsonDecode(d);
        } catch (_) {
          return;
        }
      }
      if (!_refs.containsKey(ref)) return;
      if (d == null) {
        // A null payload means the vehicle has left the feed.
        _last[ref]?.remove('$key');
        _events.add((ref: ref, key: '$key', data: null));
      } else if (d is Map<String, dynamic>) {
        (_last[ref] ??= {})['$key'] = d;
        _events.add((ref: ref, key: '$key', data: d));
      }
    });
  }

  void _onDrop(WebSocket ws) {
    // A socket closed earlier reports it late; by then a new one may be in use.
    if (!identical(_ws, ws)) return;
    _ping?.cancel();
    _ws = null;
    _open = false;
    if (_refs.isNotEmpty) _scheduleRetry();
  }

  void _scheduleRetry() {
    _retry?.cancel();
    _retry = Timer(Duration(seconds: _backoff), _ensure);
    _backoff = (_backoff * 2).clamp(1, 30);
  }

  void _close() {
    _ping?.cancel();
    _retry?.cancel();
    final ws = _ws;
    _ws = null;
    _open = false;
    ws?.close();
  }

  /// iOS may drop the socket while suspended; reconnect immediately on resume.
  void kick() {
    if (_ws == null) {
      _backoff = 1;
      _ensure();
    }
  }
}
