import 'dart:convert';
import 'dart:io';

import 'package:bmtc_live/data/datasources/chalo_socket.dart';
import 'package:bmtc_live/data/repositories/live_repository_impl.dart';
import 'package:bmtc_live/domain/entities/entities.dart';
import 'package:flutter_test/flutter_test.dart';

/// Speaks the same framing as Chalo, and like it sends a ref's snapshot once, when the ref is subscribed, and never
/// again on a connection that has unsubscribed it.
class _Server {
  late final HttpServer http;
  final sockets = <WebSocket>[];
  final got = <String>[];
  int connections = 0;
  bool silent = false;

  static Future<_Server> start() async {
    final s = _Server()..http = await HttpServer.bind('127.0.0.1', 0);
    s.http.listen((req) async {
      final ws = await WebSocketTransformer.upgrade(req);
      s.connections++;
      s.sockets.add(ws);
      final seen = <String>{};
      ws.add('0${jsonEncode({'pingInterval': 25000})}');
      ws.add('40');
      ws.listen((f) {
        if (f == '2' && !s.silent) ws.add('3');
        if (f is! String || !f.startsWith('42')) return;
        final [event, payload] = jsonDecode(f.substring(2)) as List;
        final ref = (jsonDecode(payload as String) as Map)['ref'] as String;
        s.got.add('$event $ref');
        if (event == 'subscribe' && seen.add(ref)) s.send(ref, {'bus': jsonEncode(s.payload(300))});
      }, onDone: () => s.sockets.remove(ws));
    });
    return s;
  }

  Map<String, Object> payload(int eta) => {'eta': eta, 'tS': DateTime.now().millisecondsSinceEpoch};
  void send(String ref, Map<String, Object?> res) {
    for (final ws in sockets) {
      ws.add('42${jsonEncode(['message', {'ref': ref, 'res': res}])}');
    }
  }

  Uri get uri => Uri.parse('ws://127.0.0.1:${http.port}/');
}

void main() {
  late _Server server;
  late LiveRepositoryImpl live;
  setUp(() async {
    server = await _Server.start();
    live = LiveRepositoryImpl(ChaloSocket(uri: server.uri));
  });
  tearDown(() => server.http.close(force: true));
  Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 400));

  test('a second listener of a ref gets its data although the snapshot is sent once', () async {
    final a = live.watchEtas('s', 'r').listen((_) {});
    await settle();
    final second = await live.watchEtas('s', 'r').first.timeout(const Duration(seconds: 1));
    expect(second['bus']!.seconds, 300);
    expect(server.got, ['subscribe etas:s:r']);
    await a.cancel();
  });

  test('a null payload removes the vehicle, for later listeners too', () async {
    var last = <String, EtaReading>{};
    final a = live.watchEtas('s', 'r').listen((m) => last = m);
    await settle();
    expect(last.keys, ['bus']);
    server.send('etas:s:r', {'bus': null, 'other': server.payload(60)});
    await settle();
    expect(last.keys, ['other']);
    expect((await live.watchEtas('s', 'r').first).keys, ['other']);
    await a.cancel();
  });

  test('a ref opened again has its data, although the server never sends it twice', () async {
    final other = live.watchEtas('s', 'other').listen((_) {});
    for (var i = 0; i < 5; i++) {
      final got = await live.watchEtas('s', 'r').first.timeout(const Duration(seconds: 1));
      expect(got.keys, ['bus'], reason: 'round $i');
    }
    expect((server.connections, server.got.where((g) => g.endsWith(':r')).length), (1, 1));
    await other.cancel();
  });

  test('a ref opened again long after moves everything to a new connection', () async {
    live = LiveRepositoryImpl(ChaloSocket(uri: server.uri, linger: const Duration(milliseconds: 50)));
    var other = <String, EtaReading>{};
    final a = live.watchEtas('s', 'other').listen((m) => other = m);
    await live.watchEtas('s', 'r').first;
    await settle();
    expect(server.got.last, 'unsubscribe etas:s:r');
    expect((await live.watchEtas('s', 'r').first.timeout(const Duration(seconds: 1))).keys, ['bus']);
    expect(server.connections, 2);
    server.send('etas:s:other', {'new': server.payload(60)});
    await settle();
    expect(other.keys, contains('new'));
    expect(server.sockets.length, 1);
    await a.cancel();
  });

  test('a connection that died without closing is replaced on resume, a working one is kept', () async {
    final socket = ChaloSocket(uri: server.uri, pongWithin: const Duration(milliseconds: 100));
    live = LiveRepositoryImpl(socket);
    final a = live.watchEtas('s', 'r').listen((_) {});
    await settle();
    socket.kick();
    await settle();
    expect(server.connections, 1);
    server.silent = true;
    socket.kick();
    await settle();
    expect(server.connections, 2);
    await a.cancel();
  });

  test('dropping every ref and subscribing again leaves one connection that delivers', () async {
    final a = live.watchEtas('s', 'r').listen((_) {});
    await settle();
    await a.cancel();
    var last = <String, EtaReading>{};
    final b = live.watchEtas('s', 'r2').listen((m) => last = m);
    // Longer than the 1 s reconnect a late close of the first socket used to trigger.
    await Future<void>.delayed(const Duration(milliseconds: 1600));
    expect(last.keys, ['bus']);
    expect(server.connections, 2);
    expect(server.sockets.length, 1);
    await b.cancel();
  });
}
