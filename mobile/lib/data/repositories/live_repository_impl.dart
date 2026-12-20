import 'dart:async';

import '../../domain/entities/entities.dart';
import '../../domain/repositories/live_repository.dart';
import '../datasources/chalo_socket.dart';
import '../models/dtos.dart';

class LiveRepositoryImpl implements LiveRepository {
  final ChaloSocket socket;
  LiveRepositoryImpl(this.socket);

  @override
  Stream<Map<String, LiveBus>> watchRoute(String routeId) {
    final ref = 'routes:$routeId';
    return _watch<LiveBus>(ref, (key, d) => LiveBusDto.fromJson(key, routeId, d));
  }

  @override
  Stream<Map<String, EtaReading>> watchEtas(String stopId, String routeId) {
    final ref = 'etas:$stopId:$routeId';
    return _watch<EtaReading>(ref, (_, d) => EtaReadingDto.fromJson(d));
  }

  Stream<Map<String, T>> _watch<T>(String ref, T? Function(String key, Map<String, dynamic> d) map) {
    final state = <String, T>{};
    StreamSubscription<ChaloEvent>? sub;
    Timer? flush;
    late final StreamController<Map<String, T>> c;
    void schedule() => flush ??= Timer(const Duration(milliseconds: 200), () {
          flush = null;
          if (!c.isClosed) c.add(Map.of(state));
        });
    c = StreamController<Map<String, T>>(
      onListen: () {
        sub = socket.events.where((e) => e.ref == ref).listen((e) {
          final d = e.data;
          if (d == null) {
            if (state.remove(e.key) == null) return;
          } else {
            final v = map(e.key, d);
            if (v == null) return;
            state[e.key] = v;
          }
          schedule();
        });
        socket.snapshot(ref).forEach((key, d) {
          final v = map(key, d);
          if (v != null) state[key] = v;
        });
        if (state.isNotEmpty) schedule();
        socket.subscribe(ref);
      },
      onCancel: () async {
        flush?.cancel();
        await sub?.cancel();
        socket.unsubscribe(ref);
      },
    );
    return c.stream;
  }
}
