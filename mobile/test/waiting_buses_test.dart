import 'package:bmtc_live/domain/entities/entities.dart';
import 'package:bmtc_live/domain/logic/route_logic.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';

void main() {
  final now = DateTime(2026, 12, 20, 11, 20);
  DateTime ago(int secs) => now.subtract(Duration(seconds: secs));

  // The first stop is at 12.97, 77.64. A bus [metres] north of it is about metres/111320 degrees of latitude away.
  final first = stop('first');
  final reverseStops = [for (var i = 0; i < 10; i++) stop('s$i')];
  LiveBus bus(String key, DateTime ts, {double metres = 0, String? next}) => LiveBus(
      key: key, routeId: 'r', vNo: key, lat: 12.97 + metres / 111320, lon: 77.64, halted: true, nextStopId: next, ts: ts);
  List<WaitingBus> waiting({Iterable<LiveBus> reverse = const [], Iterable<LiveBus> outbound = const [], List<Stop>? stops}) =>
      waitingAtStart(
        reverse: {for (final b in reverse) b.key: b},
        outbound: {for (final b in outbound) b.key: b},
        reverseStops: stops ?? reverseStops,
        first: first,
        now: now,
      );

  test('a bus within 300 m of the first stop waits there, one 310 m away does not', () {
    expect(waiting(reverse: [bus('in', ago(5), metres: 290, next: 's9')]).map((w) => w.bus.key), ['in']);
    expect(waiting(reverse: [bus('out', ago(5), metres: 310, next: 's9')]), isEmpty);
  });

  test('a stale bus waits and is quiet, a gone bus is dropped', () {
    final stale = waiting(reverse: [bus('stale', ago(120), next: 's9')]);
    expect(stale.single.quiet, isTrue);
    expect(waiting(reverse: [bus('gone', ago(11 * 60), next: 's9')]), isEmpty);
  });

  test('a live bus is not quiet', () {
    expect(waiting(reverse: [bus('live', ago(30), next: 's9')]).single.quiet, isFalse);
  });

  test('a bus with no next stop waits, one driving on to a stop beyond the reverse trip does not', () {
    expect(waiting(reverse: [bus('none', ago(5))]).map((w) => w.bus.key), ['none']);
    expect(waiting(reverse: [bus('unknown', ago(5), next: 'x')]), isEmpty);
  });

  test('only the last 3 stops count as the end of the trip', () {
    expect(waiting(reverse: [bus('third', ago(5), next: 's7')]).map((w) => w.bus.key), ['third']);
    expect(waiting(reverse: [bus('fourth', ago(5), next: 's6')]), isEmpty);
  });

  test('a repeated stop counts at its last occurrence', () {
    final again = [...reverseStops, stop('s2')];
    expect(waiting(reverse: [bus('late', ago(5), next: 's2')], stops: again).single.bus.key, 'late');
    final early = [stop('s2'), ...reverseStops.skip(1)];
    expect(waiting(reverse: [bus('early', ago(5), next: 's2')], stops: early), isEmpty);
  });

  test('a bus that already started its trip in the shown direction is not waiting', () {
    final older = bus('v', ago(151), next: 's9');
    expect(waiting(reverse: [bus('v', ago(30), next: 's9')], outbound: [older]).single.bus.key, 'v');
    expect(waiting(reverse: [bus('v', ago(30), next: 's9')], outbound: [bus('v', ago(30), next: 's1')]), isEmpty);
    expect(waiting(reverse: [bus('v', ago(30), next: 's9')], outbound: [bus('v', ago(10), next: 's1')]), isEmpty);
  });

  test('not quiet first, then newest first', () {
    final result = waiting(reverse: [
      bus('stale', ago(120), next: 's9'),
      bus('older', ago(40), next: 's9'),
      bus('newer', ago(10), next: 's9'),
    ]);
    expect(result.map((w) => w.bus.key), ['newer', 'older', 'stale']);
  });

  test('no reverse stops does not crash', () {
    expect(waiting(reverse: [bus('x', ago(5), next: 's1')], stops: const []), isEmpty);
    expect(waiting(reverse: [bus('y', ago(5))], stops: const []).map((w) => w.bus.key), ['y']);
  });

  test('a bus parked again minutes after its last trip waits, once per plate, and one without a plate never does', () {
    LiveBus plate(String key, String vNo, int secs) => LiveBus(
        key: key, routeId: 'r', vNo: vNo, lat: 12.97, lon: 77.64, halted: true, nextStopId: 's9', ts: ago(secs));
    expect(waiting(reverse: [plate('b', 'KA1', 5)], outbound: [plate('a', 'KA1', 300)]).single.bus.key, 'b');
    expect(waiting(reverse: [plate('a', 'KA1', 50), plate('b', 'KA1', 5), plate('c', 'KA1', 60)]).single.bus.key, 'b');
    expect(waiting(reverse: [plate('x', '', 5)]), isEmpty);
  });

  test('a bus that started its trip under a new key no longer waits', () {
    LiveBus plate(String key, int secs, String next) => LiveBus(
        key: key, routeId: 'r', vNo: 'KA1', lat: 12.97, lon: 77.64, halted: true, nextStopId: next, ts: ago(secs));
    expect(waiting(reverse: [plate('old', 60, 's9')], outbound: [plate('new', 5, 's1')]), isEmpty);
    expect(waiting(reverse: [plate('old', 5, 's9')], outbound: [plate('new', 60, 's1')]), isEmpty);
    expect(waiting(reverse: [plate('old', 5, 's9')], outbound: [plate('new', 3600, 's1')]).length, 1);
  });
}
