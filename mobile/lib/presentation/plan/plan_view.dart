import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/di.dart';
import '../../core/failure.dart';
import '../../core/theme.dart';
import '../../domain/entities/entities.dart';
import '../../domain/entities/hail.dart';
import '../../domain/entities/journey.dart';
import '../../domain/entities/saved.dart';
import '../../domain/logic/plan_logic.dart';
import '../../domain/logic/trip_logic.dart';
import '../../domain/logic/trip_start.dart';
import '../../domain/usecases/usecases.dart';
import '../access.dart';
import '../kit/hail.dart';
import '../kit/icons.dart';
import '../kit/links.dart';
import '../kit/motion.dart';
import '../kit/problem.dart';
import '../kit/widgets.dart';
import '../map/map_scene.dart';
import '../metro/metro_host.dart';
import '../metro/remind.dart';
import '../nearby/nearby_page.dart';
import '../saved_cubit.dart';
import '../search/place_search_page.dart';
import '../shell/nav.dart';
import '../trip/start_trip_button.dart';
import 'plan_cubit.dart';

String segName(JourneySeg s) => switch (s) { BusSeg(:final option) => option.ride.routeNo, MetroSeg(:final leg) => leg.lineName };
Color segColor(JourneySeg s) =>
    switch (s) { BusSeg(:final option) => tagColor(serviceTag(option.ride.routeNo, option.ride.tags)), MetroSeg(:final leg) => metroColor(leg.lineName) };

/// Minutes until you arrive or, for a later start, how long the trip itself takes.
int tripSecs(Journey j, DateTime now, {required bool later}) {
  final left = j.arriveAt!.difference(now).inSeconds;
  return later ? left - (j.leaveIn ?? 0) : left;
}

/// "AC", "AC, Airport" or nothing for an ordinary bus.
String serviceName(JourneySeg s) => switch (s) {
      BusSeg(:final option) => switch (serviceTag(option.ride.routeNo, option.ride.tags)) {
          'Airport' => 'AC airport bus',
          'AC' => 'AC bus',
          'Feeder' => 'metro feeder',
          _ => '',
        },
      _ => '',
    };

/// What kind of trip it is, in one line under its times.
String tripNotes(Journey j) => [
      '${minsOf(j.walkSecs)} min walk',
      for (final h in [?j.hailStart, ?j.hailEnd]) '${h.kmText} by ${h.kind.label.toLowerCase()}',
      for (final t in {for (final s in j.segs) serviceName(s)}) if (t.isNotEmpty) t,
      if (j.byMetro) 'metro scheduled',
      if (j.arriveAt != null && j.scheduled) 'bus from the timetable',
      if (j.arriveAt != null && j.estimated) 'part estimated',
    ].join(', ');

/// As on the street of a running trip.
const hailColor = Color(0xFFF0C93A);

String _hailText(HailPart h) =>
    '${h.kmText}, about ${minsOf(h.rideSecs)} min and ${minsOf(h.waitSecs)} min for the rider to come';

String leaveText(int secs) => secs < 45 ? 'Leave now' : 'Leave in ${minsOf(secs)} min';

/// Why a live bus is not the one to take.
String missedText(RideOption o, DateTime now) =>
    '${(o.missed!.bus?.vNo ?? '').isEmpty ? 'A bus' : o.missed!.bus!.vNo} is live, but gets to ${o.ride.board.name} at ${clock(now.add(Duration(seconds: o.missed!.eta)))}, ${minsOf(o.missedBy)} min before you';

MapScene tripScene(PlanState s, Journey? j, String key) {
  final from = s.fromPos, to = s.to;
  final me = from, end = to == null ? null : (lat: to.lat, lon: to.lon);
  if (j == null) return MapScene(key: key, fit: [?me, ?end], end: end);
  List<List<double>> pts(JourneySeg g) => switch (g) {
        BusSeg(:final option) => s.segments[rideKey(option.ride)] ?? const [],
        MetroSeg(:final leg) => leg.shape,
      };
  const walk = Color(0xFFB9C6FF);
  final a = j.segs.first, z = j.segs.last;
  final lines = [
    for (final g in j.segs)
      // A bus without its road yet draws nothing: a straight line would jump when the road comes.
      if (g is BusSeg || pts(g).length > 1 ? pts(g) : [[g.fromLat, g.fromLon], [g.toLat, g.toLon]] case final p when p.length > 1) ...[
        SceneLine(p, segColor(g), width: g is MetroSeg ? 8 : 6),
        // A white core marks rails, so a train never looks like a bus of a similar colour.
        if (g is MetroSeg) SceneLine(p, Colors.white, width: 2),
      ],
  ];
  return MapScene(
    key: '$key${j.key}',
    top: key == 'trip' ? 130 : 210,
    fit: [?me, ?end, for (final g in j.segs) ...[(lat: g.fromLat, lon: g.fromLon), (lat: g.toLat, lon: g.toLon)]],
    lines: [
      ...lines,
      if (me != null) SceneLine([[me.lat, me.lon], [a.fromLat, a.fromLon]], j.hailStart == null ? walk : hailColor, dashed: true),
      for (var i = 1; i < j.segs.length; i++)
        SceneLine([[j.segs[i - 1].toLat, j.segs[i - 1].toLon], [j.segs[i].fromLat, j.segs[i].fromLon]], walk, dashed: true),
      if (end != null && j.remainingM == null) SceneLine([[z.toLat, z.toLon], [end.lat, end.lon]], j.hailEnd == null ? walk : hailColor, dashed: true),
    ],
    pin: (lat: a.fromLat, lon: a.fromLon),
    end: end,
    metro: j.segs.any((g) => g is MetroSeg),
    stationIds: {for (final g in j.segs) if (g is MetroSeg) ...[g.leg.from.id, g.leg.to.id]},
    buses: [
      for (final g in j.segs)
        if (g is BusSeg)
          if (g.option.seen?.bus case final b?) sceneBus(b, g.option.ride.routeNo, tags: g.option.ride.tags),
    ],
  );
}

class PlanPage extends StatelessWidget {
  const PlanPage({super.key});

  Future<void> _pick(BuildContext context, {required bool from}) async {
    final plan = context.read<PlanCubit>();
    final p = await pickPlace(context, from ? 'Starting from?' : 'Where to?', allowMe: from, routes: !from);
    if (p == null) return;
    if (p.place != null) sl<SavedCubit>().addRecent(p.place!);
    if (from) {
      plan.setFrom(p.place);
    } else if (p.place != null) {
      plan.setTo(p.place);
    }
  }

  void _when(BuildContext context) {
    final plan = context.read<PlanCubit>(), now = DateTime.now();
    showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Leave when?', style: T.title),
            const SizedBox(height: 12),
            Wrap(spacing: 8, runSpacing: 2, children: [
              for (final m in const [0, 15, 30, 60, 120, 180])
                AppChip(m == 0 ? 'Now' : clock(now.add(Duration(minutes: m))),
                    on: m == 0 ? plan.state.when == null : plan.state.when != null && (plan.state.when!.difference(now).inMinutes - m).abs() < 2,
                    onTap: () {
                      Navigator.of(ctx).pop();
                      plan.setWhen(m == 0 ? null : now.add(Duration(minutes: m)));
                    }),
            ]),
            const SizedBox(height: 10),
            const Text('Live buses only help for the next half hour. Later trips use scheduled times.', style: T.meta),
          ]),
        ),
      ),
    );
  }

  Future<void> _set(BuildContext context, bool home) async {
    final p = await pickPlace(context, home ? 'Where is home?' : 'Where is work?');
    if (p?.place == null) return;
    home ? sl<SavedCubit>().setHome(p!.place) : sl<SavedCubit>().setWork(p!.place);
  }

  @override
  Widget build(BuildContext context) => BlocBuilder<SavedCubit, Saved>(
        builder: (context, saved) => BlocBuilder<PlanCubit, PlanState>(
          builder: (context, s) {
            final c = context.read<PlanCubit>(), to = s.to;
            Widget place(String t, bool end, VoidCallback onTap, {bool empty = false}) => Tap(
                  onTap: onTap,
                  child: SizedBox(
                    height: 45,
                    child: Row(spacing: 11, children: [
                      Container(width: 10, height: 10, decoration: BoxDecoration(color: end ? AppColors.live : AppColors.accent, borderRadius: BorderRadius.circular(end ? 3 : 5))),
                      Expanded(child: Text(t, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 16, color: empty ? AppColors.muted : AppColors.text))),
                    ]),
                  ),
                );
            return MapView(
              scene: tripScene(s, s.mapped, 'plan${s.from?.name}${to?.name}'),
              top: Container(
                padding: const EdgeInsets.fromLTRB(14, 3, 4, 3),
                decoration: BoxDecoration(
                    color: AppColors.panel,
                    borderRadius: BorderRadius.circular(18),
                    boxShadow: const [BoxShadow(color: Color(0x88000000), blurRadius: 18, offset: Offset(0, 6))]),
                child: Row(children: [
                  Expanded(
                    child: Column(children: [
                      place(s.from?.name ?? 'My location', false, () => _pick(context, from: true)),
                      const Divider(height: 1, color: AppColors.line),
                      place(to?.name ?? 'Where to?', true, () => _pick(context, from: false), empty: to == null),
                    ]),
                  ),
                  IconTap('swap', spin: true, label: 'Swap start and destination', onTap: to == null ? null : c.swap),
                ]),
              ),
              header: to == null
                  ? const Text('Where are you going?', style: T.title)
                  : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Chips(children: [
                        AppChip(s.when == null ? 'Leave now' : 'Leave ${clock(s.when!)}', icon: 'clock', on: s.when != null, onTap: () => _when(context)),
                        AppChip('Metro', on: s.includeMetro, onTap: () {
                          sl<SavedCubit>().setIncludeMetro(!s.includeMetro);
                          c.setIncludeMetro(!s.includeMetro);
                        }),
                        AppChip('2 buses', on: s.includeTwoBus, onTap: () {
                          sl<SavedCubit>().setIncludeTwoBus(!s.includeTwoBus);
                          c.setIncludeTwoBus(!s.includeTwoBus);
                        }),
                        AppChip('Walk up to ${s.walkMaxMins} min', onTap: () {
                          final n = {10: 15, 15: 25, 25: 10}[s.walkMaxMins] ?? 15;
                          sl<SavedCubit>().setWalkMax(n);
                          c.setWalkMax(n);
                        }),
                      ]),
                      const SizedBox(height: 4),
                      Segments(
                          items: const {PlanSort.fastest: 'Fastest', PlanSort.leastWalking: 'Less walking', PlanSort.cheapest: 'Cheapest'},
                          value: s.sort,
                          onChanged: c.setSort),
                    ]),
              children: to == null
                  ? [
                      AppRow(
                          first: true,
                          leading: const AppIcon('home'),
                          title: 'Home',
                          sub: saved.home?.name ?? 'Tap to set',
                          onTap: () => saved.home == null ? _set(context, true) : c.setTo(saved.home)),
                      AppRow(
                          leading: const AppIcon('work'),
                          title: 'Work',
                          sub: saved.work?.name ?? 'Tap to set',
                          onTap: () => saved.work == null ? _set(context, false) : c.setTo(saved.work)),
                      for (final p in saved.recents) AppRow(leading: const AppIcon('clock'), title: p.name, sub: p.detail, onTap: () => c.setTo(p)),
                      if (saved.recents.isEmpty) Padding(padding: const EdgeInsets.only(top: 14), child: BigButton('Search for a place', onTap: () => _pick(context, from: false))),
                    ]
                  : [
                      if (s.loading)
                        const Loading(rows: 4)
                      else if (s.noLocation)
                        Problem(s.error ?? const Failure.of(FailureKind.locationOff),
                            body: s.error?.fix == Fix.retry
                                ? 'Try again near a window, or choose where you are starting from.'
                                : '${s.error?.kind == FailureKind.locationDenied ? 'Allow it' : 'Turn on Location Services'} in Settings, or choose where you are starting from.',
                            more: [BigButton('Choose a start', quiet: s.error?.fix != Fix.retry, onTap: () => _pick(context, from: true))],
                            onRetry: c.plan)
                      else ...[
                        if (s.error case final f?)
                          if (s.journeys.isEmpty)
                            Problem(f, what: 'Could not plan this trip', onRetry: c.plan)
                          else
                            Notice(f, what: 'Some buses could not be loaded', body: 'This is what we have so far. Try again for the rest.', onRetry: c.plan),
                        if (s.planned) _Results(s, key: ValueKey('${to.lat},${to.lon},${s.fromPos}')) else for (final (i, j) in s.journeys.indexed) _card(to, i, j),
                      ],
                    ],
            );
          },
        ),
      );
}

Widget _card(Place to, int i, Journey j, {bool best = true, bool checking = false}) =>
    Enter(key: ValueKey(j.key), id: 'trip${to.lat}${j.key}', index: i, child: JourneyCard(j, best: best && i == 0, index: i, checking: checking));

/// The ways there: a summary, the ones you can catch, the rest on request, then those that only get you closer.
class _Results extends StatefulWidget {
  const _Results(this.s, {super.key});
  final PlanState s;
  @override
  State<_Results> createState() => _ResultsState();
}

class _ResultsState extends State<_Results> {
  bool _all = false;

  @override
  Widget build(BuildContext context) {
    final s = widget.s, to = s.to!, c = context.read<PlanCubit>();
    final ok = [for (final j in s.journeys) if (j.arriveAt != null) j], idle = [for (final j in s.journeys) if (j.arriveAt == null) j];
    final soonest = ok.isEmpty ? null : ok.map((j) => j.arriveAt!).reduce((a, b) => a.isBefore(b) ? a : b);
    final open = _all || !s.settled || ok.isEmpty && idle.length < 4;
    final closer = s.closer.take(4).toList();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (soonest != null)
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Row(children: [
            LiveDot(live: s.settled),
            Expanded(
              child: Text(
                  '${ok.length} ${ok.length == 1 ? 'way' : 'ways'}, best arrives ${clock(soonest)}'
                  '${closer.isEmpty ? '' : ', ${closer.length} more get you closer'}',
                  style: T.meta),
            ),
          ]),
        )
      else if (!s.settled)
        const Row(children: [LiveDot(live: false), Expanded(child: Text('Checking live buses', style: T.meta))]),
      if (s.twoBusOnly) const Padding(padding: EdgeInsets.only(top: 8), child: Text('Nothing simpler can be caught right now, so these take 2 buses or more.', style: T.soft)),
      for (final (i, j) in ok.indexed) _card(to, i, j),
      if ((s.whole, s.fromPos) case (final h?, final at?))
        AppRow(
          leading: const AppIcon('bike'),
          title: '${h.kind.label} all the way',
          sub: '${h.kmText}, ${h.fareText}',
          trailing: EtaText(h.secs, size: 22, color: AppColors.text),
          onTap: () => _bookWhole(context, HailOffer(part: h, fromName: s.from?.name ?? 'My location', toName: to.name, from: at, to: (lat: to.lat, lon: to.lon))),
        ),
      if (open) for (final (i, j) in idle.indexed) _card(to, ok.length + i, j, checking: !s.settled),
      if (!open && idle.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: BigButton('Show ${idle.length} more with no bus right now', quiet: true, onTap: () => setState(() => _all = true)),
        ),
      if (s.settled && liveDown) Padding(padding: const EdgeInsets.only(top: 10), child: Notice(const Failure.of(FailureKind.liveDown), onRetry: c.plan)),
      if (s.settled && s.journeys.isEmpty && closer.isEmpty && s.twoBusHidden == 0)
        Empty('No way found', s.includeMetro ? 'No bus or metro links these places right now. Try another time or a nearby place.' : 'Try turning metro on.',
            actions: [BigButton('Choose another place', onTap: () => goWhereTo(context))]),
      if (s.settled && s.twoBusHidden > 0)
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: BigButton('${s.twoBusHidden} more with 2 buses or more', quiet: true, onTap: () {
            sl<SavedCubit>().setIncludeTwoBus(true);
            c.setIncludeTwoBus(true);
          }),
        ),
      if (closer.isNotEmpty) ...[
        const Section('Gets you closer'),
        for (final (i, j) in closer.indexed) _card(to, i, j, best: false),
      ],
    ]);
  }
}

void _bookWhole(BuildContext context, HailOffer o) => showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${o.part.kind.label} to ${o.toName}', style: T.title),
            const SizedBox(height: 6),
            Text(_hailText(o.part), style: T.meta),
            HailButtons(o),
          ]),
        ),
      ),
    );

class JourneyCard extends StatelessWidget {
  const JourneyCard(this.j, {super.key, this.best = false, this.index = 0, this.checking = false});

  /// Live buses may still turn up.
  final bool checking;
  final int index;
  final Journey j;
  final bool best;

  @override
  Widget build(BuildContext context) {
    final arrive = j.arriveAt, leave = j.goIn, now = DateTime.now();
    final total = arrive == null ? 0 : arrive.difference(now).inSeconds - (j.leaveIn ?? 0);
    int flex(int secs) => (secs / 30).round().clamp(1, 1000);
    // Wide enough to read the number on a short hop at the end of a long trip.
    int ride(JourneySeg g) => flex([g.dep == null || g.arr == null ? 600 : g.arr!.difference(g.dep!).inSeconds, total ~/ 7].reduce((a, b) => a > b ? a : b));
    final walkColor = leave != null && leave < 90 ? AppColors.warn : (best ? AppColors.live : AppColors.muted);
    return Tap(
      onTap: () {
        context.read<PlanCubit>().selectJourney(j.key);
        sl<Nav>().push(TripRef(j.key));
      },
      child: Container(
        padding: EdgeInsets.fromLTRB(0, 13, 0, arrive == null ? 13 : 4),
        decoration: BoxDecoration(border: best ? null : const Border(top: BorderSide(color: AppColors.line))),
        child: Column(children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 2, children: [
                Text(
                    arrive == null
                        ? '${j.segs.map(segName).join(' + ')}${checking ? '' : ', no bus right now'}'
                        : j.remainingM == null
                            ? 'Arrive ${clock(arrive)}'
                            : j.segs.last.toName,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: best ? T.title : T.item),
                if (j.remainingM != null) Text('${kmToGo(j).toStringAsFixed(1)} km to go from there', style: T.meta),
                Text(leave == null ? (checking ? 'Checking live buses' : (j.bus?.missed == null ? 'Nothing live you can catch' : missedText(j.bus!, DateTime.now()))) : leaveText(leave),
                    style: leave == null ? T.meta : TextStyle(fontSize: 15, fontWeight: FontWeight.w500, color: walkColor)),
                if (arrive != null) Text(tripNotes(j), style: T.meta),
              ]),
            ),
            Column(crossAxisAlignment: CrossAxisAlignment.end, spacing: 3, children: [
              if (arrive != null) EtaText(tripSecs(j, now, later: context.read<PlanCubit>().state.when != null), size: best ? 29 : 22, color: AppColors.text),
              if (j.fareText case final fare?) Text(fare, style: T.meta),
            ]),
          ]),
          if (arrive != null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: SizedBox(
                height: 30,
                child: Unroll(index: index, child: Row(spacing: 3, children: [
                  Expanded(flex: flex(j.walkStart), child: j.hailStart == null ? const _WalkBar() : _HailBar(j.hailStart!)),
                  for (final (i, g) in j.segs.indexed) ...[
                    if (i > 0) const SizedBox(width: 12, child: _WalkBar()),
                    Expanded(
                      flex: ride(g),
                      child: Container(
                        constraints: const BoxConstraints(minWidth: 54),
                        alignment: Alignment.center,
                        decoration: BoxDecoration(color: segColor(g), borderRadius: BorderRadius.circular(6)),
                        child: FittedBox(fit: BoxFit.scaleDown, child: Text(segName(g), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Colors.white))),
                      ),
                    ),
                  ],
                  if (j.remainingM == null) Expanded(flex: flex(j.walkEnd), child: j.hailEnd == null ? const _WalkBar() : _HailBar(j.hailEnd!)),
                ])),
              ),
            ),
        ]),
      ),
    );
  }
}

class _HailBar extends StatelessWidget {
  const _HailBar(this.part);
  final HailPart part;
  @override
  Widget build(BuildContext context) => Container(
        constraints: const BoxConstraints(minWidth: 44),
        alignment: Alignment.center,
        decoration: BoxDecoration(color: hailColor, borderRadius: BorderRadius.circular(6)),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(part.kind.label, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Color(0xFF111111))),
        ),
      );
}

/// Walking, as diagonal stripes.
class _WalkBar extends StatelessWidget {
  const _WalkBar();
  @override
  Widget build(BuildContext context) => ClipRRect(borderRadius: BorderRadius.circular(6), child: const SizedBox.expand(child: CustomPaint(painter: _Stripes())));
}

class _Stripes extends CustomPainter {
  const _Stripes();
  @override
  void paint(Canvas c, Size s) {
    c
      ..clipRect(Offset.zero & s)
      ..drawRect(Offset.zero & s, Paint()..color = const Color(0xFF333333));
    final p = Paint()
      ..color = const Color(0xFF555555)
      ..strokeWidth = 4;
    for (var x = -s.height; x < s.width + s.height; x += 11) {
      c.drawLine(Offset(x, s.height + 2), Offset(x + s.height + 4, -2), p);
    }
  }

  @override
  bool shouldRepaint(_Stripes o) => false;
}

/// The steps of one trip.
class TripView extends StatelessWidget {
  const TripView(this.id, {super.key});
  final String id;

  @override
  Widget build(BuildContext context) => MetroHost(
        builder: (context, _, now) => BlocBuilder<PlanCubit, PlanState>(builder: (context, s) {
          final j = [...s.journeys, ...s.closer].where((j) => j.key == id).firstOrNull, to = s.to?.name ?? '';
          final top = TopBar.back(context, children: [Expanded(child: Text('To $to', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 17)))]);
          if (j == null) {
            return MapView(scene: tripScene(s, null, 'trip'), top: top, header: const SizedBox.shrink(), children: [
              Empty('This trip is no longer available', 'The times have changed.', actions: [BigButton('See other trips', onTap: sl<Nav>().back)])
            ]);
          }
          final leave = j.goIn, arrive = j.arriveAt, bus = j.trackable ?? j.bus, end = s.to;
          LatLon start(JourneySeg g) => (lat: g.fromLat, lon: g.fromLon);
          final last = j.segs.last;
          final steps = <Widget>[
            if (j.hailStart case final h?)
              _Step('bike', '${h.kind.label} to ${j.segs.first.fromName}${j.segs.first is MetroSeg ? ' metro' : ''}', _hailText(h), leave == null ? null : now.add(Duration(seconds: leave < 0 ? 0 : leave)),
                  color: hailColor,
                  link: s.fromPos == null ? null : HailButtons(HailOffer(part: h, fromName: s.from?.name ?? 'My location', toName: j.segs.first.fromName, from: s.fromPos!, to: start(j.segs.first))))
            else
            _Step('walk', 'Walk to ${j.segs.first.fromName}${j.segs.first is MetroSeg ? ' metro' : ''}', '${minsOf(j.walkStart)} min',
                leave == null ? null : now.add(Duration(seconds: leave < 0 ? 0 : leave)),
                link: DirectionsLink(start(j.segs.first))),
            for (final (i, g) in j.segs.indexed) ...[
              if (i > 0 && g is MetroSeg && j.segs[i - 1] is MetroSeg)
                _Step('walk', 'Change at ${g.fromName}', 'About 4 min', null)
              else if (i > 0 && g.walkBefore < 30 && g is BusSeg && j.segs[i - 1] is BusSeg)
                _Step('walk', 'Change at ${g.fromName}', 'Same stop', null)
              else if (i > 0)
                _Step('walk', 'Walk to ${g.fromName}${g is MetroSeg ? ' metro' : ''}', '${minsOf(g.walkBefore)} min', null, link: DirectionsLink(start(g))),
              switch (g) {
                BusSeg(:final option) => _Step(
                    'track',
                    option.ride.routeNo,
                    [
                      if (option.bus?.bus != null)
                        '${option.bus!.bus!.vNo}, live'
                      else if (option.missed != null)
                        '${missedText(option, now)}${g.dep == null ? '' : g.scheduled ? '. The timetable has the next one at ${clock(g.dep!)}' : '. The one after is not live yet, so ${clock(g.dep!)} is a guess'}'
                      else if (g.dep == null)
                        s.settled ? 'No live bus coming yet' : 'Checking live buses'
                      else if (g.scheduled)
                        'From the timetable, not live yet. About ${minsOf(option.rideSecs)} min ride'
                      else
                        'About ${minsOf(option.rideSecs)} min ride, no live bus yet, estimated',
                      'Get off at ${g.toName}',
                    ].join('\n'),
                    g.dep,
                    approx: g.estimated,
                    color: segColor(g)),
                MetroSeg(:final leg) => _Step('metro', '${leg.lineName} Line to ${leg.towards}',
                    '${leg.stops} ${leg.stops == 1 ? 'stop' : 'stops'}, get off at ${g.toName}. Scheduled.', g.dep,
                    color: segColor(g)),
              },
            ],
            if (j.remainingM == null) ...[
              if (j.hailEnd case final h?)
                _Step('bike', '${h.kind.label} to $to', '${_hailText(h)}. Book it when you are about ${minsOf(h.waitSecs)} min from ${last.toName}.', arrive?.subtract(Duration(seconds: j.walkEnd)),
                    approx: true,
                    color: hailColor,
                    link: end == null ? null : HailButtons(HailOffer(part: h, fromName: last.toName, toName: to, from: (lat: last.toLat, lon: last.toLon), to: (lat: end.lat, lon: end.lon))))
              else
              _Step('walk', 'Walk to $to', '${minsOf(j.walkEnd)} min', arrive?.subtract(Duration(seconds: j.walkEnd)),
                  approx: j.estimated, link: end == null ? null : DirectionsLink((lat: end.lat, lon: end.lon))),
              _Step('flag', to, 'You are there', arrive, approx: j.estimated, last: true),
            ] else
              _Step('flag', '${kmToGo(j).toStringAsFixed(1)} km still to go', 'By auto, taxi or another bus from ${last.toName}', arrive,
                  approx: j.estimated,
                  last: true,
                  link: end == null ? null : DirectionsLink((lat: end.lat, lon: end.lon), from: (lat: last.toLat, lon: last.toLon))),
          ];
          Future<VoidCallback?> follow(RideOption bus) async {
            final err = await context.read<PlanCubit>().track(option: bus, alertMins: sl<SavedCubit>().state.alertMins);
            final done = err == null ? await trackedText(bus.ride.routeNo) : '';
            if (!context.mounted) return null;
            return () {
              if (err != null) return showFailure(context, err, what: 'Could not track ${bus.ride.routeNo}');
              toast(context, done);
              sl<Nav>().go(AppTab.tracking);
            };
          }

          Widget track(RideOption bus) => RideButton(
                bus.seen == null ? (bus.scheduled ? 'Scheduled, nothing to track yet' : 'No live bus to track') : 'Track ${bus.ride.routeNo}',
                livery: serviceTag(bus.ride.routeNo, bus.ride.tags),
                onRide: bus.seen == null ? null : () => follow(bus),
              );
          final first = j.segs.first, me = s.fromPos;
          final from = s.from ?? (me == null ? null : Place(name: 'My location', lat: me.lat, lon: me.lon));
          final trip = s.when != null || from == null || end == null || !sl.isRegistered<StartTrip>()
              ? null
              : tripStartOf(j, from, end, others: [for (final o in [...s.journeys, ...s.closer]) if (o.key != j.key) o]);
          final both = j.trackable != null && first is MetroSeg;
          final stacked = MediaQuery.sizeOf(context).width < 354 || MediaQuery.textScalerOf(context).scale(10) > 13;
          final quiet = [
            if (j.trackable case final b?) _Quiet('Track ${b.ride.routeNo}', () => follow(b)),
            if (first is MetroSeg) _Quiet(both && !stacked ? 'Remind me' : 'Remind me to leave', () => remindMetro(context, first.fromName, first.leg.dep, j.walkStart)),
          ];
          return MapView(
            scene: tripScene(s, j, 'trip'),
            top: top,
            header: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(arrive == null ? (s.settled ? 'No bus right now' : 'Checking live buses') : '${j.remainingM == null ? 'Arrive' : 'Gets you closer by'} ${clock(arrive)}', style: T.title),
                  if (leave != null)
                    Text(leaveText(leave), style: TextStyle(fontSize: 16, fontWeight: FontWeight.w500, color: leave < 90 ? AppColors.warn : AppColors.live)),
                  Text(tripNotes(j), style: T.meta),
                ]),
              ),
              Column(crossAxisAlignment: CrossAxisAlignment.end, spacing: 3, children: [
                if (arrive != null) EtaText(tripSecs(j, now, later: s.when != null), color: AppColors.text),
                if (j.fareText case final fare?) Text(fare, style: T.meta),
              ]),
            ]),
            cta: trip != null
                ? MediaQuery.withClampedTextScaling(
                    maxScaleFactor: 1.2,
                    child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 8, children: [
                      StartTripButton(trip),
                      if (stacked) ...quiet else if (quiet.isNotEmpty) Row(spacing: 8, children: [for (final q in quiet) Expanded(child: q)]),
                    ]),
                  )
                : first is MetroSeg
                ? Column(mainAxisSize: MainAxisSize.min, spacing: 8, children: [
                    if (j.trackable case final b?) track(b),
                    _Remind(first, j.walkStart),
                  ])
                : track(bus!),
            children: steps,
          );
        }),
      );
}

class _Dashes extends CustomPainter {
  const _Dashes();
  @override
  void paint(Canvas c, Size s) {
    for (var y = 0.0; y < s.height; y += 11) {
      c.drawRect(Rect.fromLTWH(0, y, s.width, (s.height - y).clamp(0, 5)), Paint()..color = const Color(0xFF777777));
    }
  }

  @override
  bool shouldRepaint(_Dashes o) => false;
}

/// A second choice under the main button.
class _Quiet extends StatefulWidget {
  const _Quiet(this.text, this.act);
  final String text;
  final RideAction act;
  @override
  State<_Quiet> createState() => _QuietState();
}

class _QuietState extends State<_Quiet> {
  bool _busy = false;

  Future<void> _go() async {
    setState(() => _busy = true);
    try {
      (await widget.act())?.call();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => BigButton(widget.text, quiet: true, small: true, onTap: _busy ? null : _go);
}

class _Remind extends StatelessWidget {
  const _Remind(this.seg, this.walk);
  final MetroSeg seg;
  final int walk;
  @override
  Widget build(BuildContext context) => RideButton('Remind me to leave',
      kind: 'metro', livery: seg.leg.lineName, onRide: () => remindMetro(context, seg.fromName, seg.leg.dep, walk));
}

class _Step extends StatelessWidget {
  const _Step(this.icon, this.title, this.sub, this.at, {this.color, this.last = false, this.approx = false, this.link});

  /// [at] is a guess.
  final bool approx;
  final Widget? link;
  final String icon, title, sub;
  final DateTime? at;
  final Color? color;
  final bool last;

  @override
  Widget build(BuildContext context) => IntrinsicHeight(
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SizedBox(
            width: 30,
            child: Column(children: [
              const SizedBox(height: 10),
              AppIcon(icon),
              if (!last)
                Expanded(
                  child: Container(
                    width: 6,
                    margin: const EdgeInsets.only(top: 5),
                    decoration: color == null ? null : BoxDecoration(color: color, borderRadius: BorderRadius.circular(3)),
                    child: color == null ? const CustomPaint(painter: _Dashes()) : null,
                  ),
                ),
            ]),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(0, 10, 8, 14),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(title, style: T.item), Text(sub, style: T.meta), ?link]),
            ),
          ),
          if (at != null) Padding(padding: const EdgeInsets.only(top: 13), child: Text('${approx ? '~' : ''}${clock(at!)}', style: T.meta)),
        ]),
      );
}
