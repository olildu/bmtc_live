import '../../core/walking.dart';
import 'entities.dart';
import 'hail.dart';

const maxRecents = 8;

/// Who works out trips: this app from BMTC's timetable, or Chalo. The other one steps in when it can't.
enum TripPlanner { own, chalo }

/// How fast somebody walks, in metres a minute.
enum WalkSpeed {
  slow(55),
  normal(normalPace),
  fast(100);

  final double pace;
  const WalkSpeed(this.pace);
}

const defaultPlanner = TripPlanner.own;

/// What the app keeps on the phone between runs.
class Saved { final Set<String> routes;

  /// Where each saved route is headed in the direction to show, by route number.
  final Map<String, String> routeTo;
  final Place? home; final Place? work; final List<Place> recents;
  final int alertMins; final int walkMaxMins; final bool includeMetro; final bool includeTwoBus; final bool onboarded; final TripPlanner planner; final WalkSpeed walkSpeed; final HailKind hail;

  /// See [hailSeen].
  final Map<HailKind, List<double>> hailPrices;
  const Saved({this.routes = const {}, this.routeTo = const {}, this.home, this.work, this.recents = const [], this.alertMins = 5,
    this.walkMaxMins = 15, this.includeMetro = true, this.includeTwoBus = false, this.onboarded = false,
    this.planner = defaultPlanner, this.walkSpeed = WalkSpeed.normal, this.hail = HailKind.bike, this.hailPrices = const {}});

  /// Home and work are functions so that they can be set to null.
  Saved copyWith({Set<String>? routes, Map<String, String>? routeTo, Place? Function()? home, Place? Function()? work, List<Place>? recents,
          int? alertMins, int? walkMaxMins, bool? includeMetro, bool? includeTwoBus, bool? onboarded, TripPlanner? planner, WalkSpeed? walkSpeed, HailKind? hail,
          Map<HailKind, List<double>>? hailPrices}) =>
      Saved(
        routes: routes ?? this.routes,
        routeTo: routeTo ?? this.routeTo,
        home: home == null ? this.home : home(),
        work: work == null ? this.work : work(),
        recents: recents ?? this.recents,
        alertMins: alertMins ?? this.alertMins,
        walkMaxMins: walkMaxMins ?? this.walkMaxMins,
        includeMetro: includeMetro ?? this.includeMetro,
        includeTwoBus: includeTwoBus ?? this.includeTwoBus,
        onboarded: onboarded ?? this.onboarded,
        planner: planner ?? this.planner,
        walkSpeed: walkSpeed ?? this.walkSpeed,
        hail: hail ?? this.hail,
        hailPrices: hailPrices ?? this.hailPrices,
      );
}
