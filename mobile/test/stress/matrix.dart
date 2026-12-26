// Takes minutes, so its name keeps it out of a plain `flutter test`.
// The wide space of what can vary, covered three ways over real trips: one thing changed at a time from a good trip,
// every pair of values together at least once, and seeded random mixes. A measurement: it fails only on a crash.
//
//   flutter test test/stress/matrix.dart --dart-define=SHAPE=bus --dart-define=CLOCK=08:30
// ignore_for_file: avoid_print
import 'dart:math' as math;

import 'package:bmtc_live/core/walking.dart';
import 'package:flutter_test/flutter_test.dart';

import 'lab.dart';
import 'trips.dart';
import 'world.dart';

const shape = String.fromEnvironment('SHAPE', defaultValue: 'bus');
const clock = String.fromEnvironment('CLOCK', defaultValue: '08:30');
const day = String.fromEnvironment('DAY', defaultValue: '2026-12-22');
const perShape = int.fromEnvironment('TRIPS', defaultValue: 3);
/// The speed set in Settings, and only the runs whose name has [only] in it.
const paceSet = int.fromEnvironment('PACE', defaultValue: 80);
/// A bike at the 'start' or 'end' of every trip.
const hail = String.fromEnvironment('HAIL', defaultValue: 'no');
const only = String.fromEnvironment('ONLY');
const randoms = int.fromEnvironment('RANDOM', defaultValue: 40);

final factors = <String, List<Object>>{
  'walkMps': [1.33, 0.9, 1.8],
  'detour': [1.3, 1.0, 1.6],
  'pause': [0, 120],
  'answer': ['never', 'truth'],
  'gps': ['filtered', 'good', 'noisy', 'gappy', 'jumpy', 'none'],
  'speed': ['true', 'none', 'zero', 'wrong'],
  'fixEvery': [5, 15],
  'lag': [10, 45, 80],
  'conn': ['ok', 'lostWaiting', 'lostRiding', 'flaky', 'lostAll'],
  'etaBias': [1.0, 0.8, 1.3],
  'bus': ['onTime', 'early', 'late', 'stuckBefore', 'stuckDuring', 'bunch', 'overtake', 'frozen', 'gpsStuck', 'vanishBefore', 'vanishDuring', 'quietThenBack', 'noLive'],
  'headway': [480, 240, 900],
  'metro': ['onTime', 'late2', 'late6', 'early'],
  'net': [true, false],
  'metroGps': [true, false],
  'entry': [150, 90, 300],
  'restart': ['no', 'yes'],
  if (hail != 'no') 'hailWait': [1.0, .4, 1.8],
  if (hail != 'no') 'hailPace': [1.0, .75, 1.3],
};

Cfg cfgOf(Map<String, Object> v, int seed) => Cfg()
  ..walkMps = v['walkMps'] as double
  ..detour = v['detour'] as double
  ..pause = v['pause'] as int
  ..answer = v['answer'] as String
  ..gps = v['gps'] as String
  ..speed = v['speed'] as String
  ..fixEvery = v['fixEvery'] as int
  ..lag = v['lag'] as int
  ..conn = v['conn'] as String
  ..etaBias = v['etaBias'] as double
  ..bus = v['bus'] as String
  ..headway = v['headway'] as int
  ..metro = v['metro'] as String
  ..net = v['net'] as bool
  ..metroGps = v['metroGps'] as bool
  ..entry = v['entry'] as int
  ..hail = hail
  ..hailWait = v['hailWait'] as double? ?? 1
  ..hailPace = v['hailPace'] as double? ?? 1
  ..restartAt = v['restart'] == 'yes' ? 700 + seed % 5 * 240 : null
  ..seed = seed;

Map<String, Object> get nominal => {for (final e in factors.entries) e.key: e.value.first};

/// Rows that between them hold every pair of values of every two factors.
List<Map<String, Object>> pairwise(int seed) {
  final r = math.Random(seed), names = factors.keys.toList(), open = <String>{};
  String pair(int a, Object x, int b, Object y) => '$a=$x|$b=$y';
  for (var a = 0; a < names.length; a++) {
    for (var b = a + 1; b < names.length; b++) {
      for (final x in factors[names[a]]!) {
        for (final y in factors[names[b]]!) {
          open.add(pair(a, x, b, y));
        }
      }
    }
  }
  final rows = <Map<String, Object>>[];
  while (open.isNotEmpty) {
    Map<String, Object>? best;
    var gain = -1;
    for (var n = 0; n < 60; n++) {
      final row = {for (final f in names) f: factors[f]![r.nextInt(factors[f]!.length)]};
      var g = 0;
      for (var a = 0; a < names.length; a++) {
        for (var b = a + 1; b < names.length; b++) {
          if (open.contains(pair(a, row[names[a]]!, b, row[names[b]]!))) g++;
        }
      }
      if (g > gain) (best, gain) = (row, g);
    }
    for (var a = 0; a < names.length; a++) {
      for (var b = a + 1; b < names.length; b++) {
        open.remove(pair(a, best![names[a]]!, b, best[names[b]]!));
      }
    }
    rows.add(best!);
  }
  return rows;
}

void main() {
  test('matrix $shape at $clock', () {
    walkPace = paceSet.toDouble();
    addTearDown(() => walkPace = normalPace);
    final lab = Lab.load(), sw = Stopwatch()..start();
    final trips = realTrips(lab, day: day, clock: clock, pairs: 90, perShape: perShape)[shape] ?? const <RealTrip>[];
    final rows = <(String, Map<String, Object>)>[('nominal', nominal)];
    for (final e in factors.entries) {
      for (final v in e.value.skip(1)) {
        rows.add(('one:${e.key}=$v', {...nominal, e.key: v}));
      }
    }
    for (final (i, row) in pairwise(3).indexed) {
      rows.add(('pair:$i', row));
    }
    final r = math.Random(5);
    for (var i = 0; i < randoms; i++) {
      rows.add(('random:$i', {for (final f in factors.keys) f: factors[f]![r.nextInt(factors[f]!.length)]}));
    }
    if (only.isNotEmpty) rows.removeWhere((r) => !r.$1.contains(only));
    final runs = <Map<String, Object?>>[];
    var crashes = 0, dropped = 0;
    for (final (n, (kind, row)) in rows.indexed) {
      for (final (k, t) in trips.indexed) {
        final seed = 100 + n * 7 + k;
        final World w;
        try {
          w = t.world(cfgOf(row, seed), lead: 300 + seed * 37 % 420);
        } on StateError {
          // The app's own scoring drops this plan (over two hours between buses, or no metro): nothing to follow.
          dropped++;
          continue;
        }
        w
          ..run()
          ..judge();
        if (w.crash != null) crashes++;
        runs.add({
          'kind': kind,
          'trip': t.name,
          'tripIndex': k,
          'shape': shape,
          'clock': clock,
          'legs': w.start.legs.length,
          'cfg': row,
          'seed': w.cfg.seed,
          'lead': 300 + seed * 37 % 420,
          'arrived': w.arrivedAt,
          'findings': [for (final f in w.findings) {'code': f.code, 't': f.t.round(), 'detail': f.detail.length > 200 ? f.detail.substring(0, 200) : f.detail}],
          'metrics': {for (final e in w.metrics.entries) e.key: [for (final v in e.value) (v * 100).round() / 100]},
        });
      }
    }
    writeOut('matrix_${hail == 'no' ? '' : '$hail-'}${shape}_${clock.replaceAll(':', '')}.json', compact: true, {'dropped': dropped, 'shape': shape, 'clock': clock, 'trips': [for (final t in trips) t.name], 'rows': rows.length, 'runs': runs});
    final codes = <String, int>{};
    for (final run in runs) {
      for (final f in run['findings'] as List) {
        codes[f['code'] as String] = (codes[f['code']] ?? 0) + 1;
      }
    }
    print('$shape $clock: ${trips.length} trips x ${rows.length} rows = ${runs.length} runs in ${sw.elapsed.inSeconds}s');
    print((codes.entries.toList()..sort((a, b) => b.value - a.value)).map((e) => '${e.key} ${e.value}').join(', '));
    expect(crashes, 0);
  }, timeout: const Timeout(Duration(minutes: 6)));
}
