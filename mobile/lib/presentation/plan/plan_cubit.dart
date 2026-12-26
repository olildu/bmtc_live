import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../core/di.dart';
import '../../core/failure.dart';
import '../../core/theme.dart';
import '../../domain/entities/entities.dart';
import '../../domain/entities/hail.dart';
import '../../domain/logic/hail_logic.dart';
import '../../domain/entities/journey.dart';
import '../../domain/entities/timetable.dart';
import '../../domain/entities/trip.dart';
import '../../domain/logic/journey_logic.dart';
import '../../domain/logic/live_logic.dart';
import '../../domain/logic/metro_logic.dart';
import '../../domain/logic/plan_logic.dart';
import '../../domain/logic/trip_logic.dart';
import '../../domain/repositories/journey_repository.dart';
import '../../domain/usecases/usecases.dart';
import '../access.dart';
import '../live_feed.dart';
import '../saved_cubit.dart';

const _here = 'My location';

/// The shortest trip, straight, where part of it by bike is looked for, and the longest to offer all the way.
const _hailTripM = 4500.0, _wholeM = 40000.0;
const _roadRetry = Duration(seconds: 30);
const _hailStale = Duration(minutes: 5), _hailRetry = Duration(minutes: 1);

/// Live buses trickle in for a few seconds after a plan; until then a trip without one says nothing.
const _settle = Duration(seconds: 6);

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
    this.mapped,
    this.includeMetro = true,
    this.walkMaxMins = 15,
    this.fromPos,
    this.segments = const {},
    this.when,
    this.closer = const [],
    this.includeTwoBus = false,
    this.whole,
    this.twoBusHidden = 0,
    this.twoBusOnly = false,
    this.settled = false,
  });

  /// Null means my location.
  final Place? from;
  final Place? to;
  final bool searching;
  final List<Place> places;
  final Failure? searchError;
  final bool loading;

  /// [options] and [journeys] are the answer for [from] and [to]. Journeys by bus and metro can still join them.
  final bool planned;

  /// [error] says why.
  final bool noLocation;
  final Failure? error;
  final List<RideOption> options;
  final PlanSort sort;

  /// Index into [options]. It moves with the ride when live times reorder them.
  final int selected;

  /// The ridden part of the selected route, as lat, lon points.
  final List<List<double>> segment;

  /// Every way there: buses, the metro, and both in any order. Sorted by [sort], without a bus to catch last.
  final List<Journey> journeys;

  /// The selected one of [journeys]; the best until one is picked.
  final Journey? journey;

  /// The first of [journeys] once its roads are loaded, and until then the one the map showed before it.
  final Journey? mapped;
  final bool includeMetro;

  /// The longest walk to the first stop. It hides journeys, not [options].
  final int walkMaxMins;

  /// Where [from] is, once known.
  final LatLon? fromPos;

  /// The ridden road of bus rides by [rideKey]: empty while it loads, straight when it could not be loaded.
  final Map<String, List<List<double>>> segments;

  /// When to set off. Null is now.
  final DateTime? when;

  /// Ways that stop short of [to], the closest first.
  final List<Journey> closer;
  /// By bike or auto from door to door.
  final HailPart? whole;
  final bool includeTwoBus;

  /// Journeys left out because they take two or more buses.
  final int twoBusHidden;

  /// Two-bus journeys are in [journeys] although they are switched off, because nothing else can be caught.
  final bool twoBusOnly;

  /// Live buses have had time to report.
  final bool settled;

  RideOption? get option => selected < options.length ? options[selected] : null;
}

class PlanCubit extends Cubit<PlanState> {
  PlanCubit({this.now = DateTime.now}) : super(const PlanState()) {
    _feed = LiveFeed(_publish);
    if (sl.isRegistered<SavedCubit>()) {
      final saved = sl<SavedCubit>().state;
      _includeMetro = saved.includeMetro;
      _walkMax = saved.walkMaxMins;
      _includeTwoBus = saved.includeTwoBus;
      _hail = saved.hail;
      emit(PlanState(includeMetro: _includeMetro, walkMaxMins: _walkMax, includeTwoBus: _includeTwoBus));
    }
  }

  final DateTime Function() now;
  late final LiveFeed _feed;
  Place? _from, _to;
  List<Place> _places = const [];
  bool _searching = false, _loading = false, _planned = false, _noLocation = false;
  String? _picked;
  Failure? _searchError, _error;
  String _query = '';
  List<Ride> _rides = const [];
  List<RideOption> _options = const [];
  List<StationRide> _stationRides = const [];
  List<TripPlan> _plans = const [];

  /// The planner's answer for leaving at [_when] instead.
  List<TripPlan>? _laterPlans;
  DateTime? _laterFor;
  List<Journey> _journeys = const [], _closer = const [];
  int _twoBusHidden = 0;
  bool _twoBusOnly = false, _includeTwoBus = false, _settled = false;
  Timer? _settling;
  MetroNetwork? _net;
  Place? _start;
  DateTime? _when;

  /// Timetabled buses to the destination (under '') and to metro stations (under their IDs), for leaving later.
  final _schedules = <String, List<BetweenService>>{};

  /// Published times of the trips' buses, by [rideKey], for the ones nobody has seen live yet.
  final _rideTimes = <String, List<(int, int)>>{};
  bool _includeMetro = true;

  /// Trips with a bike or auto at one end, for the time in [_hailAt], and the ride all the way.
  HailKind _hail = HailKind.off;
  List<TripPlan> _hailPlans = const [];
  DateTime? _hailAt;
  HailPart? _whole;
  int _walkMax = 15;

  /// The plan whose rides to metro stations were asked for.
  int _stationSeq = -1;
  PlanSort _sort = PlanSort.fastest;
  final _segments = <String, List<List<double>>>{};
  final _segmentRetryAt = <String, DateTime>{};
  Journey? _mapped;
  Timer? _debounce;
  int _searchSeq = 0, _planSeq = 0;

  void search(String q) {
    _debounce?.cancel();
    final seq = ++_searchSeq, t = _query = q.trim();
    _searchError = null;
    _searching = t.isNotEmpty;
    if (t.isEmpty) _places = const [];
    _emit();
    if (t.isEmpty) return;
    _debounce = Timer(const Duration(milliseconds: 300), () async {
      List<Place> found = const [];
      Failure? error;
      try {
        found = await sl<SearchPlaces>()(t);
      } catch (e) {
        error = Failure.from(e);
      }
      if (isClosed || seq != _searchSeq) return;
      _places = found;
      _searchError = error;
      _searching = false;
      _emit();
    });
  }

  /// The same search once more, after it failed.
  void searchAgain() {
    if (!_searching) search(_query);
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
      final seq = _planSeq;
      Place? me;
      Failure? why;
      try {
        me = await _myLocation();
      } catch (e) {
        why = Failure.from(e);
      }
      if (me == null) why ??= await locationFailure();
      if (isClosed || seq != _planSeq) return;
      if (me == null) {
        _noLocation = true;
        _error = why;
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

  void setIncludeTwoBus(bool on) {
    _includeTwoBus = on;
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
    unawaited(_loadLater());
    unawaited(_loadHail());
    _emit();
    _publish();
  }

  void setHail(HailKind k) {
    _hail = k;
    _hailAt = null;
    _hailPlans = const [];
    unawaited(_loadHail());
    _publish();
  }

  void selectJourney(String key) {
    if (!_journeys.any((j) => j.key == key) && !_closer.any((j) => j.key == key)) return;
    _picked = key;
    _emit();
    _loadSegment();
  }

  Future<void> plan() async {
    final seq = ++_planSeq, to = _to;
    _rides = const [];
    _stationRides = const [];
    _plans = const [];
    _laterPlans = null;
    _laterFor = null;
    _hailPlans = const [];
    _hailAt = null;
    _whole = null;
    _journeys = _closer = const [];
    _mapped = null;
    _twoBusHidden = 0;
    _twoBusOnly = _settled = false;
    _settling?.cancel();
    _start = null;
    _schedules.clear();
    _options = const [];
    _picked = null;
    _error = null;
    _planned = _noLocation = false;
    _loading = to != null;
    _feed.sync(routes: const {}, etas: const {});
    _emit();
    if (to == null) return;
    try {
      final from = _from ?? await _myLocation();
      if (isClosed || seq != _planSeq) return;
      if (from == null) {
        final why = await locationFailure();
        if (isClosed || seq != _planSeq) return;
        _loading = false;
        _noLocation = true;
        _error = why;
        _emit();
        return;
      }
      _start = from;
      _emit();
      unawaited(_loadMetro());
      unawaited(_loadDirect());
      final found = await sl<FindTrips>()(from, to);
      if (isClosed || seq != _planSeq) return;
      _rides = _merge(found.rides, _rides);
      _plans = found.plans;
      _planned = true;
      _loading = false;
      _settling = Timer(_settle, () {
        _settled = true;
        _publish();
      });
      _syncFeed();
      unawaited(_loadSchedules());
      unawaited(_loadLater());
      unawaited(_loadHail());
      unawaited(_loadRideTimes(found.plans));
      _publish();
    } catch (e) {
      if (isClosed || seq != _planSeq) return;
      _loading = false;
      _error = Failure.from(e);
      _syncFeed();
      _emit();
      _publish();
    }
  }

  static List<Ride> _merge(List<Ride> first, List<Ride> more) {
    final seen = {for (final r in first) r.routeNo};
    return [...first, for (final r in more) if (seen.add(r.routeNo)) r];
  }

  /// Buses the planner missed join the list when they come. Without them the plan still stands.
  Future<void> _loadDirect() async {
    final seq = _planSeq, from = _start, to = _to;
    if (from == null || to == null) return;
    try {
      final rides = await sl<FindDirectRides>()(from, to);
      if (isClosed || seq != _planSeq || rides.isEmpty) return;
      _rides = _merge(_rides, rides);
      _syncFeed();
      _publish();
    } catch (_) {}
  }

  /// Trips of several rides for leaving later, with the planner's own times for then.
  Future<void> _loadLater() async {
    final seq = _planSeq, from = _start, to = _to, when = _when;
    if (when == null) {
      _laterPlans = null;
      _laterFor = null;
      _syncFeed();
      return;
    }
    if (!_planned || from == null || to == null || _laterFor == when) return;
    _laterFor = when;
    try {
      final found = await sl<FindTrips>()(from, to, at: when);
      if (isClosed || seq != _planSeq || _laterFor != when) return;
      _laterPlans = found.plans;
      _syncFeed();
      _publish();
    } catch (_) {
      if (_laterFor == when) _laterFor = null;
    }
  }

  /// Worked out again when it has got old: a bike is booked for now, not for when the page was opened.
  /// Sooner when the listed one is [lost]: its bus has gone.
  Future<void> _loadHail({bool lost = false}) async {
    final seq = _planSeq, from = _start, to = _to, at = _later(now()) ?? now(), kind = _hail;
    if (kind == HailKind.off || !_planned || from == null || to == null || !sl.isRegistered<FindHailTrips>()) return;
    if (_hailAt != null && _hailAt!.difference(at).inSeconds.abs() < (lost ? _hailRetry : _hailStale).inSeconds) return;
    if (distanceM(from.lat, from.lon, to.lat, to.lon) < _hailTripM) return;
    _hailAt = at;
    try {
      final found = await sl<FindHailTrips>()(from, to, kind, at: at);
      if (isClosed || seq != _planSeq || kind != _hail || _hailAt != at) return;
      _hailPlans = found;
      _syncFeed();
      unawaited(_loadRideTimes(found));
      _publish();
    } catch (_) {}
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

  /// Without them an unseen bus gets a guessed wait.
  Future<void> _loadRideTimes(List<TripPlan> plans) async {
    final rides = {for (final p in plans) for (final r in p.rides) rideKey(r): r}..removeWhere((k, _) => _rideTimes.containsKey(k));
    if (rides.isEmpty) return;
    final some = rides.entries.take(40).toList();
    try {
      final found = await sl<FindRideTimes>()([for (final e in some) e.value]);
      if (isClosed) return;
      for (final (i, l) in found.indexed) {
        if (i < some.length) _rideTimes[some[i].key] = l;
      }
      _publish();
    } catch (_) {}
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
    final rides = [..._rides, if (_includeMetro) for (final r in _stationRides) r.ride, for (final p in _laterPlans ?? _plans) ...p.rides, for (final p in _hailPlans) ...p.rides];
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

  Journey? get _journey => [..._journeys, ..._closer].where((j) => j.key == _picked).firstOrNull ?? _journeys.firstOrNull;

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
    Journey? plan(TripPlan p) => scorePlan(
          p,
          from: from,
          to: to,
          net: _includeMetro ? _net : null,
          arrivals: (r) => liveArrivals(_feed.etasAt(r.board.id, r.routeIds), buses, t),
          drops: (r) => _feed.etasAt(r.alight.id, r.routeIds).map((k, v) => MapEntry(k, v.eta)),
          timetable: (r) => _rideTimes[rideKey(r)] ?? const [],
          now: t,
          start: when,
        );
    final scored = [for (final p in _laterPlans ?? _plans) ?plan(p)];
    _closer = [for (final j in scored) if (j.remainingM != null && j.arriveAt != null) j];
    var all = buildJourneys(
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
      trips: [for (final j in scored) if (j.remainingM == null) j],
    );
    final far = distanceM(from.lat, from.lon, to.lat, to.lon);
    final whole = _hail == HailKind.off || far * hailDetour < hailMinM ? null : HailPart.over(_hail, far, start);
    _whole = far > _wholeM ? null : whole;
    if (whole != null) {
      final shown = _journeys.where((j) => j.hailStart != null || j.hailEnd != null).firstOrNull;
      final best = bestHail([for (final p in _hailPlans) ?plan(p)], all, startIn: start.difference(t).inSeconds, shown: shown?.key);
      final picked = shown != null && shown.key == _picked && best?.key != _picked ? shown : null;
      all = sortJourneys([...all, ?best, ?picked], _sort);
      unawaited(_loadHail(lost: best == null || (shown != null && best.key != shown.key)));
    }
    // The one with a bike is listed whatever it rides, and is no reason to hide the others.
    bool bike(Journey j) => j.hailStart != null || j.hailEnd != null;
    final two = all.where((j) => j.kind == TripKind.transfer && !bike(j));
    _twoBusOnly = !_includeTwoBus && _settled && two.any((j) => j.arriveAt != null) && !all.any((j) => j.kind != TripKind.transfer && !bike(j) && j.arriveAt != null);
    final hide = !_includeTwoBus && !_twoBusOnly;
    _twoBusHidden = hide ? two.length : 0;
    _journeys = hide ? [for (final j in all) if (j.kind != TripKind.transfer || bike(j) || j.key == _picked) j] : all;
    _emit();
    _loadSegment();
  }

  /// The roads of the selected journey, and of the first one, which the map shows.
  Future<void> _loadSegment() async {
    final j = _journey;
    final rides = j == null
        ? [if (_options.isNotEmpty) _options[_selected].ride]
        : [for (final x in {j, ?_journeys.firstOrNull}) for (final g in x.segs) if (g is BusSeg) g.option.ride];
    await Future.wait(rides.map(_loadRoad));
  }

  Future<void> _loadRoad(Ride r) async {
    final key = rideKey(r);
    final retryAt = _segmentRetryAt[key];
    if (retryAt == null ? _segments.containsKey(key) : now().isBefore(retryAt)) return;
    if (retryAt != null) _segmentRetryAt[key] = now().add(_roadRetry);
    _segments[key] ??= const [];
    final straight = [[r.board.lat, r.board.lon], [r.alight.lat, r.alight.lon]];
    try {
      final route = await sl<GetRoute>()(r.routeId);
      final stops = [for (final s in route.stops) [s.lat, s.lon]];
      final road = sliceShape(route.shape.length > 1 ? route.shape : stops, r.board, r.alight);
      _segments[key] = road.length > 1 ? road : straight;
      _segmentRetryAt.remove(key);
    } catch (_) {
      _segments[key] = straight;
      _segmentRetryAt[key] = now().add(_roadRetry);
    }
    _emit();
  }

  bool _roadsReady(Journey j) => j.segs.every((g) => g is! BusSeg || (_segments[rideKey(g.option.ride)]?.isNotEmpty ?? false));

  void _emit() {
    if (isClosed) return;
    final i = _selected, start = _start, first = _journeys.firstOrNull;
    if (first == null || _roadsReady(first)) _mapped = first;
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
      mapped: _mapped,
      includeMetro: _includeMetro,
      walkMaxMins: _walkMax,
      fromPos: start == null ? null : (lat: start.lat, lon: start.lon),
      segments: Map.of(_segments),
      when: _later(now()),
      closer: _closer,
      whole: _whole,
      includeTwoBus: _includeTwoBus,
      twoBusHidden: _twoBusHidden,
      twoBusOnly: _twoBusOnly,
      settled: _settled || _later(now()) != null,
    ));
  }

  /// Follows the bus of [option], by default the selected journey's. Returns what went wrong, or null.
  Future<Failure?> track({RideOption? option, int alertMins = 5}) async {
    final o = option ?? state.journey?.trackable ?? state.journey?.bus;
    if (o == null) return const Failure.of(FailureKind.notNow, message: 'Pick a bus first');
    if (o.scheduled && o.seen == null) return const Failure.of(FailureKind.notNow, message: "This bus is from the timetable, so it can't be tracked yet");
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
        vehicleKey: o.seen?.vehicleKey,
        serviceTag: r.tags.isEmpty ? serviceTagFromName(r.routeNo) : serviceTagFromTags(r.tags),
        alertMins: alertMins,
      ));
      return null;
    } catch (e) {
      return Failure.from(e);
    }
  }

  @override
  Future<void> close() {
    _debounce?.cancel();
    _settling?.cancel();
    _feed.close();
    return super.close();
  }
}
