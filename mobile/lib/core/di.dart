import 'package:get_it/get_it.dart';
import 'package:http/http.dart' as http;

import '../data/datasources/bmtc_api_remote.dart';
import '../data/datasources/chalo_socket.dart';
import '../data/datasources/live_activity_channel.dart';
import '../data/datasources/location_device.dart';
import '../data/datasources/notifications_local.dart';
import '../data/repositories/journey_repository_impl.dart';
import '../data/repositories/live_repository_impl.dart';
import '../data/repositories/location_repository_impl.dart';
import '../data/repositories/metro_repository_impl.dart';
import '../data/repositories/reminder_repository_impl.dart';
import '../data/repositories/route_repository_impl.dart';
import '../data/repositories/saved_repository_impl.dart';
import '../data/repositories/timetable_repository_impl.dart';
import '../data/repositories/tracking_repository_impl.dart';
import '../domain/repositories/journey_repository.dart';
import '../domain/repositories/live_activity_gateway.dart';
import '../domain/repositories/live_repository.dart';
import '../domain/repositories/location_repository.dart';
import '../domain/repositories/metro_repository.dart';
import '../domain/repositories/reminder_repository.dart';
import '../domain/repositories/route_repository.dart';
import '../domain/repositories/saved_repository.dart';
import '../domain/repositories/timetable_repository.dart';
import '../domain/repositories/tracking_repository.dart';
import '../domain/usecases/usecases.dart';
import '../presentation/saved_cubit.dart';

final sl = GetIt.instance;

Future<void> initDi() async {
  sl
    ..registerLazySingleton(() => http.Client())
    ..registerLazySingleton(() => BmtcApiRemote(sl()))
    ..registerLazySingleton(() => ChaloSocket())
    ..registerLazySingleton(() => NotificationsLocal())
    ..registerLazySingleton(() => LocationDevice())
    ..registerLazySingleton<LiveActivityGateway>(() => LiveActivityChannel())
    ..registerLazySingleton<RouteRepository>(() => RouteRepositoryImpl(sl()))
    ..registerLazySingleton<JourneyRepository>(() => JourneyRepositoryImpl(sl()))
    ..registerLazySingleton<MetroRepository>(() => MetroRepositoryImpl(sl()))
    ..registerLazySingleton<TimetableRepository>(() => TimetableRepositoryImpl(sl()))
    ..registerLazySingleton<SavedRepository>(() => SavedRepositoryImpl())
    ..registerLazySingleton<ReminderRepository>(() => ReminderRepositoryImpl(sl()))
    ..registerLazySingleton<LiveRepository>(() => LiveRepositoryImpl(sl()))
    ..registerLazySingleton<LocationRepository>(() => LocationRepositoryImpl(sl()))
    ..registerLazySingleton<TrackingRepository>(() => TrackingRepositoryImpl(
          live: sl(),
          routes: sl(),
          activities: sl(),
          notifications: sl(),
          location: sl(),
          socket: sl(),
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
    ..registerFactory(() => GetCurrentLocation(sl()));
  final saved = await sl<LoadSaved>()();
  sl.registerLazySingleton(() => SavedCubit(saved));
  await sl<NotificationsLocal>().init();
}
