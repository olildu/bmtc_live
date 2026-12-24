import 'dart:io';

import 'package:flutter/services.dart';

import '../../core/geo.dart';
import '../../domain/entities/hail.dart';
import '../../domain/repositories/journey_repository.dart';

/// What Rapido asks right now, read off its booking page. It has no public way to ask, so this can stop working any day:
/// then there is no price, and the usual one is shown.
class RapidoPrices implements HailPrices {
  static const _links = MethodChannel('bmtc_live/links');
  static const _fresh = Duration(minutes: 5);
  final _known = <String, (DateTime, Map<HailKind, HailPrice>)>{};

  @override
  Future<HailPrice?> now(HailKind kind, LatLon from, LatLon to) async {
    if (!Platform.isIOS) return null;
    final url = rapidoLink(from, to), known = _known[url];
    if (known != null && DateTime.now().difference(known.$1) < _fresh) return known.$2[kind];
    final text = await _links.invokeMethod<String>('rapido', url);
    if (text == null) return null;
    final found = readRapido(text);
    if (found.isNotEmpty) _known[url] = (DateTime.now(), found);
    return found[kind];
  }
}

/// The lines "Bike Direct", "₹ 65 - ₹ 76".
Map<HailKind, HailPrice> readRapido(String page) {
  HailPrice? after(String name) {
    final m = RegExp('^\\s*$name[^\\n₹]*\\n?\\s*₹\\s*(\\d+)(?:\\s*-\\s*₹\\s*(\\d+))?', multiLine: true).firstMatch(page);
    if (m == null) return null;
    final low = int.parse(m[1]!);
    return (low: low, high: m[2] == null ? low : int.parse(m[2]!));
  }

  return {HailKind.bike: ?after('Bike'), HailKind.auto: ?after('Auto')};
}
