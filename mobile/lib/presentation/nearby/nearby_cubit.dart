import 'dart:async';

import 'package:flutter/widgets.dart' show AppLifecycleState, WidgetsBinding, immutable;
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../core/di.dart';
import '../../core/failure.dart';
import '../../core/theme.dart';
import '../../domain/entities/entities.dart';
import '../../domain/logic/live_logic.dart';
import '../../domain/logic/nearby_logic.dart';
import '../../domain/usecases/usecases.dart';
import '../access.dart';
import '../live_feed.dart';

const _reloadAfterM = 400.0;
const _locateEvery = Duration(seconds: 30);

@immutable
class NearbyState {
  const NearbyState({
    this.loading = false,
    this.error,
    this.noLocation = false,
    this.here,
    this.center,
    this.isArea = false,
    this.stopName,
    this.rows = const [],
    this.buses = const [],
  });

  final bool loading;

  /// With [rows], they are the ones from before.
  final Failure? error;

  /// [error] says why.
  final bool noLocation;

  /// The user's position, if known.
  final LatLon? here;

  /// The point the rows are for: [here], or the middle of a searched area. Walks start from it.
  final LatLon? center;
  final bool isArea;

  /// Boarding stop nearest to [center].
  final String? stopName;
  final List<NearbyRow> rows;

  /// Buses on their way to one of the rows' stops.
  final List<({String routeNo, LiveBus bus})> buses;

  int get quietRows => rows.where((r) => r.arrivals.isEmpty).length;
}

class NearbyCubit extends Cubit<NearbyState> {
  NearbyCubit({this.now = DateTime.now}) : super(const NearbyState(loading: true)) {
    _feed = LiveFeed(_publish);
  }

  final DateTime Function() now;
  late final LiveFeed _feed;
  List<NearbyRow> _groups = const [];
  LatLon? _here, _center, _loadedAt;
  bool _isArea = false, _loaded = false, _loading = false, _locating = false, _moving = false;
  Timer? _locate;
  int _seq = 0;
  Failure? _error;

  /// The area last asked for, null for around the user.
  LatLon? _asked;

  /// The call of [load] that is still running, and its [_seq].
  (int, Future<void>)? _running;

  /// Around the user. Also the way back from [loadAround].
  Future<void> load() {
    if (_running case (final seq, final f) when seq == _seq) return f;
    final seq = ++_seq, f = _load(seq);
    _running = (seq, f);
    return f.whenComplete(() {
      if (_running?.$1 == seq) _running = null;
    });
  }

  /// What failed, once more.
  Future<void> retry() {
    final at = _asked;
    return at == null ? load() : loadAround(at.lat, at.lon);
  }

  Future<void> _load(int seq) async {
    _asked = null;
    _moving = false;
    _emitLoading();
    final here = await _position() ?? _here;
    if (isClosed || seq != _seq) return;
    _locate ??= Timer.periodic(_locateEvery, (_) => _poll());
    if (here == null) {
      final why = await locationFailure();
      if (isClosed || seq != _seq) return;
      _reset();
      emit(NearbyState(noLocation: true, error: why));
      return;
    }
    _here = here;
    await _fetch(here, isArea: false, seq: seq);
  }

  /// "Search this area": the same rows around any point, also without location.
  Future<void> loadAround(double lat, double lon) {
    if (_loading && _asked == (lat: lat, lon: lon)) return Future.value();
    _asked = (lat: lat, lon: lon);
    _moving = false;
    _emitLoading();
    return _fetch((lat: lat, lon: lon), isArea: true, seq: ++_seq);
  }

  /// A new position of the user, from the poll here or from the map. 400 m from where the rows were loaded they are
  /// loaded again; until then only the walks change.
  Future<void> moved(LatLon here) async {
    if (isClosed) return;
    _here = here;
    if (_isArea) return _feed.schedule();
    final at = _loadedAt;
    if (at == null) {
      if (state.noLocation) await load();
      return;
    }
    if (_moving || _loading) return;
    _center = here;
    _feed.schedule();
    if (distanceM(at.lat, at.lon, here.lat, here.lon) < _reloadAfterM) return;
    _moving = true;
    final seq = ++_seq;
    await _fetch(here, isArea: false, seq: seq, quiet: true);
    if (seq == _seq) _moving = false;
  }

  Future<void> _fetch(LatLon at, {required bool isArea, required int seq, bool quiet = false}) async {
    try {
      final routes = await sl<GetNearby>()(at.lat, at.lon);
      if (isClosed || seq != _seq) return;
      _groups = groupNearby(routes);
      _loadedAt = _center = at;
      _isArea = isArea;
      _loaded = true;
      _loading = false;
      _error = null;
      final ids = {for (final g in _groups) ...g.routeIds};
      _feed.sync(routes: ids, etas: {
        for (final g in _groups)
          for (final id in g.routeIds) (g.boardStop.id, id),
      });
      _publish();
    } catch (e) {
      final f = Failure.from(e);
      // A reload while moving keeps the rows it has; the next position tries again.
      if (isClosed || seq != _seq || quiet) return;
      if (_groups.isNotEmpty) {
        _loading = false;
        _error = f;
        return _publish();
      }
      _reset();
      emit(NearbyState(error: f, here: _here, center: at, isArea: isArea));
    }
  }

  Future<LatLon?> _position() async {
    try {
      return await sl<GetCurrentLocation>()();
    } catch (_) {
      return null;
    }
  }

  Future<void> _poll() async {
    // While buses are tracked the app keeps running with the screen off, where nobody looks at these rows.
    final life = WidgetsBinding.instance.lifecycleState;
    if (_locating || (life != null && life != AppLifecycleState.resumed)) return;
    _locating = true;
    final p = await _position();
    _locating = false;
    if (p != null) await moved(p);
  }

  void _reset() {
    _groups = const [];
    _loadedAt = _center = null;
    _isArea = _loaded = _loading = false;
    _feed.sync(routes: const {}, etas: const {});
  }

  void _emitLoading() {
    _loading = true;
    _error = null;
    emit(NearbyState(
        loading: true,
        here: _here,
        center: _center,
        isArea: _isArea,
        stopName: state.stopName,
        rows: state.rows,
        buses: state.buses));
  }

  void _publish() {
    final at = _center;
    if (isClosed || !_loaded || at == null) return;
    final t = now(), buses = _feed.buses, shown = <String, ({String routeNo, LiveBus bus})>{};
    final rows = sortNearby([
      for (final g in _groups)
        g.live(walkSecs(at.lat, at.lon, g.boardStop.lat, g.boardStop.lon),
            liveArrivals(_feed.etasAt(g.boardStop.id, g.routeIds), buses, t)),
    ]);
    for (final r in rows) {
      for (final a in r.arrivals) {
        if (a.bus != null) shown[a.vehicleKey] = (routeNo: r.routeNo, bus: a.bus!);
      }
    }
    emit(NearbyState(
      loading: _loading,
      error: _error,
      here: _here,
      center: at,
      isArea: _isArea,
      stopName: nearestStop(_groups.map((g) => g.boardStop), at)?.name,
      rows: rows,
      buses: shown.values.toList(),
    ));
  }

  /// Follows [arrival], or the first bus of the row that can be caught. Returns what went wrong, or null.
  Future<Failure?> track(NearbyRow row, {Arrival? arrival, int alertMins = 5}) async {
    try {
      await sl<TrackBus>()(TrackRequest(
        routeNo: row.routeNo,
        headsign: row.headsign,
        routeIds: row.routeIds,
        boardStop: row.boardStop,
        vehicleKey: (arrival ?? row.catchable ?? row.arrivals.firstOrNull)?.vehicleKey,
        serviceTag: serviceTag(row.routeNo, row.tags),
        alertMins: alertMins,
      ));
      return null;
    } catch (e) {
      return Failure.from(e);
    }
  }

  @override
  Future<void> close() {
    _locate?.cancel();
    _feed.close();
    return super.close();
  }
}
