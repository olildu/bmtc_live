import 'entities.dart';

const maxRecents = 8;

/// What the app keeps on the phone between runs.
class Saved { final Set<String> routes;

  /// Where each saved route is headed in the direction to show, by route number.
  final Map<String, String> routeTo;
  final Place? home; final Place? work; final List<Place> recents;
  final int alertMins; final int walkMaxMins; final bool includeMetro; final bool includeTwoBus; final bool onboarded;
  const Saved({this.routes = const {}, this.routeTo = const {}, this.home, this.work, this.recents = const [], this.alertMins = 5,
    this.walkMaxMins = 15, this.includeMetro = true, this.includeTwoBus = false, this.onboarded = false});

  /// Home and work are functions so that they can be set to null.
  Saved copyWith({Set<String>? routes, Map<String, String>? routeTo, Place? Function()? home, Place? Function()? work, List<Place>? recents,
          int? alertMins, int? walkMaxMins, bool? includeMetro, bool? includeTwoBus, bool? onboarded}) =>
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
      );
}
