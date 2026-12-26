import 'package:bmtc_live/core/di.dart';
import 'package:bmtc_live/domain/entities/entities.dart';
import 'package:bmtc_live/domain/entities/timetable.dart';
import 'package:bmtc_live/domain/logic/timetable_logic.dart';
import 'package:bmtc_live/domain/repositories/timetable_repository.dart';
import 'package:bmtc_live/domain/usecases/usecases.dart';
import 'package:bmtc_live/presentation/timetable/timetable_cubits.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';

class _Times implements TimetableRepository {
  @override
  Future<List<List<(int, int)>>> rideTimes(List<Ride> rides) async => const [];
  static const service = TimetableService(key: 'k', name: '500-D', from: 'Hebbala Bridge', to: 'Central Silk Board', trips: 4);
  List<TimetableService> found = const [service];

  @override
  Future<List<TimetableService>> services(String routeNo) async => found;
  @override
  Future<TimetableDay> day(String key) async => const TimetableDay(
      stops: [(name: 'A', lat: 12.9, lon: 77.6), (name: 'B', lat: 12.95, lon: 77.6)],
      trips: [[5, 15], [360, null], [600, 620], [1380, 1450]]);
  @override
  Future<List<BetweenService>> between(Place from, Place to) async => const [
        BetweenService(name: 'G-2', boardStop: 'A', boardAt: (lat: 12.9, lon: 77.6), alightStop: 'X', trips: [(300, 10), (600, 20), (610, 30)]),
        BetweenService(name: 'G-2 SHORT', boardStop: 'A', boardAt: (lat: 12.9, lon: 77.6), alightStop: 'Y', trips: [(1445, 20)]),
      ];
  @override
  Future<List<NightBus>> night() => throw 'offline';
}

void main() {
  DateTime at(String hhmm) => DateTime.parse('2026-12-22T$hhmm:00+05:30');

  test('times past midnight come last and the next one wraps', () {
    final t = sortTimes([5, 600, 1380, 1445, 300]);
    expect(t, [300, 600, 1380, 5]);
    expect((nextTime(t, at('09:59')), nextTime(t, at('10:00')), nextTime(t, at('00:04')), nextTime(t, at('00:30'))), (1, 1, 3, -1));
    expect(upcoming(t, at('23:30'), 3), [5, 300, 600]);
    expect(upcoming(t, at('00:30'), 2), [300, 600]);
  });

  test('the service is picked by number, then direction, then trips', () {
    TimetableService s(String key, String name, String from, String to, int trips) =>
        TimetableService(key: key, name: name, from: from, to: to, trips: trips);
    final all = [
      s('a', '500-D', 'Central Silk Board - Platform 2A', 'Hebbala Bridge', 134),
      s('b', '500-D', 'Hebbala Bridge', 'Central Silk Board - Platform 2A', 127),
      s('c', '500-D CSB', 'Hebbala Bridge', 'Central Silk Board', 1),
    ];
    expect(pickService(all, '500-D', 'Central Silk Board')?.key, 'b');
    expect(pickService(all, '500-D', 'Hebbal')?.key, 'a');
    expect(pickService(all, '500-D', 'Somewhere')?.key, 'a');
    expect(pickService(const [], '500-D', ''), isNull);
    final airport = [
      s('out', 'KIA-9', 'Kempegowda Bus Station - Platform 30', 'Kempegowda International Airport', 141),
      s('in', 'KIA-9', 'Kempegowda International Airport', 'Kempegowda Bus Station - Platform 30', 140),
    ];
    expect(pickService(airport, 'KIA-9', 'Kempegowda Bus Station(Majestic/KBS)')?.key, 'in');
    expect(pickService(airport, 'KIA-9', 'Kempegowda International Airport')?.key, 'out');
  });

  test('variants leaving from one stop become one row', () {
    final b = betweenBuses([
      const BetweenService(name: 'G-2', boardStop: 'A', boardAt: (lat: 12.9, lon: 77.6), alightStop: 'X', trips: [(300, 10), (600, 20), (610, 30)]),
      const BetweenService(name: 'G-2 SHORT', boardStop: 'A', boardAt: (lat: 12.9, lon: 77.6), alightStop: 'Y', trips: [(1445, 20)]),
    ], at('09:00')).single;
    expect((b.routeNo, b.to, b.rideMins, b.count), ('G-2', 'X', 20, 4));
    expect(b.next, ['10:00', '10:10', '00:05', '05:00']);
  });

  group('cubits', () {
    late _Times repo;
    setUp(() async {
      await Fakes.register();
      repo = _Times();
      sl
        ..registerFactory(() => FindTimetables(repo))
        ..registerFactory(() => GetTimetable(repo))
        ..registerFactory(() => FindScheduledBuses(repo))
        ..registerFactory(() => GetNightBuses(repo));
    });

    test('a route shows the times at the stop nearest yours', () async {
      final c = TimetableCubit(routeNo: '500-D', to: 'Central Silk Board', stop: stop('s', lat: 12.951, lon: 77.6), now: () => at('10:15'));
      await c.load();
      expect((c.state.stopName, c.state.nextIndex, c.state.loading), ('B', 0, false));
      expect(c.state.times, ['10:20', '00:10', '00:15']);
      await c.close();
    });

    test('missing timetables and failures are reported', () async {
      repo.found = const [];
      final c = TimetableCubit(routeNo: '1', to: ''), n = NightCubit();
      await c.load();
      await n.load();
      expect((c.state.error?.message, c.state.loading), ('BMTC lists no times for 1.', false));
      expect((n.state.error?.title, n.state.loading), ('Something went wrong', false));
      await c.close();
      await n.close();
    });

    test('between two places starts once there is a destination', () async {
      final c = BetweenCubit(now: () => at('09:00'));
      await c.setFrom(null);
      expect((c.state.loading, c.state.buses.length), (false, 0));
      await c.setTo(const Place(name: 'P', lat: 1, lon: 1));
      expect((c.state.loading, c.state.buses.single.routeNo, c.state.to?.name), (false, 'G-2', 'P'));
      await c.close();
    });
  });
}
