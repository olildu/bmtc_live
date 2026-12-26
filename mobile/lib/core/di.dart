import 'dart:async';

import 'package:flutter/services.dart';
import 'package:get_it/get_it.dart';
import 'package:http/http.dart' as http;

import '../data/datasources/bmtc_api_remote.dart';
import '../data/datasources/chalo_socket.dart';
import '../data/datasources/live_activity_channel.dart';
import '../data/datasources/location_device.dart';
import '../data/datasources/notifications_local.dart';
import '../data/datasources/rapido_prices.dart';
import '../data/datasources/trip_card_channel.dart';
import '../data/repositories/access_repository_impl.dart';
import '../data/repositories/journey_repository_impl.dart';
import '../data/repositories/live_ids.dart';
import '../data/repositories/live_repository_impl.dart';
import '../data/repositories/live_trip_repository_impl.dart';
import '../data/repositories/location_repository_impl.dart';
import '../data/repositories/metro_repository_impl.dart';
import '../data/repositories/own_journey_repository.dart';
import '../data/repositories/reminder_repository_impl.dart';
import '../data/repositories/route_repository_impl.dart';
import '../data/repositories/saved_repository_impl.dart';
import '../data/repositories/switching_journey_repository.dart';
import '../data/repositories/timetable_repository_impl.dart';
import '../data/repositories/tracking_repository_impl.dart';
import '../data/planner/own_planner_impl.dart';
import '../domain/entities/hail.dart';
import '../domain/entities/saved.dart';
import '../domain/logic/own_planner.dart';
import '../domain/repositories/journey_repository.dart';
import '../domain/repositories/live_activity_gateway.dart';
import '../domain/repositories/live_repository.dart';
import '../domain/repositories/live_trip_repository.dart';
import '../domain/repositories/location_repository.dart';
import '../domain/repositories/metro_repository.dart';
import '../domain/repositories/reminder_repository.dart';
import '../domain/repositories/route_repository.dart';
import '../domain/repositories/saved_repository.dart';
import '../domain/repositories/timetable_repository.dart';
import '../domain/repositories/tracking_repository.dart';
import '../domain/repositories/trip_card_gateway.dart';
import '../domain/usecases/usecases.dart';
import 'failure.dart';
import '../presentation/saved_cubit.dart';
import 'walking.dart';

final sl = GetIt.instance;

Future<void> initDi() async {
  sl
    ..registerLazySingleton(() => http.Client())
    ..registerLazySingleton(() => BmtcApiRemote(sl()))
    ..registerLazySingleton(() => ChaloSocket())
    ..registerLazySingleton(() => NotificationsLocal())
    ..registerLazySingleton(() => LocationDevice())
    ..registerLazySingleton<LiveActivityGateway>(() => LiveActivityChannel())
    ..registerLazySingleton<TripCardGateway>(() => TripCardChannel())
    ..registerLazySingleton(() => RouteRepositoryImpl(sl()))
    ..registerLazySingleton(() => LiveIds(sl<RouteRepositoryImpl>()))
    ..registerLazySingleton<RouteRepository>(() => MatchingRoutes(sl<RouteRepositoryImpl>(), sl()))
    ..registerLazySingleton<OwnPlanner>(() => OwnPlannerImpl(
          load: () => rootBundle.load('assets/timetable.json.gz'),
          metro: () => sl<MetroRepository>().load(),
        ))
    ..registerLazySingleton(() => JourneyRepositoryImpl(sl()))
    ..registerLazySingleton(() => OwnJourneyRepository(sl(), sl(), chalo: sl<JourneyRepositoryImpl>()))
    ..registerLazySingleton<HailPrices>(() => RapidoPrices())
    ..registerLazySingleton<HailRepository>(() => sl<OwnJourneyRepository>())
    ..registerLazySingleton<JourneyRepository>(() {
      return SwitchingJourneyRepository(
        own: sl<OwnJourneyRepository>(),
        chalo: sl<JourneyRepositoryImpl>(),
        choice: () => sl<SavedCubit>().state.planner,
      );
    })
    ..registerLazySingleton<MetroRepository>(() => MetroRepositoryImpl(sl()))
    ..registerLazySingleton<TimetableRepository>(() => TimetableRepositoryImpl(sl()))
    ..registerLazySingleton<SavedRepository>(() => SavedRepositoryImpl())
    ..registerLazySingleton<ReminderRepository>(() => ReminderRepositoryImpl(sl()))
    ..registerLazySingleton<LiveRepository>(() => MatchingLive(LiveRepositoryImpl(sl()), sl()))
    ..registerLazySingleton<LocationRepository>(() => LocationRepositoryImpl(sl()))
    ..registerLazySingleton<TrackingRepository>(() => TrackingRepositoryImpl(
          live: sl(),
          routes: sl(),
          activities: sl(),
          notifications: sl(),
          location: sl(),
        ))
    ..registerLazySingleton<LiveTripRepository>(() => LiveTripRepositoryImpl(
          live: sl(),
          routes: sl(),
          journeys: sl(),
          metro: sl(),
          cards: sl(),
          notifications: sl(),
          location: sl(),
        ))
    ..registerFactory(() => SearchRoutes(sl()))
    ..registerFactory(() => GetRoute(sl()))
    ..registerFactory(() => GetNearby(sl()))
    ..registerFactory(() => GetRouteGroup(sl()))
    ..registerFactory(() => WatchRouteBuses(sl()))
    ..registerFactory(() => WatchEtas(sl()))
    ..registerFactory(() => TrackBus(sl()))
    ..registerFactory(() => UntrackBus(sl()))
    ..registerFactory(() => WatchTrackedBuses(sl()))
    ..registerFactory(() => SetTrackAlert(sl()))
    ..registerFactory(() => SearchPlaces(sl()))
    ..registerFactory(() => FindTrips(sl()))
    ..registerFactory(() => FindDirectRides(sl()))
    ..registerFactory(() => FindHailTrips(sl()))
    ..registerFactory(() => FindStationRides(sl()))
    ..registerFactory(() => LoadMetro(sl()))
    ..registerFactory(() => FindTimetables(sl()))
    ..registerFactory(() => GetTimetable(sl()))
    ..registerFactory(() => FindScheduledBuses(sl()))
    ..registerFactory(() => FindRideTimes(sl()))
    ..registerFactory(() => GetNightBuses(sl()))
    ..registerFactory(() => SetMetroReminder(sl()))
    ..registerFactory(() => LoadSaved(sl()))
    ..registerFactory(() => StoreSaved(sl()))
    ..registerFactory(() => RestoreTracking(sl()))
    ..registerFactory(() => StartTrip(sl()))
    ..registerFactory(() => StopTrip(sl()))
    ..registerFactory(() => WatchTrip(sl()))
    ..registerFactory(() => AnswerOnBus(sl()))
    ..registerFactory(() => ChooseTripBus(sl()))
    ..registerFactory(() => RestoreTrip(sl()))
    ..registerFactory(() => PhoneAccess(AccessRepositoryImpl(notifications: sl(), cards: LiveActivityChannel(), socket: sl())))
    ..registerFactory(() => GetCurrentLocation(sl()));
  final saved = await sl<LoadSaved>()();
  walkPace = saved.walkSpeed.pace;
  hailSeen = saved.hailPrices;
  sl.registerLazySingleton(() => SavedCubit(saved));
  try {
    await sl<NotificationsLocal>().init();
  } catch (e) {
    // Asked for again before anything is shown.
    Failure.from(e);
  }
  // In its own isolate. A failure comes back with the first search.
  if (saved.planner == TripPlanner.own) unawaited(sl<OwnPlanner>().warmUp().catchError((_) {}));
}
