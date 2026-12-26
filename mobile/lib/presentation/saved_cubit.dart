import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';

import '../core/di.dart';
import '../core/failure.dart';
import '../core/walking.dart';
import '../domain/entities/entities.dart';
import '../domain/entities/hail.dart';
import '../domain/entities/saved.dart';
import '../domain/usecases/usecases.dart';

/// Every change is written to the phone at once.
class SavedCubit extends Cubit<Saved> {
  SavedCubit(super.saved) {
    walkPace = state.walkSpeed.pace;
    hailSeen = state.hailPrices;
  }

  void _set(Saved s) {
    emit(s);
    unawaited(sl<StoreSaved>()(s).catchError((Object e) {
      Failure.from(e);
    }));
  }

  /// Saves or removes a route number. [to] is where the direction it was saved from is headed.
  void toggleRoute(String no, {String? to}) => state.routes.contains(no)
      ? _set(state.copyWith(routes: {...state.routes}..remove(no), routeTo: {...state.routeTo}..remove(no)))
      : _set(state.copyWith(routes: {...state.routes, no}, routeTo: {...state.routeTo, no: ?to}));

  void setRouteTo(String no, String to) => _set(state.copyWith(routeTo: {...state.routeTo, no: to}));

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
  void setPlanner(TripPlanner p) => _set(state.copyWith(planner: p));
  void setWalkSpeed(WalkSpeed s) {
    walkPace = s.pace;
    _set(state.copyWith(walkSpeed: s));
  }

  void setHail(HailKind k) => _set(state.copyWith(hail: k));

  /// What an app asked for [p]. False when that can't be right.
  bool addHailPrice(HailPart p, num price) {
    final share = p.shareOf(price);
    if (share == null) return false;
    final all = [...?state.hailPrices[p.kind], share];
    hailSeen = {...state.hailPrices, p.kind: all.sublist(all.length > maxHailSeen ? all.length - maxHailSeen : 0)};
    _set(state.copyWith(hailPrices: hailSeen));
    return true;
  }

  void setOnboarded() => _set(state.copyWith(onboarded: true));
}
