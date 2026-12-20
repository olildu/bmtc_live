import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../core/di.dart';
import '../../core/theme.dart';
import '../../domain/entities/entities.dart';
import '../../domain/entities/journey.dart';
import '../../domain/entities/timetable.dart';
import '../../domain/logic/journey_logic.dart';
import '../../domain/logic/live_logic.dart';
import '../../domain/logic/metro_logic.dart';
import '../../domain/logic/plan_logic.dart';
import '../../domain/repositories/journey_repository.dart';
import '../../domain/usecases/usecases.dart';
import '../live_feed.dart';
import '../saved_cubit.dart';

const _here = 'My location';

@immutable
class PlanState {
  const PlanState({
    this.from,
    this.to,
    this.searching = false,
    this.places = const [],
    this.searchError,
    this.loading = false,
    this.planned = false,
    this.noLocation = false,
    this.error,
    this.options = const [],
    this.sort = PlanSort.fastest,
    this.selected = 0,
    this.segment = const [],
    this.journeys = const [],
    this.journey,
    this.includeMetro = true,
    this.walkMaxMins = 15,
    this.fromPos,
    this.segments = const {},
    this.when,
  });

  /// Null means my location.
  final Place? from;
  final Place? to;
  final bool searching;
  final List<Place> places;
  final String? searchError;
  final bool loading;

  /// [options] and [journeys] are the answer for [from] and [to]. Journeys by bus and metro can still join them.
  final bool planned;
  final bool noLocation;
  final String? error;
  final List<RideOption> options;
  final PlanSort sort;

  /// Index into [options]. It moves with the ride when live times reorder them.
  final int selected;

  /// The ridden part of the selected route, as lat, lon points.
  final List<List<double>> segment;

  /// Every way there: direct buses, the metro, and a bus to the metro. Sorted by [sort], without a bus to catch last.
  final List<Journey> journeys;

  /// The selected one of [journeys]; the best until one is picked.
  final Journey? journey;
  final bool includeMetro;

  /// The longest walk to the first stop. It hides journeys, not [options].
  final int walkMaxMins;

  /// Where [from] is, once known.
  final LatLon? fromPos;

  /// The ridden road of bus rides by [rideKey]. The selected journey's is loaded first.
  final Map<String, List<List<double>>> segments;

  /// When to set off. Null is now.
  final DateTime? when;

  RideOption? get option => selected < options.length ? options[selected] : null;
}

class PlanCubit extends Cubit<PlanState> {
  PlanCubit({this.now = DateTime.now}) : super(const PlanState()) {
    _feed = LiveFeed(_publish);
    if (sl.isRegistered<SavedCubit>()) {
      final saved = sl<SavedCubit>().state;
      _includeMetro = saved.includeMetro;
      _walkMax = saved.walkMaxMins;
      emit(PlanState(includeMetro: _includeMetro, walkMaxMins: _walkMax));
    }
  }

  final DateTime Function() now;
  late final LiveFeed _feed;
  Place? _from, _to;
  List<Place> _places = const [];
  bool _searching = false, _loading = false, _planned = false, _noLocation = false;
  String? _searchError, _error, _picked;
  List<Ride> _rides = const [];
  List<RideOption> _options = const [];
  List<StationRide> _stationRides = const [];
  List<Journey> _journeys = const [];
  MetroNetwork? _net;
  Place? _start;
  DateTime? _when;

  /// Timetabled buses to the destination (under '') and to metro stations (under their IDs), for leaving later.
  final _schedules = <String, List<BetweenService>>{};
  bool _includeMetro = true;
  int _walkMax = 15;

  /// The plan whose rides to metro stations were asked for.
  int _stationSeq = -1;
  PlanSort _sort = PlanSort.fastest;
  final _segments = <String, List<List<double>>>{};
  final _segmentRetryAt = <String, DateTime>{};
  Timer? _debounce;
  int _searchSeq = 0, _planSeq = 0;

  void search(String q) {
    _debounce?.cancel();
    final seq = ++_searchSeq, t = q.trim();
    _searchError = null;
    _searching = t.isNotEmpty;
    if (t.isEmpty) _places = const [];
    _emit();
    if (t.isEmpty) return;
    _debounce = Timer(const Duration(milliseconds: 300), () async {
      List<Place> found = const [];
      String? error;
      try {
        found = await sl<SearchPlaces>()(t);
      } catch (e) {
        error = '$e';
      }
      if (isClosed || seq != _searchSeq) return;
      _places = found;
      _searchError = error;
      _searching = false;
      _emit();
    });
  }

  /// Null is my location.
  Future<void> setFrom(Place? p) {
    _from = p;
    return _placeChosen();
  }

  Future<void> setTo(Place? p) {
    _to = p;
    return _placeChosen();
  }

  Future<void> _placeChosen() {
    _debounce?.cancel();
    _searchSeq++;
    _places = const [];
    _searching = false;
    _searchError = null;
    return plan();
  }

  /// My location becomes a fixed destination, and turns back into my location when swapped again.
  Future<void> swap() async {
    final from = _from, to = _to;
    if (from == null && to == null) return;
    if (from == null && _start == null) {
      final seq = _planSeq, me = await _myLocation();
      if (isClosed || seq != _planSeq) return;
      if (me == null) {
        _noLocation = true;
        return _emit();
      }
      _start = me;
    }
    _to = from ?? _start;
    _from = to?.name == _here ? null : to;
    return _placeChosen();
  }

  void setIncludeMetro(bool on) {
    _includeMetro = on;
    _syncFeed();
    if (on) unawaited(_loadMetro());
    _emit();
    _publish();
  }

  void setWalkMax(int mins) {
    _walkMax = mins;
    _emit();
    _publish();
  }

  /// Null, or a time already past, is now.
  void setWhen(DateTime? t) {
    _when = t;
    unawaited(_loadSchedules());
    _emit();
    _publish();
  }

  void selectJourney(String key) {
    if (!_journeys.any((j) => j.key == key)) return;
    _picked = key;
    _emit();
    _loadSegment();
  }

  Future<void> plan() async {
    final seq = ++_planSeq, to = _to;
    _rides = const [];
    _stationRides = const [];
    _journeys = const [];
    _start = null;
    _schedules.clear();
    _options = const [];
    _picked = _error = null;
    _planned = _noLocation = false;
    _loading = to != null;
    _feed.sync(routes: const {}, etas: const {});
    _emit();
    if (to == null) return;
    try {
      final from = _from ?? await _myLocation();
      if (isClosed || seq != _planSeq) return;
      if (from == null) {
        _loading = false;
        _noLocation = true;
        _emit();
        return;
      }
      _start = from;
      _emit();
      unawaited(_loadMetro());
      final rides = await sl<FindDirectRides>()(from, to);
      if (isClosed || seq != _planSeq) return;
      _rides = rides;
      _planned = true;
      _loading = false;
      _syncFeed();
      unawaited(_loadSchedules());
      _publish();
    } catch (e) {
      if (isClosed || seq != _planSeq) return;
      _loading = false;
      _error = '$e';
      _syncFeed();
      _emit();
      _publish();
    }
  }

  /// The timetable, then buses to metro stations, each shown as it comes. Failing leaves the direct buses.
  Future<void> _loadMetro() async {
    final seq = _planSeq, from = _start, to = _to;
    if (!_includeMetro || from == null || to == null || _stationSeq == seq) return;
    _stationSeq = seq;
    bool old() => isClosed || seq != _planSeq;
    try {
      final net = _net = await sl<LoadMetro>()();
      if (old()) return;
      _publish();
      final rides = await sl<FindStationRides>()(from, boardingStations(net, from, to));
      if (old()) return;
      _stationRides = rides;
      _syncFeed();
      unawaited(_loadSchedules());
      _publish();
    } catch (_) {
      if (!old()) _stationSeq = -1;
    }
  }

  /// One request at a time: each takes the server seconds. Ones that fail are asked for again at the next change.
  Future<void> _loadSchedules() async {
    final seq = _planSeq, from = _start, to = _to, net = _net;
    if (_when == null || from == null || to == null) return;
    final ends = {
      if (_rides.isNotEmpty) '': to,
      if (_includeMetro && net != null)
        for (final id in {for (final r in _stationRides) r.stationId})
          if (net.station(id) case final s?) id: Place(name: s.name, lat: s.lat, lon: s.lon),
    }..removeWhere((id, _) => _schedules.containsKey(id));
    _schedules.addAll({for (final id in ends.keys) id: const []});
    for (final MapEntry(key: id, value: end) in ends.entries) {
      List<BetweenService>? found;
      try {
        found = await sl<FindScheduledBuses>()(from, end);
      } catch (_) {}
      if (isClosed || seq != _planSeq) return;
      if (found == null) {
        _schedules.remove(id);
        continue;
      }
      _schedules[id] = found;
      _publish();
    }
  }

  void _syncFeed() {
    final rides = [..._rides, if (_includeMetro) for (final r in _stationRides) r.ride];
    _feed.sync(routes: {for (final r in rides) ...r.routeIds}, etas: {
      for (final r in rides)
        for (final id in r.routeIds) ...{(r.board.id, id), (r.alight.id, id)},
    });
  }

  Future<Place?> _myLocation() async {
    final p = await sl<GetCurrentLocation>()();
    return p == null ? null : Place(name: _here, lat: p.lat, lon: p.lon);
  }

  void setSort(PlanSort s) {
    _sort = s;
    _options = sortOptions(_options, s);
    _journeys = sortJourneys(_journeys, s);
    _emit();
    _loadSegment();
  }

  /// Until something is selected, the best option is.
  void select(int index) {
    if (index < 0 || index >= _options.length) return;
    _picked = rideKey(_options[index].ride);
    _emit();
    _loadSegment();
  }

  int get _selected {
    final i = _options.indexWhere((o) => rideKey(o.ride) == _picked);
    return i < 0 ? 0 : i;
  }

  Journey? get _journey => _journeys.where((j) => j.key == _picked).firstOrNull ?? _journeys.firstOrNull;

  DateTime? _later(DateTime now) => _when?.isAfter(now) ?? false ? _when : null;

  void _publish() {
    final from = _start, to = _to;
    if (isClosed || _loading || from == null || to == null) return;
    final t = now(), buses = _feed.buses, when = _later(t), start = when ?? t;
    RideOption score(Ride r, String end) {
      final live = scoreRide(
        r,
        start.difference(t) > liveHorizon ? const [] : liveArrivals(_feed.etasAt(r.board.id, r.routeIds), buses, t),
        _feed.etasAt(r.alight.id, r.routeIds).map((k, v) => MapEntry(k, v.eta)),
        t,
        wait: start.difference(t).inSeconds,
      );
      if (when == null || live.bus != null) return live;
      return scheduleRide(r, _schedules[end] ?? const [], when, t) ?? live;
    }

    _options = sortOptions([for (final r in _rides) score(r, '')], _sort);
    _journeys = buildJourneys(
      rides: _options,
      stationRides: [
        if (_includeMetro) for (final r in _stationRides) (option: score(r.ride, r.stationId), stationId: r.stationId),
      ],
      net: _includeMetro ? _net : null,
      from: from,
      to: to,
      walkMaxMins: _walkMax,
      sort: _sort,
      now: t,
      start: start,
      keep: _picked,
    );
    _emit();
    _loadSegment();
  }

  Future<void> _loadSegment() async {
    final j = _journey;
    final r = j == null ? (_options.isEmpty ? null : _options[_selected].ride) : j.bus?.ride;
    if (r == null) return;
    final key = rideKey(r);
    final retryAt = _segmentRetryAt[key];
    if (_segments.containsKey(key) || (retryAt != null && now().isBefore(retryAt))) return;
    _segments[key] = const [];
    try {
      final route = await sl<GetRoute>()(r.routeId);
      final stops = [for (final s in route.stops) [s.lat, s.lon]];
      _segments[key] = sliceShape(route.shape.length > 1 ? route.shape : stops, r.board, r.alight);
      _emit();
    } catch (_) {
      _segments.remove(key);
      _segmentRetryAt[key] = now().add(const Duration(seconds: 30));
    }
  }

  void _emit() {
    if (isClosed) return;
    final i = _selected, start = _start;
    emit(PlanState(
      from: _from,
      to: _to,
      searching: _searching,
      places: _places,
      searchError: _searchError,
      loading: _loading,
      planned: _planned,
      noLocation: _noLocation,
      error: _error,
      options: _options,
      sort: _sort,
      selected: i,
      segment: i < _options.length ? _segments[rideKey(_options[i].ride)] ?? const [] : const [],
      journeys: _journeys,
      journey: _journey,
      includeMetro: _includeMetro,
      walkMaxMins: _walkMax,
      fromPos: start == null ? null : (lat: start.lat, lon: start.lon),
      segments: Map.of(_segments),
      when: _later(now()),
    ));
  }

  /// Follows the bus of [option], by default the selected journey's. Returns an error to show, or null.
  Future<String?> track({RideOption? option, int alertMins = 5}) async {
    final o = option ?? state.journey?.bus;
    if (o == null) return 'Pick a bus first';
    if (o.scheduled) return 'This bus is from the timetable, so it can\'t be tracked yet';
    final r = o.ride;
    var headsign = r.alight.name;
    try {
      headsign = (await sl<GetRoute>()(r.routeId)).to;
    } catch (_) {}
    try {
      await sl<TrackBus>()(TrackRequest(
        routeNo: r.routeNo,
        headsign: headsign,
        routeIds: r.routeIds,
        boardStop: r.board,
        vehicleKey: o.bus?.vehicleKey,
        serviceTag: r.tags.isEmpty ? serviceTagFromName(r.routeNo) : serviceTagFromTags(r.tags),
        alertMins: alertMins,
      ));
      return null;
    } catch (e) {
      return '$e';
    }
  }

  @override
  Future<void> close() {
    _debounce?.cancel();
    _feed.close();
    return super.close();
  }
}
