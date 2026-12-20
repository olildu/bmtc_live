import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';

import '../../core/di.dart';
import '../../domain/entities/entities.dart';
import '../../domain/usecases/usecases.dart';

class RouteMapState {
  const RouteMapState({this.route, this.buses = const {}, this.loading = true, this.error, this.user});

  final RouteInfo? route;
  final Map<String, LiveBus> buses;
  final bool loading;
  final String? error;
  final ({double lat, double lon})? user;

  RouteMapState copyWith({Map<String, LiveBus>? buses, ({double lat, double lon})? user}) => RouteMapState(
        route: route,
        buses: buses ?? this.buses,
        loading: loading,
        error: error,
        user: user ?? this.user,
      );
}

class RouteMapCubit extends Cubit<RouteMapState> {
  RouteMapCubit(this.routeId) : super(const RouteMapState());

  final String routeId;
  StreamSubscription<Map<String, LiveBus>>? _sub;

  Future<void> load() async {
    try {
      final loc = sl<GetCurrentLocation>()().catchError((_) => null);
      final route = await sl<GetRoute>()(routeId);
      emit(RouteMapState(route: route, loading: false));
      _sub = sl<WatchRouteBuses>()(route.id).listen((m) => emit(state.copyWith(buses: {
            for (final e in m.entries)
              if (freshness(e.value.ts, DateTime.now()) == Freshness.live) e.key: e.value,
          })));
      final here = await loc;
      if (here != null && !isClosed) emit(state.copyWith(user: here));
    } catch (e) {
      emit(RouteMapState(loading: false, error: e.toString()));
    }
  }

  @override
  Future<void> close() {
    _sub?.cancel();
    return super.close();
  }
}
