import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';

import '../core/di.dart';
import '../domain/entities/entities.dart';
import '../domain/entities/saved.dart';
import '../domain/usecases/usecases.dart';

/// Every change is written to the phone at once.
class SavedCubit extends Cubit<Saved> {
  SavedCubit(super.saved);

  void _set(Saved s) {
    emit(s);
    unawaited(sl<StoreSaved>()(s));
  }

  void toggleRoute(String no) =>
      _set(state.copyWith(routes: state.routes.contains(no) ? ({...state.routes}..remove(no)) : {...state.routes, no}));

  void setHome(Place? p) => _set(state.copyWith(home: () => p));
  void setWork(Place? p) => _set(state.copyWith(work: () => p));

  /// Newest first, each place once.
  void addRecent(Place p) => _set(state.copyWith(recents: [
        p,
        ...state.recents.where((r) => r.name != p.name || r.lat != p.lat || r.lon != p.lon),
      ].take(maxRecents).toList()));

  void setAlertMins(int m) => _set(state.copyWith(alertMins: m));
  void setWalkMax(int m) => _set(state.copyWith(walkMaxMins: m));
  void setIncludeMetro(bool on) => _set(state.copyWith(includeMetro: on));
  void setIncludeTwoBus(bool on) => _set(state.copyWith(includeTwoBus: on));
  void setOnboarded() => _set(state.copyWith(onboarded: true));
}
