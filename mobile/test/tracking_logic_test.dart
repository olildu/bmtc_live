import 'package:bmtc_live/data/datasources/chalo_socket.dart';
import 'package:bmtc_live/data/repositories/tracking_logic.dart';
import 'package:bmtc_live/domain/entities/entities.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime(2026, 12, 20, 11, 20);
  const stops = [
    Stop(id: 'a', name: 'A', lat: 0, lon: 0),
    Stop(id: 'b', name: 'B', lat: 0, lon: 0),
    Stop(id: 'c', name: 'C', lat: 0, lon: 0),
  ];
  LiveBus bus(String key, Duration age, {String next = 'a'}) =>
      LiveBus(key: key, routeId: 'r', vNo: key, lat: 0, lon: 0, halted: false, nextStopId: next, ts: now.subtract(age));
  ({String routeId, EtaReading eta}) eta(int s, Duration age) => (routeId: 'r', eta: EtaReading(s, now.subtract(age)));

  test('freshness follows the age of the reading', () {
    expect(freshness(now.subtract(const Duration(seconds: 20)), now), Freshness.live);
    expect(freshness(now.subtract(const Duration(minutes: 3)), now), Freshness.stale);
    expect(freshness(now.subtract(const Duration(days: 46)), now), Freshness.gone);
  });

  test('a frozen bus is never picked, even when its ETA is the soonest', () {
    final all = liveCandidates(
      {'ghost': eta(60, const Duration(seconds: 5)), 'real': eta(400, const Duration(seconds: 5))},
      {'ghost': bus('ghost', const Duration(days: 46)), 'real': bus('real', const Duration(seconds: 5))},
      now,
    );
    expect(pickCandidate(all, null, stops, 'c')?.key, 'real');
  });

  test('a bus past the boarding stop is skipped', () {
    final all = liveCandidates(
      {'passed': eta(30, Duration.zero), 'coming': eta(300, Duration.zero)},
      {'passed': bus('passed', Duration.zero, next: 'c'), 'coming': bus('coming', Duration.zero)},
      now,
    );
    expect(pickCandidate(all, null, stops, 'b')?.key, 'coming');
  });

  test('the card is refreshed when its minutes change, and before iOS calls it old', () {
    BusState at(int secs, {int eta = 600}) =>
        BusState(status: BusStatus.approaching, stopsAway: 4, eta: now.add(Duration(seconds: eta)), updatedAt: now.add(Duration(seconds: secs)));
    expect(worthPushing(at(0), at(20)), isFalse, reason: 'still 10 min');
    expect(worthPushing(at(0), at(40)), isTrue, reason: 'now 9 min, though the bus is due at the same time');
    expect(worthPushing(at(0, eta: 620), at(35, eta: 640)), isFalse);
    expect(worthPushing(at(0), at(50, eta: 645)), isTrue, reason: 'stuck in traffic, still reporting');
    BusState none(int secs) => BusState(status: BusStatus.noBus, updatedAt: now.add(Duration(seconds: secs)));
    expect((worthPushing(none(0), none(20)), worthPushing(none(0), none(45))), (false, true));
  });

  test('an unknown ref has an empty snapshot', () {
    expect(ChaloSocket().snapshot('etas:x:y'), isEmpty);
  });
}
