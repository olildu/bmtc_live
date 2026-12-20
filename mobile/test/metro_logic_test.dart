import 'dart:convert';
import 'dart:io';

import 'package:bmtc_live/core/geo.dart';
import 'package:bmtc_live/core/ist.dart';
import 'package:bmtc_live/data/models/metro_dto.dart';
import 'package:bmtc_live/domain/entities/metro.dart';
import 'package:flutter_test/flutter_test.dart';

/// The expected numbers come from the website's own functions (public/index.html) run in node on the same metro.json
/// at the same instants. Take them again when the timetable changes.
void main() {
  final net = MetroDto.fromJson(jsonDecode(File('assets/metro.json').readAsStringSync()) as Map<String, dynamic>);
  final weekday = DateTime.parse('2026-12-22T09:00:00+05:30');
  int secs(DateTime t) => t.millisecondsSinceEpoch ~/ 1000;

  test('days follow the calendar in India', () {
    expect(net.serviceOn(weekday), 'weekday');
    expect(net.serviceOn(DateTime.parse('2026-12-21T09:00:00+05:30')), 'monday');
    expect(net.serviceOn(DateTime.parse('2026-12-20T00:30:00+05:30')), 'sunday');
    expect(net.serviceOn(DateTime.parse('2026-12-19T23:30:00+05:30')), 'weekday');
    expect(net.serviceOn(DateTime.parse('2026-12-25T09:00:00+05:30')), 'holiday');
    expect((istClock(weekday), istClock(istMidnight(weekday, 1))), ('09:00', '00:00'));
  });

  test('trains are where the website puts them', () {
    for (final (at, count) in [
      ('2026-12-22T09:00:00+05:30', 65),
      ('2026-12-20T07:30:10+05:30', 20),
      ('2026-12-25T18:15:30+05:30', 55),
      ('2026-12-23T00:12:00+05:30', 3),
      ('2026-12-23T03:00:00+05:30', 0),
    ]) {
      expect(net.trainsAt(DateTime.parse(at)).length, count, reason: at);
    }
    final trains = net.trainsAt(weekday);
    for (final (line, lat, lon) in [
      ('Purple', 12.901331965, 77.467574373),
      ('Green', 12.883264804, 77.547848533),
      ('Yellow', 12.916870715, 77.594213660),
    ]) {
      final t = trains.firstWhere((t) => t.lineName == line);
      expect(distanceM(t.lat, t.lon, lat, lon), lessThan(2), reason: line);
    }
  });

  test('a train heads for its next stop, keeps its ID, and is gone after the last one', () {
    for (final t in net.trainsAt(weekday)) {
      final next = t.stops[t.nextIndex];
      expect(next.at.isBefore(weekday), isFalse);
      expect(t.to, t.stops.last.station.name);
      expect(t.dLat != 0 || t.dLon != 0, isTrue);
      expect(net.train(t.id, next.at)?.id, t.id);
    }
    final t = net.trainsAt(weekday).first;
    expect(net.train(t.id, t.stops.last.at.add(const Duration(seconds: 1))), isNull);
  });

  test('next departures match the website', () {
    List<(String, List<int>)> at(String id) =>
        [for (final d in net.departures(id, weekday)) (d.to, d.times.map(secs).toList())];
    expect(at('IDN').map((d) => '$d'), unorderedEquals([
      '(Challaghatta, [1797910191, 1797910383, 1797910567])',
      '(Whitefield (Kadugodi), [1797910294, 1797910392, 1797910568])',
    ]));
    expect(at('KGWA').length, 4);
    expect(net.departures('WHTM', weekday).map((d) => d.to), ['Challaghatta']);
    final afterLast = net.departures('IDN', DateTime.parse('2026-12-23T02:00:00+05:30'));
    expect(afterLast.every((d) => d.times.length == 3 && toIst(d.times.first).day == 23), isTrue);
  });

  test('Purple to Green changes once at Majestic, at the website\'s times', () {
    final t = net.trip('WHTM', 'LBGH', weekday)!;
    expect([for (final l in t.legs) (l.lineName, secs(l.dep), secs(l.arr))],
        [('Purple', 1797910800, 1797913703), ('Green', 1797914024, 1797914452)]);
    expect((t.fare, t.legs.first.to.id, t.legs.last.from.id), (90, 'KGWA', 'KGWA'));
    expect(t.legs.first.to.lines, unorderedEquals(['Purple', 'Green']));
    for (final l in t.legs) {
      double off(List<double> p, MetroStation s) => distanceM(p[0], p[1], s.lat, s.lon);
      expect(off(l.shape.first, l.from), lessThan(150));
      expect(off(l.shape.last, l.to), lessThan(150));
    }
    expect(net.trip('WHTM', 'WHTM', weekday), isNull);
    expect(net.trip('WHTM', 'BMSD', weekday), isNull, reason: 'needs two changes');
  });

  test('near sorts by distance and stops at the limit', () {
    final s = net.near(12.9784, 77.6408);
    expect(s.first.station.name, 'Indiranagar');
    expect(s.every((x) => x.metres <= 2600), isTrue);
    expect(net.near(12.9784, 77.6408, within: 10), isEmpty);
  });
}
