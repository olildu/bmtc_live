import 'dart:async';

import '../../domain/entities/entities.dart';
import '../../domain/entities/metro.dart';
import '../../domain/entities/saved.dart';
import '../../domain/entities/trip.dart';
import '../../domain/repositories/journey_repository.dart';

/// Asks the planner chosen in the settings, and the other one when that has no answer. Every question goes its own way,
/// so answers of two searches can't mix.
class SwitchingJourneyRepository implements JourneyRepository {
  final JourneyRepository own; final JourneyRepository chalo; final TripPlanner Function() choice; final Duration patience;
  const SwitchingJourneyRepository({required this.own, required this.chalo, required this.choice, this.patience = const Duration(seconds: 8)});

  @override
  Future<List<Place>> searchPlaces(String q) => chalo.searchPlaces(q);

  @override
  Future<FoundTrips> trips(Place from, Place to, {DateTime? at}) =>
      _ask((r) => r.trips(from, to, at: at), (f) => f.rides.isEmpty && f.plans.isEmpty);

  @override
  Future<List<Ride>> directRides(Place from, Place to) => _ask((r) => r.directRides(from, to), (l) => l.isEmpty);

  @override
  Future<List<StationRide>> ridesToStations(Place from, List<MetroStation> stations) async =>
      stations.isEmpty ? const [] : _ask((r) => r.ridesToStations(from, stations), (l) => l.isEmpty);

  Future<T> _ask<T>(Future<T> Function(JourneyRepository) ask, bool Function(T) nothing) async {
    if (choice() == TripPlanner.chalo) {
      try {
        return await ask(chalo);
      } catch (_) {
        try {
          return await ask(own).timeout(patience);
        } catch (_) {}
        rethrow;
      }
    }
    final mine = Future.sync(() => ask(own));
    try {
      final found = await mine.timeout(patience);
      if (!nothing(found)) return found;
    } catch (_) {}
    try {
      return await ask(chalo);
    } catch (_) {
      // A slow answer, or that there is no way, says more than Chalo's error.
      try {
        return await mine.timeout(patience);
      } catch (_) {}
      rethrow;
    }
  }
}
