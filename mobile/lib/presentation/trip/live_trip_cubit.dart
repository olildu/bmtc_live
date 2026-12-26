import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';

import '../../core/di.dart';
import '../../domain/entities/live_trip.dart';
import '../../domain/usecases/usecases.dart';

/// The running trip, null when there is none.
class LiveTripCubit extends Cubit<LiveTrip?> {
  LiveTripCubit() : this._(sl<WatchTrip>());
  LiveTripCubit._(this._watch) : super(_watch.current) {
    _sub = _watch().listen(emit);
  }

  final WatchTrip _watch;
  late final StreamSubscription<LiveTrip?> _sub;

  TripStart? get trip => _watch.trip;
  bool get timedOut => _watch.timedOut;
  Future<void> end() => sl<StopTrip>()();
  void answer(bool yes) => sl<AnswerOnBus>()(yes);
  void choose(String vehicleKey) => sl<ChooseTripBus>()(vehicleKey);

  @override
  Future<void> close() {
    _sub.cancel();
    return super.close();
  }
}
