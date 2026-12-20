import 'dart:async';

import '../core/di.dart';
import '../domain/entities/entities.dart';
import '../domain/logic/live_logic.dart';
import '../domain/usecases/usecases.dart';

const _minGap = Duration(milliseconds: 500);
const _reclassify = Duration(seconds: 10);

/// The live subscriptions behind a screen: [sync] subscribes to what is wanted and drops the rest, and [onPublish] runs
/// at most twice a second however many refs report. It also runs every 10 s, because a bus that froze sends nothing.
class LiveFeed {
  final void Function() onPublish;
  LiveFeed(this.onPublish);

  final _subs = <Object, StreamSubscription<Object?>>{};
  final _buses = <String, Map<String, LiveBus>>{};
  final _etas = <(String, String), Map<String, EtaReading>>{};
  Timer? _pending, _tick;
  bool _closed = false;

  /// [etas] are (stop ID, route ID) pairs.
  void sync({required Set<String> routes, required Set<(String, String)> etas}) {
    if (_closed) return;
    for (final id in routes) {
      _subs[id] ??= sl<WatchRouteBuses>()(id).listen((m) {
        _buses[id] = m;
        schedule();
      }, onError: (_) {});
    }
    for (final p in etas) {
      _subs[p] ??= sl<WatchEtas>()(p.$1, p.$2).listen((m) {
        _etas[p] = m;
        schedule();
      }, onError: (_) {});
    }
    for (final k in _subs.keys.toList()) {
      if (routes.contains(k) || etas.contains(k)) continue;
      _subs.remove(k)!.cancel();
      _buses.remove(k);
      _etas.remove(k);
    }
    _tick ??= Timer.periodic(_reclassify, (_) => schedule());
  }

  void schedule() {
    if (_closed) return;
    _pending ??= Timer(_minGap, () {
      _pending = null;
      onPublish();
    });
  }

  Map<String, LiveBus> get buses => newestBuses(_buses.values);

  Map<String, ({String routeId, EtaReading eta})> etasAt(String stopId, Iterable<String> routeIds) =>
      newestEtas({for (final id in routeIds) id: _etas[(stopId, id)] ?? const {}});

  void close() {
    _closed = true;
    _pending?.cancel();
    _tick?.cancel();
    for (final s in _subs.values) {
      s.cancel();
    }
    _subs.clear();
  }
}
