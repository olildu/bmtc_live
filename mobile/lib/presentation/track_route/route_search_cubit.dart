import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';

import '../../core/di.dart';
import '../../domain/entities/entities.dart';
import '../../domain/usecases/usecases.dart';

class RouteSearchState {
  const RouteSearchState({this.query = '', this.loading = false, this.results = const [], this.error});

  final String query;
  final bool loading;
  final List<RouteSummary> results;
  final String? error;
}

class RouteSearchCubit extends Cubit<RouteSearchState> {
  RouteSearchCubit() : super(const RouteSearchState());

  Timer? _debounce;
  int _seq = 0;

  void changed(String q) {
    _debounce?.cancel();
    final t = q.trim();
    if (t.isEmpty) {
      emit(const RouteSearchState());
      return;
    }
    emit(RouteSearchState(query: t, loading: true, results: state.results));
    _debounce = Timer(const Duration(milliseconds: 300), () => _run(t));
  }

  Future<void> _run(String q) async {
    final seq = ++_seq;
    try {
      final r = await sl<SearchRoutes>()(q);
      if (seq == _seq) emit(RouteSearchState(query: q, results: r));
    } catch (e) {
      if (seq == _seq) emit(RouteSearchState(query: q, error: e.toString()));
    }
  }

  @override
  Future<void> close() {
    _debounce?.cancel();
    return super.close();
  }
}
