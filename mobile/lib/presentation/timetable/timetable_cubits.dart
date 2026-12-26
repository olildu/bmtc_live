import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../core/di.dart';
import '../../core/failure.dart';
import '../../core/ist.dart';
import '../../domain/entities/entities.dart';
import '../../domain/entities/timetable.dart';
import '../../domain/logic/timetable_logic.dart';
import '../../domain/usecases/usecases.dart';
import '../access.dart';

const _tick = Duration(seconds: 30);

@immutable
class TimetableState {
  const TimetableState({this.loading = true, this.error, this.stopName, this.times = const [], this.nextIndex = -1});
  final bool loading;
  final Failure? error;

  /// The timetable's stop that [times] are for.
  final String? stopName;

  /// HH:MM, with trips after midnight last.
  final List<String> times;

  /// Index into [times], or -1 once the last bus has gone.
  final int nextIndex;
}

class TimetableCubit extends Cubit<TimetableState> {
  TimetableCubit({required this.routeNo, required this.to, this.stop, this.now = DateTime.now})
      : super(const TimetableState());

  final String routeNo, to;
  final Stop? stop;
  final DateTime Function() now;
  Timer? _timer;
  bool _busy = false;

  Future<void> load() async {
    if (_busy) return;
    _busy = true;
    emit(const TimetableState());
    try {
      final service = pickService(await sl<FindTimetables>()(routeNo), routeNo, to);
      if (isClosed) return;
      if (service == null) {
        return emit(TimetableState(
            loading: false,
            error: Failure.of(FailureKind.nothing, title: 'No published times', message: 'BMTC lists no times for $routeNo.')));
      }
      final day = await sl<GetTimetable>()(service.key);
      if (isClosed) return;
      final i = stopIndex(day, stop), times = sortTimes([for (final t in day.trips) ?t[i]]);
      void show() => emit(TimetableState(
          loading: false,
          stopName: day.stops[i].name,
          times: times.map(minutesClock).toList(),
          nextIndex: nextTime(times, now())));
      show();
      _timer?.cancel();
      _timer = Timer.periodic(_tick, (_) {
        if (nextTime(times, now()) != state.nextIndex) show();
      });
    } catch (e) {
      final f = Failure.from(e);
      if (!isClosed) emit(TimetableState(loading: false, error: f));
    } finally {
      _busy = false;
    }
  }

  @override
  Future<void> close() {
    _timer?.cancel();
    return super.close();
  }
}

@immutable
class NightState {
  const NightState({this.loading = true, this.error, this.buses = const []});
  final bool loading;
  final Failure? error;
  final List<NightBus> buses;
}

class NightCubit extends Cubit<NightState> {
  NightCubit() : super(const NightState());
  bool _busy = false;

  Future<void> load() async {
    if (_busy) return;
    _busy = true;
    emit(const NightState());
    try {
      final buses = await sl<GetNightBuses>()();
      if (!isClosed) emit(NightState(loading: false, buses: buses));
    } catch (e) {
      final f = Failure.from(e);
      if (!isClosed) emit(NightState(loading: false, error: f));
    } finally {
      _busy = false;
    }
  }
}

@immutable
class BetweenState {
  const BetweenState({this.from, this.to, this.loading = false, this.error, this.buses = const []});

  /// Null means my location.
  final Place? from;
  final Place? to;
  final bool loading;
  final Failure? error;
  final List<BetweenBus> buses;
}

class BetweenCubit extends Cubit<BetweenState> {
  BetweenCubit({this.now = DateTime.now}) : super(const BetweenState());

  final DateTime Function() now;
  Timer? _timer;
  int _seq = 0;

  Future<void> setFrom(Place? p) => _load(p, state.to);
  Future<void> setTo(Place p) => _load(state.from, p);

  Future<void> _load(Place? from, Place? to) async {
    final seq = ++_seq;
    _timer?.cancel();
    emit(BetweenState(from: from, to: to, loading: to != null));
    if (to == null) return;
    bool old() => isClosed || seq != _seq;
    void fail(Failure e) => emit(BetweenState(from: from, to: to, error: e));
    try {
      var start = from;
      if (start == null) {
        final me = await sl<GetCurrentLocation>()();
        if (old()) return;
        if (me == null) {
          final why = await locationFailure();
          return old() ? null : fail(why);
        }
        start = Place(name: 'My location', lat: me.lat, lon: me.lon);
      }
      final found = await sl<FindScheduledBuses>()(start, to);
      if (old()) return;
      void show() => emit(BetweenState(from: from, to: to, buses: betweenBuses(found, now())));
      show();
      _timer = Timer.periodic(_tick, (_) => show());
    } catch (e) {
      final f = Failure.from(e);
      if (!old()) fail(f);
    }
  }

  @override
  Future<void> close() {
    _timer?.cancel();
    return super.close();
  }
}
