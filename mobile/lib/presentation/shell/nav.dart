import 'package:flutter/foundation.dart';

import '../../domain/entities/entities.dart';
import '../map/map_scene.dart';

enum AppTab { nearby, plan, routes, tracking }

/// A screen opened over a tab, on the same map.
sealed class AppView {
  const AppView();
}

class RouteRef extends AppView {
  const RouteRef(this.routeId, {this.busKey, this.stopId, this.no = '', this.to = ''});
  final String routeId;
  final String? busKey, stopId;
  final String no, to;
}

class StopRef extends AppView {
  const StopRef(this.stop);
  final Stop stop;
}

class StationRef extends AppView {
  const StationRef(this.id);
  final String id;
}

class TrainRef extends AppView {
  const TrainRef(this.id);
  final String id;
}

class TripRef extends AppView {
  const TripRef(this.key);
  final String key;
}

class Nav extends ChangeNotifier {
  final map = MapHost();
  AppTab _tab = AppTab.nearby;
  final _stack = <AppView>[];

  AppTab get tab => _tab;
  AppView? get top => _stack.lastOrNull;
  int get depth => _stack.length;

  /// Tapping the open tab goes back to its start.
  void go(AppTab t) {
    if (_tab == t && _stack.isEmpty) map.refit();
    _tab = t;
    _stack.clear();
    notifyListeners();
  }

  void push(AppView v) {
    _stack.add(v);
    notifyListeners();
  }

  void replace(AppView v) {
    if (_stack.isNotEmpty) _stack.removeLast();
    push(v);
  }

  void back() {
    if (_stack.isEmpty) return;
    _stack.removeLast();
    notifyListeners();
  }
}
