import '../../core/geo.dart';
import '../../core/ist.dart';
import '../../domain/entities/entities.dart';
import '../../domain/entities/timetable.dart';
import '../../domain/repositories/timetable_repository.dart';
import '../datasources/bmtc_api_remote.dart';

class TimetableRepositoryImpl implements TimetableRepository {
  final BmtcApiRemote api;
  TimetableRepositoryImpl(this.api);

  Future<Map<String, dynamic>> _get(Map<String, String> q) async => await api.get('/api/timetable', q) as Map<String, dynamic>;

  static List<Map<String, dynamic>> _maps(Object? l) => (l as List? ?? const []).whereType<Map<String, dynamic>>().toList();

  @override
  Future<List<TimetableService>> services(String routeNo) async => [
        for (final s in _maps((await _get({'q': routeNo}))['services']))
          TimetableService(
              key: '${s['key']}', name: '${s['name']}', from: '${s['from']}', to: '${s['to']}', trips: (s['trips'] as num).toInt()),
      ];

  @override
  Future<TimetableDay> day(String key) async {
    final j = await _get({'key': key});
    return TimetableDay(
      stops: [
        for (final s in j['stops'] as List) (name: '${s[0]}', lat: (s[1] as num).toDouble(), lon: (s[2] as num).toDouble()),
      ],
      trips: [for (final t in j['trips'] as List) [for (final m in t as List) (m as num?)?.toInt()]],
    );
  }

  @override
  Future<List<BetweenService>> between(Place from, Place to) async {
    final j = await _get({'flat': '${from.lat}', 'flon': '${from.lon}', 'tlat': '${to.lat}', 'tlon': '${to.lon}'});
    return [
      for (final d in _maps(j['direct']))
        BetweenService(
          name: '${d['route']}',
          boardStop: '${d['board']['name']}',
          boardAt: (lat: (d['board']['lat'] as num).toDouble(), lon: (d['board']['lon'] as num).toDouble()),
          alightStop: '${d['alight']['name']}',
          trips: [for (final t in d['times'] as List) ((t[0] as num).toInt(), (t[1] as num).toInt())],
        ),
    ];
  }

  @override
  Future<List<List<(int, int)>>> rideTimes(List<Ride> rides) async {
    final j = await _get({
      'ride': [for (final r in rides) '${r.routeNo}@${r.board.lat},${r.board.lon}>${r.alight.lat},${r.alight.lon}'].join(';'),
    });
    return [
      for (final l in j['rides'] as List) [for (final t in l as List) ((t[0] as num).toInt(), (t[1] as num).toInt())],
    ];
  }

  @override
  Future<List<NightBus>> night() async => [
        for (final r in _maps((await _get({'night': '1'}))['routes']))
          if (r['times'] case final List<dynamic> times when times.isNotEmpty)
            NightBus(
              routeNo: routeNo('${r['route']}'),
              from: '${r['from']}',
              to: '${r['to']}',
              kind: '${r['kind']}',
              first: minutesClock((times.first as num).toInt()),
              last: minutesClock((times.last as num).toInt()),
              count: times.length,
            ),
      ];
}
