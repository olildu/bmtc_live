import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';

import '../../core/di.dart';
import '../../core/failure.dart';
import '../../domain/entities/entities.dart';
import '../../domain/usecases/usecases.dart';

class RouteSearchState {
  const RouteSearchState({this.query = '', this.loading = false, this.results = const [], this.error});

  final String query;
  final bool loading;
  final List<RouteSummary> results;
  final Failure? error;
}

class RouteSearchCubit extends Cubit<RouteSearchState> {
  RouteSearchCubit() : super(const RouteSearchState());

  Timer? _debounce;
  int _seq = 0;

  void changed(String q) {
    _debounce?.cancel();
    _seq++;
    final t = q.trim();
    if (t.isEmpty) {
      emit(const RouteSearchState());
      return;
    }
    emit(RouteSearchState(query: t, loading: true, results: state.results));
    _debounce = Timer(const Duration(milliseconds: 300), () => _run(t));
  }

  /// The same search once more, after it failed.
  Future<void> retry() async {
    if (state.loading || state.query.isEmpty) return;
    emit(RouteSearchState(query: state.query, loading: true));
    await _run(state.query);
  }

  Future<void> _run(String q) async {
    final seq = ++_seq;
    try {
      final r = await sl<SearchRoutes>()(q);
      if (!isClosed && seq == _seq) emit(RouteSearchState(query: q, results: r));
    } catch (e) {
      final f = Failure.from(e);
      if (!isClosed && seq == _seq) emit(RouteSearchState(query: q, error: f));
    }
  }

  @override
  Future<void> close() {
    _debounce?.cancel();
    return super.close();
  }
}
