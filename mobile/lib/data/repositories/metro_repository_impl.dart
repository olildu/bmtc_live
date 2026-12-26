import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';

import '../../domain/logic/metro_logic.dart';
import '../../domain/repositories/metro_repository.dart';
import '../datasources/bmtc_api_remote.dart';
import '../models/metro_dto.dart';

class MetroRepositoryImpl implements MetroRepository {
  final BmtcApiRemote api;
  MetroRepositoryImpl(this.api);

  Future<MetroNetwork>? _net;
  bool _refreshed = false;

  /// The bundled timetable at once. The website's copy replaces it for later calls.
  @override
  Future<MetroNetwork> load() {
    final net = _net ??= rootBundle
        .loadString('assets/metro.json')
        .then((s) => MetroDto.fromJson(jsonDecode(s) as Map<String, dynamic>))
        .onError((Object e, StackTrace st) {
      // So that the next call reads it again.
      _net = null;
      Error.throwWithStackTrace(e, st);
    });
    if (!_refreshed) unawaited(_refresh());
    return net;
  }

  Future<void> _refresh() async {
    _refreshed = true;
    try {
      final fresh = MetroDto.fromJson(await api.get('/metro.json', const {}) as Map<String, dynamic>);
      _net = Future.value(fresh);
    } catch (_) {
      _refreshed = false;
    }
  }
}
