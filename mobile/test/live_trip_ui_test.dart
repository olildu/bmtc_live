import 'dart:async';

import 'package:bmtc_live/core/di.dart';
import 'package:bmtc_live/core/theme.dart';
import 'package:bmtc_live/domain/entities/entities.dart';
import 'package:bmtc_live/domain/entities/journey.dart';
import 'package:bmtc_live/domain/entities/live_trip.dart';
import 'package:bmtc_live/domain/entities/metro.dart';
import 'package:bmtc_live/domain/entities/saved.dart';
import 'package:bmtc_live/domain/logic/live_logic.dart';
import 'package:bmtc_live/domain/logic/plan_logic.dart';
import 'package:bmtc_live/domain/logic/trip_start.dart';
import 'package:bmtc_live/domain/repositories/live_trip_repository.dart';
import 'package:bmtc_live/domain/repositories/metro_repository.dart';
import 'package:bmtc_live/domain/usecases/usecases.dart';
import 'package:bmtc_live/presentation/nearby/nearby_cubit.dart';
import 'package:bmtc_live/presentation/plan/plan_cubit.dart';
import 'package:bmtc_live/presentation/plan/plan_view.dart';
import 'package:bmtc_live/presentation/saved_cubit.dart';
import 'package:bmtc_live/presentation/shell/nav.dart';
import 'package:bmtc_live/presentation/tracking/tracking_cubit.dart';
import 'package:bmtc_live/presentation/tracking/tracking_page.dart';
import 'package:bmtc_live/presentation/trip/live_trip_card.dart';
import 'package:bmtc_live/presentation/trip/start_trip_button.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'fakes.dart';

class FakeTrips implements LiveTripRepository {
  final _out = StreamController<LiveTrip?>.broadcast();
  final starts = <TripStart>[], answers = <bool>[], chosen = <String>[];
  int stops = 0;
  bool fail = false;
  Completer<void>? hold;
  @override
  LiveTrip? current;
  @override
  TripStart? trip;
  @override
  bool timedOut = false;
  void show(LiveTrip? t) => _out.add(current = t);
  @override
  Stream<LiveTrip?> watch() => _out.stream;
  @override
  Future<void> start(TripStart t) async {
    starts.add(t);
    await hold?.future;
    if (fail) throw 'down';
    trip = t;
  }

  @override
  Future<void> stop() async {
    stops++;
    trip = null;
    show(null);
  }

  @override
  void answerOnBus(bool yes) => answers.add(yes);
  @override
  void choose(String vehicleKey) => chosen.add(vehicleKey);
  @override
  Future<void> restore() async {}
}

class _NoMetro implements MetroRepository {
  @override
  Future<MetroNetwork> load() => Future.error('none');
}

const _home = Place(name: 'Home', lat: 12.9, lon: 77.6), _work = Place(name: 'Work', lat: 12.9, lon: 77.62);

Ride _ride(String no, {double lat = 12.9, double alight = 77.615}) => Ride(
    routeId: 'r$no', routeNo: no, routeIds: ['r$no'], tags: const [], board: stop('on$no', lat: lat, lon: 77.605),
    alight: stop('off$no', lat: 12.9, lon: alight), walkStart: 60, walkEnd: 60, rideSecs: 600);

Journey _journey(String key, Ride r, {String? bus, DateTime? dep}) => Journey(key: key, walkStart: 60, walkEnd: 90, segs: [
      BusSeg(
          option: RideOption(ride: r, bus: bus == null ? null : Arrival(eta: 300, vehicleKey: bus, routeId: r.routeId), rideSecs: 600, totalSecs: 900),
          walkBefore: 60,
          dep: dep),
    ]);

final _start = tripStartOf(_journey('a', _ride('500-D'), bus: 'v1'), _home, _work)!;

const _parts = [TripPart(TripPartKind.walk, weight: 1), TripPart(TripPartKind.bus, tag: 'AC', weight: 5), TripPart(TripPartKind.walk, weight: 1)];

LiveTrip _live(TripPhase phase, String title,
        {String subtitle = 'Towards Work', bool asks = false, List<TripOption> options = const [], String badge = '500-D', String big = '4 min',
        String foot = '2 stops away, live', String arrival = 'Work 10:14', TripPartKind kind = TripPartKind.bus}) =>
    LiveTrip(phase: phase, badge: badge, badgeTag: 'AC', badgeKind: kind, title: title, subtitle: subtitle, big: big, bigCaption: 'until bus',
        tone: TripTone.live, parts: _parts, position: 1.5, vehicle: kind, vehicleLive: true, foot: foot, footTone: TripTone.live, arrival: arrival,
        asks: asks, options: options, updatedAt: DateTime.now());

TripOption _option(String no, {bool chosen = false, bool catchable = true}) => TripOption(routeNo: no, serviceTag: 'AC', vehicleKey: 'v$no',
    vehicleReg: 'KA01', eta: DateTime.now().add(const Duration(minutes: 6, seconds: 30)), stopsAway: 3, catchable: catchable, chosen: chosen);

void main() {
  late Fakes f;
  late FakeTrips trips;

  Future<void> register() async {
    f = await Fakes.register();
    trips = FakeTrips();
    sl
      ..registerFactory(() => StartTrip(trips))
      ..registerFactory(() => StopTrip(trips))
      ..registerFactory(() => WatchTrip(trips))
      ..registerFactory(() => AnswerOnBus(trips))
      ..registerFactory(() => ChooseTripBus(trips))
      ..registerFactory(() => WatchTrackedBuses(f.tracking))
      ..registerFactory(() => LoadMetro(_NoMetro()))
      ..registerLazySingleton(Nav.new)
      ..registerLazySingleton(() => SavedCubit(const Saved()));
  }

  Future<void> show(WidgetTester t, Widget page, {double width = 390, double text = 1, bool still = true, PlanCubit? plan}) async {
    t.view
      ..physicalSize = Size(width, 900)
      ..devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MultiBlocProvider(
      providers: [
        BlocProvider(create: (_) => TrackingCubit()),
        BlocProvider(create: (_) => NearbyCubit()),
        plan == null ? BlocProvider(create: (_) => PlanCubit()) : BlocProvider.value(value: plan),
      ],
      child: MaterialApp(
        theme: buildTheme(),
        builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: still, textScaler: TextScaler.linear(text)), child: child!),
        home: Scaffold(body: page),
      ),
    ));
    await t.pump();
  }

  Future<void> end(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 10));
  }

  group('tripStartOf', () {
    test('keeps the plan, and adds one bus per number between the same stops', () {
      final dep = DateTime(2026, 1, 1, 9);
      final s = tripStartOf(_journey('a', _ride('500-D'), bus: 'v1', dep: dep), _home, _work, others: [
        _journey('b', _ride('500-CA', lat: 12.9015)),
        _journey('c', _ride('500-CA')),
        _journey('d', _ride('500-D')),
        _journey('e', _ride('G-1', lat: 12.903)),
        _journey('f', _ride('G-2', alight: 77.62)),
      ])!;
      final leg = s.legs.single as TripBusLeg;
      expect([for (final r in leg.options) r.routeNo], ['500-D', '500-CA']);
      expect((leg.vehicleKey, leg.dep, leg.walkBefore, s.walkEnd), ('v1', dep, 60, 90));
    });

    test('takes the metro, and is null without a ride', () {
      const a = MetroStation(id: 'a', name: 'A', lat: 12.9, lon: 77.6, lines: ['Yellow']);
      final m = MetroLeg(lineName: 'Yellow', towards: 'B', from: a, to: a, dep: DateTime(2026), arr: DateTime(2026), stops: 3, shape: const []);
      final s = tripStartOf(Journey(key: 'm', segs: [MetroSeg(leg: m, walkBefore: 120)], walkStart: 120, walkEnd: 0), _home, _work)!;
      expect(((s.legs.single as TripMetroLeg).leg, s.legs.single.walkBefore), (m, 120));
      expect(tripStartOf(const Journey(key: 'x', segs: [], walkStart: 0, walkEnd: 0), _home, _work), isNull);
    });
  });

  group('Start trip', () {
    for (final still in [true, false]) {
      testWidgets('two quick taps start once, then Tracking opens (still: $still)', (t) async {
        await register();
        trips.hold = Completer();
        await show(t, StartTripButton(_start), still: still);
        await t.tap(find.text('Start trip'));
        await t.pump(const Duration(milliseconds: 60));
        await t.tap(find.byType(StartTripButton));
        await t.pump();
        trips.hold!.complete();
        for (var i = 0; i < 12; i++) {
          await t.pump(const Duration(milliseconds: 100));
        }
        expect(trips.starts, [_start]);
        expect(find.text('Your trip is on the lock screen too.'), findsOneWidget);
        expect(sl<Nav>().tab, AppTab.tracking);
        await end(t);
      });
    }

    testWidgets('says that it replaces a running trip, but not one that has arrived', (t) async {
      await register();
      trips.current = _live(TripPhase.onBus, 'x');
      await show(t, StartTripButton(_start));
      await t.tap(find.text('Start this trip instead'));
      await t.pump();
      expect(trips.starts.length, 1);
      trips.current = _live(TripPhase.arrived, 'x');
      await end(t);
      await show(t, StartTripButton(_start));
      expect(find.text('Start trip'), findsOneWidget);
      await end(t);
    });

    testWidgets('failing says so and can be tried again', (t) async {
      await register();
      trips.fail = true;
      await show(t, StartTripButton(_start));
      await t.tap(find.byType(StartTripButton));
      await t.pump();
      await t.pump();
      expect(find.text('Could not start the trip. Try again.'), findsOneWidget);
      expect(sl<Nav>().tab, AppTab.nearby);
      await t.tap(find.byType(StartTripButton));
      await t.pump();
      expect(trips.starts.length, 2);
      await end(t);
    });

    testWidgets('is on a trip leaving now, with or without a live bus, and not on a later one', (t) async {
      await register();
      f.journeys.rides = [_ride('500-D')];
      f.routes.routes['r500-D'] =
          const RouteInfo(id: 'r500-D', name: '500-D', from: '', to: 'End', tags: [], shape: [[12.9, 77.6], [12.9, 77.62]], stops: []);
      final plan = PlanCubit();
      await plan.setFrom(_home);
      await plan.setTo(_work);
      await t.pump(const Duration(seconds: 1));
      await show(t, TripView(plan.state.journeys.single.key), plan: plan);
      expect(find.text('Start trip'), findsOneWidget);
      expect(find.text('Track 500-D'), findsNothing);
      f.live.eta('on500-D', 'r500-D', 'v1', 600, DateTime.now());
      await t.pump(const Duration(seconds: 1));
      await t.pump();
      expect(find.text('Track 500-D'), findsOneWidget);
      await t.tap(find.text('Start trip'));
      await t.pump();
      expect((trips.starts.single.legs.single as TripBusLeg).vehicleKey, 'v1');
      plan.setWhen(DateTime.now().add(const Duration(hours: 2)));
      await t.pump(const Duration(seconds: 1));
      await t.pump();
      expect(find.text('Start trip'), findsNothing);
      plan.close();
      await end(t);
    });
  });

  group('The running trip', () {
    testWidgets('replaces the empty state, and follows every change', (t) async {
      await register();
      await show(t, const TrackingPage());
      expect(find.text('No buses tracked yet'), findsOneWidget);
      for (final (phase, title) in [
        (TripPhase.leaveSoon, 'Leave at 9:05'),
        (TripPhase.waitBus, 'Wait at Tin Factory'),
        (TripPhase.onBus, '9 stops to go'),
        (TripPhase.onMetro, 'Get off at Electronic City'),
        (TripPhase.offline, 'Get off at Central Silk Board'),
      ]) {
        trips.show(_live(phase, title, kind: phase == TripPhase.onMetro ? TripPartKind.metro : TripPartKind.bus));
        await t.pump();
        await t.pump();
        expect(find.text(title), findsOneWidget);
      }
      expect(find.text('No buses tracked yet'), findsNothing);
      expect(find.bySemanticsLabel(RegExp('500-D, Get off at Central Silk Board, .*4 min until bus.*Work 10:14')), findsOneWidget);
      trips.show(_live(TripPhase.arrived, "You're at work"));
      await t.pump();
      await t.pump();
      expect(find.text('Done'), findsOneWidget);
      await end(t);
    });

    testWidgets('another bus can be chosen, one that comes too soon cannot', (t) async {
      await register();
      trips.current = _live(TripPhase.waitBus, 'Wait', options: [_option('A', chosen: true), _option('B', catchable: false), _option('C')]);
      await show(t, const TrackingPage());
      expect((find.text('Your bus').evaluate().length, find.text('Too soon').evaluate().length), (1, 1));
      for (final no in ['A', 'B', 'C']) {
        final row = find.byKey(ValueKey('v$no'));
        expect(t.getSize(row).height, greaterThanOrEqualTo(44));
        await t.tap(row);
      }
      expect(trips.chosen, ['vC']);
      expect(find.bySemanticsLabel('B, 6 min, 3 stops away, Too soon'), findsOneWidget);
      await end(t);
    });

    testWidgets('on the bus there is no list of buses to catch', (t) async {
      await register();
      trips.current = _live(TripPhase.onBus, '5 stops to go', options: [_option('A', chosen: true)]);
      await show(t, const TrackingPage());
      expect((find.text('5 stops to go').evaluate().length, find.text('Buses you can catch').evaluate().length), (1, 0));
      await end(t);
    });

    testWidgets('yes and no answer the question', (t) async {
      await register();
      trips.current = _live(TripPhase.askOnBus, 'Are you on the 500-D?', asks: true, big: '');
      await show(t, const TrackingPage());
      await t.tap(find.text("Yes, I'm on"));
      await t.tap(find.text('No'));
      expect(trips.answers, [true, false]);
      await end(t);
    });

    testWidgets('ends once, after the card has left', (t) async {
      await register();
      trips.current = _live(TripPhase.onBus, 'On it');
      await show(t, const TrackingPage(), still: false);
      await t.tap(find.text('End trip'));
      await t.pump(const Duration(milliseconds: 50));
      await t.tap(find.text('End trip'));
      expect(trips.stops, 0);
      for (var i = 0; i < 14; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
      expect(trips.stops, 1);
      expect(find.byType(LiveTripCard), findsNothing);
      expect(find.text('No buses tracked yet'), findsOneWidget);
      await end(t);
    });

    testWidgets('off the route, a new trip to the same place is one tap away', (t) async {
      await register();
      trips
        ..trip = _start
        ..current = _live(TripPhase.offRoute, "You're off the route");
      final plan = PlanCubit();
      await show(t, const TrackingPage(), plan: plan);
      await t.tap(find.text('Find a new trip'));
      await t.pump();
      expect((plan.state.to, plan.state.from, sl<Nav>().tab), (_work, null, AppTab.plan));
      plan.close();
      await end(t);
    });

    testWidgets('opens the bus on the map', (t) async {
      await register();
      trips
        ..trip = _start
        ..current = _live(TripPhase.waitBus, 'Wait at Tin Factory', options: [_option('500-D', chosen: true)]);
      await show(t, const TrackingPage());
      await t.tap(find.text('Wait at Tin Factory'));
      final v = sl<Nav>().top as RouteRef;
      expect((v.routeId, v.busKey, v.stopId), ('r500-D', 'v500-D', 'on500-D'));
      await end(t);
    });

    for (final (width, text) in [(320.0, 1.0), (320.0, 2.0), (390.0, 2.0), (390.0, 1.0)]) {
      testWidgets('long names fit at $width pt and ${text}x text', (t) async {
        await register();
        const long = 'Kempegowda International Airport Terminal 2 Arrivals Pickup';
        for (final phase in [TripPhase.waitBus, TripPhase.askOnBus, TripPhase.offRoute, TripPhase.onBus]) {
          trips.current = _live(phase, 'Get off at $long',
              subtitle: long, badge: 'KIA-14 NIGHT EXPRESS', big: phase == TripPhase.onBus ? 'Not live' : '1 h 45 min', foot: 'Next: $long', arrival: '$long ~10:14',
              asks: phase == TripPhase.askOnBus, options: [_option('KIA-14 NIGHT', chosen: true), _option('V-500D', catchable: false)]);
          await show(t, const TrackingPage(), width: width, text: text);
          expect(t.takeException(), isNull);
          await end(t);
        }
        await show(t, StartTripButton(_start), width: width, text: text);
        expect(t.takeException(), isNull);
        await end(t);
      });
    }
  });
}
