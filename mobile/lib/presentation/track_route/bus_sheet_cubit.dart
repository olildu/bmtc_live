import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';

import '../../core/di.dart';
import '../../core/theme.dart';
import '../../domain/entities/entities.dart';
import '../../domain/usecases/usecases.dart';

class BusSheetState {
  const BusSheetState({this.upcoming = const [], this.etas = const {}, this.selected, this.busy = false});

  final List<Stop> upcoming;
  final Map<String, int> etas;
  final Stop? selected;
  final bool busy;

  BusSheetState copyWith({List<Stop>? upcoming, Map<String, int>? etas, Stop? selected, bool? busy}) => BusSheetState(
        upcoming: upcoming ?? this.upcoming,
        etas: etas ?? this.etas,
        selected: selected ?? this.selected,
        busy: busy ?? this.busy,
      );
}

class BusSheetCubit extends Cubit<BusSheetState> {
  BusSheetCubit({required this.route, required this.bus, this.user}) : super(const BusSheetState()) {
    final i = route.stops.indexWhere((s) => s.id == bus.nextStopId);
    final upcoming = route.stops.sublist(i < 0 ? 0 : i);
    Stop? pick = upcoming.isEmpty ? null : upcoming.first;
    final u = user;
    if (u != null && upcoming.isNotEmpty) {
      pick = upcoming.reduce((a, b) =>
          distanceM(u.lat, u.lon, a.lat, a.lon) <= distanceM(u.lat, u.lon, b.lat, b.lon) ? a : b);
    }
    emit(BusSheetState(upcoming: upcoming, selected: pick));
    for (final s in upcoming.take(8)) {
      _watch(s);
    }
    if (pick != null) _watch(pick);
  }

  final RouteInfo route;
  final LiveBus bus;
  final ({double lat, double lon})? user;
  final _subs = <String, StreamSubscription<Map<String, EtaReading>>>{};

  void _watch(Stop s) {
    if (_subs.containsKey(s.id)) return;
    _subs[s.id] = sl<WatchEtas>()(s.id, route.id).listen((m) {
      final r = m[bus.key], now = DateTime.now();
      if (r == null || isClosed || freshness(r.ts, now) != Freshness.live) return;
      emit(state.copyWith(etas: {...state.etas, s.id: r.at(now)}));
    });
  }

  void select(Stop s) {
    _watch(s);
    emit(state.copyWith(selected: s));
  }

  Future<String?> track() async {
    final stop = state.selected;
    if (stop == null) return 'Pick your stop';
    emit(state.copyWith(busy: true));
    try {
      await sl<TrackBus>()(TrackRequest(
        routeNo: routeNo(route.name),
        headsign: route.to,
        routeIds: [route.id],
        boardStop: stop,
        vehicleKey: bus.key,
        serviceTag: serviceTagFromTags(route.tags),
      ));
      return null;
    } catch (e) {
      return e.toString();
    } finally {
      if (!isClosed) emit(state.copyWith(busy: false));
    }
  }

  @override
  Future<void> close() {
    for (final s in _subs.values) {
      s.cancel();
    }
    return super.close();
  }
}
