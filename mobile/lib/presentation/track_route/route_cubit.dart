import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../core/di.dart';
import '../../core/failure.dart';
import '../../core/theme.dart';
import '../../domain/entities/entities.dart';
import '../../domain/logic/live_logic.dart';
import '../../domain/logic/nearby_logic.dart';
import '../../domain/logic/route_logic.dart';
import '../../domain/usecases/usecases.dart';
import '../live_feed.dart';

const _followStops = 10;
const _yourStopWithinM = 3000.0;

/// The other direction of [r] among the search results [all]: the same route number, with from and to swapped if listed,
/// else one that shares an end.
RouteSummary? otherDirection(RouteInfo r, List<RouteSummary> all) {
  final no = routeNo(r.name);
  final same = all.where((s) => routeNo(s.name) == no && s.id != r.id);
  return same.where((s) => s.from == r.to && s.to == r.from).firstOrNull ??
      same.where((s) => s.from == r.to || s.to == r.from).firstOrNull;
}

@immutable
class RouteState {
  const RouteState({
    this.loading = true,
    this.error,
    this.route,
    this.routeIds = const [],
    this.here,
    this.buses = const [],
    this.yourStop,
    this.arrivals = const [],
    this.followKey,
    this.upcoming = const [],
    this.waiting = const [],
  });

  final bool loading;
  final Failure? error;
  final RouteInfo? route;

  /// Every ID of this route number in this direction, [route]'s own first.
  final List<String> routeIds;
  final LatLon? here;
  final List<RouteBus> buses;
  final Stop? yourStop;

  /// Live buses on their way to [yourStop], soonest first.
  final List<Arrival> arrivals;

  /// The followed bus. It stays set while the bus is out of the feed; [followed] is null then.
  final String? followKey;

  /// The followed bus's next stops, with seconds to each when it is reporting.
  final List<({Stop stop, int? eta})> upcoming;

  /// Buses standing at the first stop, not yet on this direction. They are not in [buses] or [arrivals].
  final List<WaitingBus> waiting;

  RouteBus? get followed => buses.where((b) => b.bus.key == followKey).firstOrNull;
}

/// One route with the live buses of all its IDs, the arrivals at your stop, and optionally one bus being followed.
class RouteCubit extends Cubit<RouteState> {
  RouteCubit(this.routeId, {String? focusBusKey, this.focusStopId, this.now = DateTime.now})
      : _follow = focusBusKey,
        super(RouteState(followKey: focusBusKey)) {
    _feed = LiveFeed(_publish);
  }

  final String routeId;
  final String? focusStopId;
  final DateTime Function() now;
  late final LiveFeed _feed;
  String? _follow;
  RouteInfo? _route;
  Map<String, int> _index = const {};
  List<String> _ids = const [];
  LatLon? _here;
  Stop? _yourStop;
  Future<void> _group = Future.value();
  bool _loading = false;
  List<String> _reverseIds = const [];
  List<Stop> _reverseStops = const [];

  Future<void> load() async {
    if (_route != null || _loading) return;
    _loading = true;
    emit(RouteState(followKey: _follow));
    final locating = _locate();
    try {
      final route = await sl<GetRoute>()(routeId);
      if (isClosed) return;
      _route = route;
      _index = {for (final (i, s) in route.stops.indexed) s.id: i};
      _ids = [routeId];
      _yourStop = route.stops.where((s) => s.id == focusStopId).firstOrNull;
      _publish();
      _group = _loadGroup(route);
      unawaited(_loadReverse(route));
      await (_group, locating).wait;
    } catch (e) {
      final f = Failure.from(e);
      if (!isClosed) emit(RouteState(loading: false, error: f, followKey: _follow));
    } finally {
      _loading = false;
    }
  }

  Future<void> _loadGroup(RouteInfo route) async {
    try {
      final ids = await sl<GetRouteGroup>()(routeNo(route.name), groupPairs(route.stops));
      if (isClosed) return;
      _ids = {routeId, ...ids}.toList();
      _publish();
    } catch (_) {
      // The route's own ID still works.
    }
  }

  /// The other direction, whose buses can be parked at the first stop. Silent: without it the screen is as before.
  Future<void> _loadReverse(RouteInfo route) async {
    try {
      final back = otherDirection(route, await sl<SearchRoutes>()(routeNo(route.name)));
      if (isClosed || back == null || back.to != route.from) return;
      final rev = await sl<GetRoute>()(back.id);
      if (isClosed || rev.stops.isEmpty) return;
      final ids = await sl<GetRouteGroup>()(routeNo(rev.name), groupPairs(rev.stops));
      if (isClosed) return;
      _reverseIds = {back.id, ...ids}.toList();
      _reverseStops = rev.stops;
      _publish();
    } catch (_) {
      // The other direction is not shown.
    }
  }

  /// The other direction's IDs, without this direction's own.
  Set<String> get _reverseOnly => {for (final id in _reverseIds) if (!_ids.contains(id)) id};

  /// This direction's buses and the other direction's, by vehicle key. A vehicle is in one of them: its newest entry decides.
  ({Map<String, LiveBus> own, Map<String, LiveBus> reverse}) _split() {
    final rev = _reverseOnly, all = _feed.buses;
    return (
      own: {for (final e in all.entries) if (!rev.contains(e.value.routeId)) e.key: e.value},
      reverse: {for (final e in all.entries) if (rev.contains(e.value.routeId)) e.key: e.value},
    );
  }

  Future<void> _locate() async {
    try {
      _here = await sl<GetCurrentLocation>()();
    } catch (_) {}
    if (!isClosed) _publish();
  }

  void setYourStop(Stop s) {
    _yourStop = s;
    _publish();
  }

  void follow(String? vehicleKey) {
    _follow = vehicleKey;
    _publish();
  }

  void _publish() {
    final route = _route;
    if (isClosed || route == null) return;
    final here = _here;
    if (here != null) _yourStop ??= nearestStop(route.stops, here, within: _yourStopWithinM);
    final t = now(), split = _split(), all = split.own, stop = _yourStop;
    final buses = busesOnRoute(all, _index, t);
    final followed = buses.where((b) => b.bus.key == _follow).firstOrNull;
    final next = followed == null ? const <Stop>[] : route.stops.skip(followed.nextIndex).take(_followStops).toList();
    _feed.sync(routes: {..._ids, ..._reverseOnly}, etas: {
      if (stop != null)
        for (final id in _ids) (stop.id, id),
      // A bus reports its ETAs under its own ID only.
      if (followed != null)
        for (final s in next) (s.id, followed.bus.routeId),
    });
    final upcoming = <({Stop stop, int? eta})>[];
    for (final s in next) {
      final r = _feed.etasAt(s.id, [followed!.bus.routeId])[followed.bus.key]?.eta;
      final live = r != null && !followed.stale && freshness(r.ts, t) == Freshness.live;
      if (live && r.seconds < 0) continue;
      upcoming.add((stop: s, eta: live ? r.at(t) : null));
    }
    emit(RouteState(
      loading: false,
      route: route,
      routeIds: _ids,
      here: here,
      buses: buses,
      yourStop: stop,
      arrivals: stop == null
          ? const []
          : [
              for (final a in arrivalsAt(liveArrivals(_feed.etasAt(stop.id, _ids), all, t), _index, _index[stop.id] ?? 0))
                if (!split.reverse.containsKey(a.vehicleKey)) a
            ],
      followKey: _follow,
      upcoming: upcoming,
      waiting: route.stops.isEmpty || _reverseStops.isEmpty
          ? const []
          : waitingAtStart(reverse: split.reverse, outbound: all, reverseStops: _reverseStops, first: route.stops.first, now: t),
    ));
  }

  /// Follows [vehicleKey], else the followed bus, else the next one at your stop. Returns what went wrong, or null.
  Future<Failure?> track({String? vehicleKey, int alertMins = 5}) async {
    final route = _route;
    if (route == null) return const Failure.of(FailureKind.notNow, message: 'The route is still loading');
    try {
      // The tracker can only fall back to the IDs it is given.
      await _group;
      final stop = _yourStop;
      if (stop == null) return const Failure.of(FailureKind.notNow, message: 'Pick your stop');
      final key = vehicleKey ?? _follow ?? state.arrivals.firstOrNull?.vehicleKey;
      // A parked bus has no stop to leave from yet, so it is never tracked.
      if (_split().reverse.containsKey(key)) {
        return Failure.of(FailureKind.notNow, message: 'That bus has not left ${route.stops.first.name} yet');
      }
      final bus = _split().own[key];
      if ((_index[bus?.nextStopId] ?? 0) > _index[stop.id]!) {
        return Failure.of(FailureKind.notNow, message: 'That bus has already passed ${stop.name}');
      }
      await sl<TrackBus>()(TrackRequest(
        routeNo: routeNo(route.name),
        headsign: route.to,
        routeIds: _ids,
        boardStop: stop,
        vehicleKey: key,
        serviceTag: serviceTag(route.name, route.tags),
        alertMins: alertMins,
      ));
      return null;
    } catch (e) {
      return Failure.from(e);
    }
  }

  @override
  Future<void> close() {
    _feed.close();
    return super.close();
  }
}
