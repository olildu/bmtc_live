import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';

import '../../core/di.dart';
import '../../domain/entities/entities.dart';
import '../../domain/usecases/usecases.dart';

class TrackingCubit extends Cubit<List<TrackedBus>> {
  TrackingCubit() : super(List.of(sl<WatchTrackedBuses>().current)) {
    _sub = sl<WatchTrackedBuses>()().listen((l) => emit(List.of(l)));
  }

  late final StreamSubscription<List<TrackedBus>> _sub;

  Future<void> stop(String id) => sl<UntrackBus>()(id);

  @override
  Future<void> close() {
    _sub.cancel();
    return super.close();
  }
}
