import 'package:bmtc_live/domain/entities/entities.dart';
import 'package:bmtc_live/domain/entities/hail.dart';
import 'package:bmtc_live/domain/entities/journey.dart';
import 'package:bmtc_live/domain/logic/hail_logic.dart';
import 'package:bmtc_live/domain/logic/plan_logic.dart';
import 'package:bmtc_live/presentation/kit/hail.dart';
import 'package:bmtc_live/data/datasources/rapido_prices.dart';
import 'package:bmtc_live/data/planner/raptor.dart' show SearchLimits;
import 'package:flutter_test/flutter_test.dart';

import 'stress/lab.dart';

DateTime _at(String t, [String day = '2026-12-22']) => DateTime.parse('${day}T$t:00+05:30');
HailPart _ride(HailKind k, double km, String t) => HailPart.over(k, km * 1000 / hailDetour, _at(t));

void main() {
  tearDown(() => hailSeen = const {});

  test('fares that riders and papers reported are inside the range, and near the middle since bikes came back', () {
    // What was paid, for how many km, at what time of a weekday. The distances are measured, not reported.
    for (final (k, km, t, lo, hi) in [
      (HailKind.bike, 4.5, '18:30', 75, 80), // MG Road to Indiranagar, September 2025
      (HailKind.bike, 5.5, '18:30', 80, 87), // Domlur to MG Road, November 2026
      (HailKind.bike, 5.5, '13:00', 70, 70), // Banaswadi to Nagavara, November 2026
      (HailKind.auto, 4.5, '18:30', 95, 100),
      (HailKind.auto, 5.5, '18:30', 130, 145),
      (HailKind.auto, 9.0, '13:00', 210, 210),
    ]) {
      final p = _ride(k, km, t), why = '$k $km km: ${p.fareText}, paid $lo to $hi';
      expect(p.fare, inInclusiveRange(lo - 25, hi + 25), reason: why);
      expect(hi, inInclusiveRange(p.low, p.high), reason: why);
      expect(p.low <= p.fare && p.fare <= p.high, isTrue, reason: why);
    }
  });

  test("what Rapido's site asked for 16 trips, 25 December 2026, 3 am", () {
    // Metro stations and the clinic, km by road guessed from the straight line, the middle of the price range.
    const asked = [
      (2.6, 52, 76), (2.7, 57.5, 126), (3.3, 54.5, 102), (4.7, 56.5, 122), (5.0, 70.5, 134), (5.2, 79.5, 164), (6.6, 74.5, 156), (7.9, 103.5, 218), //
      (8.2, 75.5, 178), (9.7, 121.5, 270), (11.0, 123.5, 290), (13.0, 125.5, 298), (13.1, 130.5, 306), (13.4, 154.5, 364), (17.7, 200.5, 444), (19.7, 199.5, 440),
    ];
    for (final (kind, price) in [(HailKind.bike, (int i) => asked[i].$2), (HailKind.auto, (int i) => asked[i].$3)]) {
      var off = 0.0, inside = 0;
      for (var i = 0; i < asked.length; i++) {
        final p = _ride(kind, asked[i].$1, '03:00');
        off += (p.fare / price(i) - 1).abs();
        if (price(i) >= p.low - 3 && price(i) <= p.high + 3) inside++;
      }
      expect(off / asked.length, lessThan(.12), reason: '$kind');
      expect(inside, greaterThanOrEqualTo(15), reason: '$kind');
    }
    expect(_ride(HailKind.bike, 6, '18:30').fare, greaterThan(_ride(HailKind.bike, 6, '13:00').fare));
    expect(HailPart.fromJson(_ride(HailKind.bike, 6, '18:30').toJson())!.fare, _ride(HailKind.bike, 6, '18:30').fare);
  });

  test("Rapido's page is read, and its link has both places", () {
    const page = 'Hey there!\nSelect service\nCab XL\n₹ 171 - ₹ 208\nBike Direct\n₹ 65 - ₹ 76\nAuto\n₹ 126 - ₹ 143\nCab Non AC\n₹ 109 - ₹ 132\nCash';
    expect(readRapido(page), {HailKind.bike: (low: 65, high: 76), HailKind.auto: (low: 126, high: 143)});
    expect(readRapido('Where are you going?'), isEmpty);
    expect(readRapido('Cab XL\n₹ 171 - ₹ 208'), isEmpty);
    expect(rapidoLink((lat: 12.9743525, lon: 77.6385763), (lat: 12.975, lon: 77.6)), 'https://m.rapido.bike/unup-home/seo/12.9744,77.6386/12.9750,77.6000?version=v3');
  });

  test('prices seen move the estimate and narrow it, one odd price does not take over', () {
    final p = _ride(HailKind.bike, 6, '13:00'), before = p.fare, wide = p.high - p.low;
    hailSeen = {HailKind.bike: [p.shareOf(before * 2)!]};
    expect(p.fare, inInclusiveRange((before * 1.2).round(), (before * 1.45).round()));
    hailSeen = {HailKind.bike: [for (var i = 0; i < 10; i++) p.shareOf(before * 1.3)!]};
    expect(p.fare, closeTo(before * 1.25, before * .06));
    expect(p.high - p.low, lessThan(wide));
    expect(_ride(HailKind.auto, 6, '13:00').fare, _ride(HailKind.auto, 6, '13:00').fare);
    expect(p.shareOf(3), isNull);
    expect(p.shareOf(5000), isNull);
  });

  test('always one more way there, also when slower; one on the same bus comes last', () {
    Journey j(String key, int mins, {String bus = 'X', bool first = false, bool last = false, double km = 3, int leaveIn = 60}) {
      final h = _ride(HailKind.bike, km, '13:00');
      final ride = Ride(routeId: bus, routeNo: bus, routeIds: [bus], tags: const [], board: const Stop(id: 'a', name: 'A', lat: 12.9, lon: 77.6),
          alight: const Stop(id: 'b', name: 'B', lat: 12.95, lon: 77.6), walkStart: 60, walkEnd: 60, rideSecs: 600);
      return Journey(key: key, segs: [BusSeg(option: RideOption(ride: ride, rideSecs: 600, totalSecs: 900, liveRide: false), walkBefore: 60)],
          walkStart: 60, walkEnd: 60, leaveIn: leaveIn, arriveAt: _at('13:00').add(Duration(minutes: mins)), fare: 20 + (first || last ? h.fare : 0),
          hailStart: first ? h : null, hailEnd: last ? h : null);
    }

    Journey? pick(List<Journey> tries, {String? shown}) => bestHail(tries, [j('bus', 60, bus: '500-D')], shown: shown);
    expect(pick([j('a', 45, last: true)])?.key, 'a');
    expect(pick([j('a', 75, last: true)])?.key, 'a', reason: 'later than the bus, still an option');
    expect(pick([j('same', 60, bus: '500-D', last: true)])?.key, 'same', reason: 'nothing better: still an option');
    expect(pick([j('same', 60, bus: '500-D', last: true), j('b', 65, last: true)])?.key, 'b');
    expect(pick([j('tight', 50, first: true, leaveIn: 0), j('b', 52, first: true, leaveIn: 300)])?.key, 'b', reason: 'time to find the bike');
    expect(pick([j('a', 50, bus: '500-D', first: true)])?.key, 'a', reason: 'an earlier one of them');
    expect(pick([j('a', 50, first: true), j('b', 51, last: true)])?.key, 'b');
    expect(pick([j('a', 50, last: true), j('b', 51, last: true)])?.key, 'a');
    expect(pick([j('a', 50, last: true), j('b', 51, last: true)], shown: 'b')?.key, 'b', reason: 'no flicker');
    expect(pick([j('far', 50, last: true, km: 8), j('near', 52, last: true, km: 2)])?.key, 'near', reason: 'two minutes are not worth that fare');
    expect(pick([j('a', 200, last: true, leaveIn: 7200)]), isNull, reason: 'leaves in two hours');
    expect(bestHail([j('a', 200, last: true, leaveIn: 7200)], const [])?.key, 'a', reason: 'nothing else runs');
  });

  test('Uber gets both places', () {
    final o = HailOffer(part: _ride(HailKind.bike, 3, '13:00'), fromName: 'Tin Factory', toName: 'Home & more', from: (lat: 12.99, lon: 77.66), to: (lat: 12.95, lon: 77.64));
    final [app, web] = uberLinks(o);
    expect(app, startsWith('uber://'));
    expect(Uri.parse(app).queryParameters, containsPair('dropoff[latitude]', '12.95'));
    expect(Uri.parse(app).queryParameters, containsPair('dropoff[nickname]', 'Home & more'));
    expect(Uri.parse(web).queryParameters['drop[0]'], contains('77.64'));
  });

  test('real trips: the bike part fits its stop and leaves time to get there', () {
    expect(const SearchLimits().accessM, lessThan(1e9));
    final lab = Lab.load();
    var found = 0, sooner = 0;
    for (final t in ['08:30', '18:30', '22:15']) {
      for (final (from, to) in lab.pairs(40, 7)) {
        final at = _at(t), plain = lab.engine.plan(from, to, at);
        for (final p in lab.engine.withHail(from, to, at, HailKind.bike)) {
          found++;
          final a = p.legs.first, z = p.legs.last, h = p.hailStart ?? p.hailEnd!;
          expect((p.hailStart == null) != (p.hailEnd == null), isTrue);
          expect(h.km, inInclusiveRange(.89, 8.01));
          if (p.hailStart != null) expect(a.dep.difference(at).inSeconds, greaterThanOrEqualTo(h.secs - 2));
          if (p.hailEnd != null) expect(p.arriveAt.difference(z.arr).inSeconds, closeTo(h.secs, 3));
          for (var n = 1; n < p.legs.length; n++) {
            expect(p.legs[n].dep.isBefore(p.legs[n - 1].arr), isFalse);
          }
          if (plain.isNotEmpty && p.arriveAt.isBefore(plain.first.arriveAt.subtract(const Duration(minutes: 8)))) sooner++;
        }
      }
    }
    // ignore: avoid_print
    print('bike trips $found, at least 8 min sooner than the first plan $sooner');
    expect(found, greaterThan(100));
    expect(sooner, greaterThan(20));
  });

}
