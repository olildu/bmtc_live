import 'entities.dart';
import 'hail.dart';
import 'metro.dart';

/// Where someone is on a trip they started.
enum TripPhase {
  leaveSoon, leaveNow, walkToStop, waitBus, getOn, onBus, getReady, getOffNext, change, waitTrain, onMetro, lastWalk, arrived,
  // What can go wrong.
  missedBus, missTrain, noLiveBus, askOnBus, offline, offRoute,
}

/// Green, white and amber on the card: seen live now, from the timetable or a guess, needs you to act.
enum TripTone { live, scheduled, act }

/// [hail] is a bike taxi or auto booked in another app.
enum TripPartKind { walk, bus, metro, hail }

/// One leg of the trip as planned. [walkBefore] is in seconds.
sealed class TripLeg {
  final int walkBefore;
  const TripLeg({required this.walkBefore});
}

/// [options] are all the buses that do this leg, the planned one first. Any of them can be the one you get on.
class TripBusLeg extends TripLeg {
  final List<Ride> options;
  /// The planned times, for when nothing is live.
  final DateTime? dep; final DateTime? arr;
  /// The live bus that was planned, if there was one.
  final String? vehicleKey;
  const TripBusLeg({required this.options, this.dep, this.arr, this.vehicleKey, required super.walkBefore});
  Ride get planned => options.first;
}

class TripMetroLeg extends TripLeg {
  final MetroLeg leg;
  const TripMetroLeg(this.leg, {required super.walkBefore});
}

/// What "Start trip" hands over.
class TripStart {
  final Place from; final Place to; final List<TripLeg> legs;
  /// Seconds. [arriveAt] is null when the plan had no times.
  final int walkEnd; final DateTime? arriveAt;
  /// Metres still to go at the end, if the trip only gets you closer.
  final int? remainingM;
  /// Booked instead of the first walk and the last one.
  final HailPart? hailStart; final HailPart? hailEnd;
  const TripStart({required this.from, required this.to, required this.legs, required this.walkEnd, this.arriveAt, this.remainingM,
    this.hailStart, this.hailEnd});
}

/// A position from the phone. [accuracy] in metres, [speed] in m/s (null when the phone can't tell).
class TripFix {
  final double lat; final double lon; final double accuracy; final double? speed; final DateTime at;
  const TripFix({required this.lat, required this.lon, required this.accuracy, this.speed, required this.at});
}

/// One piece of the thin line across the card. [weight] is its share of the width, [tag] a bus service tag
/// ("AC", "Non-AC"...) or a metro line name ("Yellow"), empty for a walk.
class TripPart {
  final TripPartKind kind; final String tag; final double weight;
  const TripPart(this.kind, {this.tag = '', required this.weight});
}

/// A bus you could take now instead, or as well: [eta] is at the boarding stop. [chosen] is the one being followed.
class TripOption {
  final String routeNo; final String serviceTag; final String vehicleKey; final String? vehicleReg; final DateTime eta; final int? stopsAway;
  /// You can be at the stop in time.
  final bool catchable; final bool chosen;
  const TripOption({required this.routeNo, required this.serviceTag, required this.vehicleKey, this.vehicleReg, required this.eta,
    this.stopsAway, required this.catchable, required this.chosen});
}

/// Everything the lock screen card, the Dynamic Island and the trip page show, in words, so none of them works
/// anything out. Built by the trip engine.
class LiveTrip {
  final TripPhase phase;
  /// The badge: a route number or line name with its [badgeTag], or empty for the walking man / flag.
  final String badge; final String badgeTag; final TripPartKind badgeKind;
  /// "Walk to Tin Factory", "Get off at Central Silk Board, 3 min".
  final String title; final String subtitle;
  /// "4 min", "Now", "+10", and what it counts: "until bus". [compact] is for the Dynamic Island: "4m", "9 stops".
  final String big; final String bigCaption; final TripTone tone; final String compact;
  /// The moment [big] counts to, for "was due" once the card goes stale.
  final DateTime? due;
  final List<TripPart> parts;
  /// How far along [parts]: part index + fraction done of it. 1.5 is halfway through the second part.
  final double position;
  /// Draws the bus or train at [position], else a dot. False while the phone's place is not known.
  final TripPartKind vehicle; final bool vehicleLive;
  /// The bottom row: "1 stop away, live" with a dot in [footTone] (null for no dot), and "Work 10:14".
  final String foot; final TripTone? footTone; final String arrival;
  /// "Also: 500-CA 6 min, V-500D 9 min". Empty when there is no other bus. Shown instead of [foot] while waiting.
  final String also;
  /// The Yes/No question of [TripPhase.askOnBus].
  final bool asks;
  final DateTime updatedAt;
  /// For the trip page.
  final int legIndex; final List<TripOption> options; final int? stopsLeft; final int? walkLeftSecs; final DateTime? arriveAt;
  /// The bike or auto to book now.
  final HailOffer? offer;
  const LiveTrip({required this.phase, this.badge = '', this.badgeTag = '', this.badgeKind = TripPartKind.walk, required this.title,
    this.subtitle = '', this.big = '', this.bigCaption = '', this.tone = TripTone.scheduled, this.compact = '', this.due,
    this.parts = const [], this.position = 0, this.vehicle = TripPartKind.walk, this.vehicleLive = false, this.foot = '', this.footTone,
    this.arrival = '', this.also = '', this.asks = false, required this.updatedAt, this.legIndex = 0, this.options = const [],
    this.stopsLeft, this.walkLeftSecs, this.arriveAt, this.offer});
}

/// Said once, as a notification. [id] is unique within the trip, so the same alert is never sent twice.
class TripAlert {
  final String id; final String title; final String body;
  const TripAlert(this.id, this.title, this.body);
}

/// How closely the phone's place is needed now. [precise] while walking, waiting and near a stop, [relaxed] riding.
enum TripAccuracy { precise, relaxed }

/// What the engine needs to see to decide the next step.
class TripNeeds {
  final Set<({String stopId, String routeId})> etas; final Set<String> routes; final TripAccuracy accuracy;
  const TripNeeds({this.etas = const {}, this.routes = const {}, this.accuracy = TripAccuracy.precise});
}

/// All that is known at one moment. [etas] is by (stop, route), [buses] by route, both as the live feed gives them;
/// [routes] is by route ID and fills in as they load. [fix] is the last one from the phone, whatever its age.
class TripInputs {
  final DateTime now; final TripFix? fix;
  final Map<({String stopId, String routeId}), Map<String, EtaReading>> etas;
  final Map<String, Map<String, LiveBus>> buses;
  final Map<String, RouteInfo> routes;
  /// When anything last came from the live feed.
  final DateTime? feedAt;
  const TripInputs({required this.now, this.fix, this.etas = const {}, this.buses = const {}, this.routes = const {}, this.feedAt});
}

class TripStep {
  final LiveTrip trip; final TripNeeds needs; final List<TripAlert> alerts;
  /// Arrived long enough ago, or given up on: stop following.
  final bool done;
  const TripStep({required this.trip, required this.needs, this.alerts = const [], this.done = false});
}
