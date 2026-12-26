import '../entities/live_trip.dart';

enum TripCardAction { onBusYes, onBusNo, end }

/// The Live Activity of a trip: lock screen card and Dynamic Island.
///
/// Method channel `bmtc_live/trip_activity`:
/// - `start {state}` returns the activity id; `update {id, state}`; `end {id, state?}` (with a state the card stays 5
///   minutes); `endAll`.
/// - `takeAction` returns "onBusYes", "onBusNo", "end" or null, and clears it: for a tap made while Dart was not listening.
/// - iOS calls back `action` with the same strings when a card button is tapped.
/// - state: phase, badge, badgeTag, badgeKind, title, subtitle, big, bigCaption, tone, compact, dueMs?, parts [{kind, tag,
///   weight}], position, vehicle, vehicleLive, foot, footTone?, arrival, also, asks, updatedMs. Enums go by their Dart name.
abstract class TripCardGateway {
  Future<String?> start(LiveTrip t);
  Future<void> update(String id, LiveTrip t);
  Future<void> end(String id, {LiveTrip? last});
  Future<void> endAll();
  Future<TripCardAction?> takeAction();
  Stream<TripCardAction> get actions;
}
