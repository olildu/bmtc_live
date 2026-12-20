// Live check, run by hand: `fvm dart run tool/live_check.dart [lat] [lon]`. Proves that a second listener of a ref that
// is already subscribed gets its data, and shows how many of the served vehicles are still reporting.
import 'dart:async';
import 'dart:io';

import 'package:bmtc_live/data/datasources/bmtc_api_remote.dart';
import 'package:bmtc_live/data/datasources/chalo_socket.dart';
import 'package:bmtc_live/data/repositories/live_repository_impl.dart';
import 'package:bmtc_live/data/repositories/route_repository_impl.dart';
import 'package:bmtc_live/domain/entities/entities.dart';
import 'package:http/http.dart' as http;

Future<void> main(List<String> args) async {
  final lat = args.isEmpty ? 12.9719 : double.parse(args[0]), lon = args.length < 2 ? 77.6412 : double.parse(args[1]);
  final client = http.Client();
  final routes = await RouteRepositoryImpl(BmtcApiRemote(client)).nearby(lat, lon);
  stdout.writeln('${routes.length} nearby route IDs');
  final socket = ChaloSocket();
  final live = LiveRepositoryImpl(socket);
  final first = <String, Map<String, EtaReading>>{};
  final subs = <StreamSubscription<Object?>>[];
  for (final r in routes) {
    subs.add(live.watchEtas(r.boardStop.id, r.routeId).listen((m) => first['${r.boardStop.id}:${r.routeId}'] = m));
  }
  await Future<void>.delayed(const Duration(seconds: 12));

  final now = DateTime.now();
  final ages = {for (final f in Freshness.values) f: 0};
  for (final m in first.values) {
    for (final e in m.values) {
      ages.update(freshness(e.ts, now), (n) => n + 1);
    }
  }
  stdout.writeln('${first.length} refs have data; ETA readings ${ages.map((k, v) => MapEntry(k.name, v))}');
  if (first.isEmpty) {
    stdout.writeln('NO DATA: cannot check the second listener');
    exit(1);
  }

  var got = 0;
  final slowest = Stopwatch()..start();
  for (final ref in first.keys) {
    final [stop, route] = ref.split(':');
    try {
      final m = await live.watchEtas(stop, route).first.timeout(const Duration(seconds: 2));
      if (m.keys.toSet().containsAll(first[ref]!.keys)) got++;
    } on TimeoutException {
      stdout.writeln('second listener got nothing for $ref');
    }
  }
  stdout.writeln('second listener got the data of $got/${first.length} refs in ${slowest.elapsedMilliseconds} ms');
  for (final s in subs) {
    await s.cancel();
  }
  client.close();
  exit(got == first.length ? 0 : 1);
}
