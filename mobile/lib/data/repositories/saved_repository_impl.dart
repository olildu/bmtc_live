import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../../domain/entities/entities.dart';
import '../../domain/entities/hail.dart';
import '../../domain/entities/saved.dart';
import '../../domain/repositories/saved_repository.dart';

const _key = 'saved';

class SavedRepositoryImpl implements SavedRepository {
  @override
  Future<Saved> load() async {
    const blank = Saved();
    try {
      final raw = (await SharedPreferences.getInstance()).getString(_key);
      if (raw == null) return blank;
      final j = jsonDecode(raw) as Map<String, dynamic>;
      return Saved(
        routes: {for (final r in j['routes'] as List? ?? const []) '$r'},
        routeTo: {for (final e in (j['routeTo'] as Map? ?? const {}).entries) '${e.key}': '${e.value}'},
        home: _place(j['home']),
        work: _place(j['work']),
        recents: [for (final p in j['recents'] as List? ?? const []) ?_place(p)],
        alertMins: j['alertMins'] as int? ?? blank.alertMins,
        walkMaxMins: j['walkMaxMins'] as int? ?? blank.walkMaxMins,
        includeMetro: j['includeMetro'] as bool? ?? blank.includeMetro,
        includeTwoBus: j['includeTwoBus'] as bool? ?? blank.includeTwoBus,
        onboarded: j['onboarded'] as bool? ?? blank.onboarded,
        planner: TripPlanner.values.asNameMap()[j['planner']] ?? blank.planner,
        walkSpeed: WalkSpeed.values.asNameMap()[j['walkSpeed']] ?? blank.walkSpeed,
        hail: HailKind.values.asNameMap()[j['hail']] ?? blank.hail,
        hailPrices: {
          for (final e in (j['hailPrices'] as Map? ?? const {}).entries)
            ?HailKind.values.asNameMap()[e.key]: [for (final v in e.value as List) (v as num).toDouble()],
        },
      );
    } catch (_) {
      // The app must start even when what it saved can't be read.
      return blank;
    }
  }

  @override
  Future<void> save(Saved s) async {
    await (await SharedPreferences.getInstance()).setString(
        _key,
        jsonEncode({
          'routes': s.routes.toList(),
          'routeTo': s.routeTo,
          'home': _json(s.home),
          'work': _json(s.work),
          'recents': s.recents.map(_json).toList(),
          'alertMins': s.alertMins,
          'walkMaxMins': s.walkMaxMins,
          'includeMetro': s.includeMetro,
          'includeTwoBus': s.includeTwoBus,
          'onboarded': s.onboarded,
          'planner': s.planner.name,
          'walkSpeed': s.walkSpeed.name,
          'hail': s.hail.name,
          'hailPrices': {for (final e in s.hailPrices.entries) e.key.name: e.value},
        }));
  }

  static Place? _place(Object? j) => j is Map
      ? Place(
          name: '${j['name']}',
          detail: '${j['detail'] ?? ''}',
          lat: (j['lat'] as num).toDouble(),
          lon: (j['lon'] as num).toDouble())
      : null;

  static Map<String, Object>? _json(Place? p) =>
      p == null ? null : {'name': p.name, 'detail': p.detail, 'lat': p.lat, 'lon': p.lon};
}
