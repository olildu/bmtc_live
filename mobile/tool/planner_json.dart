import 'dart:convert';

import 'package:bmtc_live/core/geo.dart';
import 'package:bmtc_live/data/models/metro_dto.dart';
import 'package:bmtc_live/data/planner/planner_engine.dart';
import 'package:bmtc_live/data/planner/timetable_data.dart';
import 'package:bmtc_live/domain/entities/entities.dart';
import 'package:bmtc_live/domain/entities/hail.dart';
import 'package:bmtc_live/domain/entities/metro.dart';
import 'package:bmtc_live/domain/logic/journey_logic.dart';
import 'package:bmtc_live/domain/logic/own_planner.dart';

/// Below and above these a bike or auto is not looked for, as in the app (plan_cubit.dart).
const _hailTripM = 4500.0, _wholeM = 40000.0;

/// The planner with questions and answers as JSON. Times are milliseconds since 1970.
class PlannerJson {
  final PlannerEngine engine; final MetroNetwork net;
  PlannerJson(this.engine, this.net);

  factory PlannerJson.load(String timetable, String metro) {
    final net = MetroDto.fromJson(jsonDecode(metro) as Map<String, dynamic>);
    return PlannerJson(PlannerEngine(TimetableData.fromJson(jsonDecode(timetable) as Map<String, dynamic>, net), net), net);
  }

  /// `{from: [lat, lon], to: [lat, lon], at, hail: bike|auto, only: hail}`
  String ask(String question) {
    final q = jsonDecode(question) as Map<String, dynamic>;
    PlannerPoint point(Object? p) => (lat: ((p as List)[0] as num).toDouble(), lon: (p[1] as num).toDouble());
    final from = point(q['from']), to = point(q['to']), at = DateTime.fromMillisecondsSinceEpoch((q['at'] as num).toInt());
    final kind = HailKind.values.asNameMap()[q['hail']] ?? HailKind.off, far = distanceM(from.lat, from.lon, to.lat, to.lon);
    final bike = kind != HailKind.off;
    return jsonEncode({
      if (q['only'] != 'hail') ...{
        'trips': [for (final t in engine.plan(from, to, at)) _trip(t)],
        'direct': [for (final b in engine.direct(from, to, at)) _bus(b)],
        'stations': {
          for (final s in boardingStations(net, Place(name: '', lat: from.lat, lon: from.lon), Place(name: '', lat: to.lat, lon: to.lon)))
            s.id: [for (final b in engine.direct(from, (lat: s.lat, lon: s.lon), at)) _bus(b)],
        },
      },
      'hail': [if (bike && far >= _hailTripM) for (final t in engine.withHail(from, to, at, kind)) _trip(t)],
      'whole': bike && far * hailDetour >= hailMinM && far <= _wholeM ? _hail(HailPart.over(kind, far, at)) : null,
    });
  }

  static Map<String, Object?> _trip(PlannerTrip t) => {
        'legs': [for (final l in t.legs) switch (l) { PlannerBus() => _bus(l), PlannerMetro() => _metro(l) }],
        'arr': t.arriveAt.millisecondsSinceEpoch,
        'walkM': t.walkM,
        'remainingM': ?t.remainingM,
        'hailStart': ?_hail(t.hailStart),
        'hailEnd': ?_hail(t.hailEnd),
      };

  static Map<String, Object?> _bus(PlannerBus b) => {
        'route': b.route,
        'headsign': b.headsign,
        'board': _stop(b.board),
        'alight': _stop(b.alight),
        'stops': b.stops,
        'fare': b.fare,
        if (b.fareAbout) 'about': true,
        'dep': b.dep.millisecondsSinceEpoch,
        'arr': b.arr.millisecondsSinceEpoch,
      };

  static Map<String, Object?> _metro(PlannerMetro m) =>
      {'from': m.from.id, 'to': m.to.id, 'dep': m.dep.millisecondsSinceEpoch, 'arr': m.arr.millisecondsSinceEpoch};

  static List<Object> _stop(PlannerStop s) => [s.index, s.name, s.lat, s.lon];

  static Map<String, Object>? _hail(HailPart? h) => h == null
      ? null
      : {'kind': h.kind.name, 'km': h.km, 'wait': h.waitSecs, 'ride': h.rideSecs, 'secs': h.secs, 'fare': h.fare, 'low': h.low, 'high': h.high};
}
