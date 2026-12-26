import '../../domain/entities/metro.dart';
import 'dtos.dart';

/// The website's metro.json, built by scripts/metro.py.
class MetroDto {
  static MetroNetwork fromJson(Map<String, dynamic> j) {
    final lines = j['lines'] as Map<String, dynamic>, offsets = j['offsets'] as Map<String, dynamic>;
    final on = <String, List<String>>{};
    for (final l in lines.values) {
      for (final s in l['stations'] as List) {
        (on['${s[0]}'] ??= []).add('${l['name']}');
      }
    }
    final stations = <String, MetroStation>{};
    MetroStation station(List<dynamic> s) => stations['${s[0]}'] ??= MetroStation(
        id: '${s[0]}', name: '${s[1]}', lat: (s[2] as num).toDouble(), lon: (s[3] as num).toDouble(), lines: on['${s[0]}']!);
    List<int> ints(Object? l) => [for (final n in l as List) (n as num).toInt()];
    final calendar = j['calendar'] as Map<String, dynamic>, fares = j['fares'] as Map<String, dynamic>;
    return MetroNetwork(
      lines: [
        for (final MapEntry(:key, value: l) in lines.entries)
          MetroLine(
            key: key,
            name: '${l['name']}',
            shape: decodePolyline('${l['shape']}'),
            stations: [for (final s in l['stations'] as List) station(s as List)],
          ),
      ],
      stations: stations.values.toList(),
      offsets: {for (final e in offsets.entries) e.key: [for (final dir in e.value as List) ints(dir)]},
      runs: {
        for (final service in (j['trips'] as Map<String, dynamic>).entries)
          service.key: {
            for (final l in (service.value as Map<String, dynamic>).entries)
              l.key: [
                for (final dir in l.value as List)
                  [
                    for (final t in dir as List)
                      if (ints(t) case [final first, final last, final start]) (first, last, start),
                  ],
              ],
          },
      },
      services: [for (final s in calendar['dow'] as List) '$s'],
      holidays: {for (final d in calendar['holidays'] as List) '$d'},
      fareStations: [for (final s in fares['stations'] as List) '$s'],
      farePrices: ints(fares['prices']),
      fareMatrix: '${fares['m']}',
    );
  }
}
