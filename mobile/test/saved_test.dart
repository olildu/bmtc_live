import 'package:bmtc_live/core/di.dart';
import 'package:bmtc_live/core/walking.dart';
import 'package:bmtc_live/data/repositories/saved_repository_impl.dart';
import 'package:bmtc_live/domain/entities/entities.dart';
import 'package:bmtc_live/domain/entities/saved.dart';
import 'package:bmtc_live/domain/usecases/usecases.dart';
import 'package:bmtc_live/presentation/saved_cubit.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final repo = SavedRepositoryImpl();
  Place p(int i) => Place(name: 'P$i', detail: 'd', lat: i + .5, lon: 2);

  setUp(() async {
    await sl.reset();
    sl.registerFactory(() => StoreSaved(repo));
  });

  test('what is saved comes back', () async {
    SharedPreferences.setMockInitialValues({});
    final c = SavedCubit(await repo.load());
    expect((c.state.alertMins, c.state.walkMaxMins, c.state.includeMetro, c.state.onboarded), (5, 15, true, false));
    c
      ..toggleRoute('500-D', to: 'Hebbal')
      ..toggleRoute('G-2', to: 'Brigade Road')
      ..toggleRoute('500-D')
      ..setRouteTo('G-2', 'Kempapura')
      ..setHome(p(1))
      ..setWork(p(2))
      ..setWork(null)
      ..setAlertMins(10)
      ..setWalkMax(25)
      ..setIncludeMetro(false)
      ..setIncludeTwoBus(true)
      ..setPlanner(TripPlanner.chalo)
      ..setWalkSpeed(WalkSpeed.slow)
      ..setOnboarded();
    for (var i = 0; i < 10; i++) {
      c.addRecent(p(i));
    }
    c.addRecent(p(5));
    await pumpEventQueue();
    final s = await repo.load();
    expect((s.includeTwoBus, s.planner, s.walkSpeed), (true, TripPlanner.chalo, WalkSpeed.slow));
    expect(walkPace, 55);
    SavedCubit(const Saved());
    expect(walkPace, normalPace);
    expect(s.routes, {'G-2'});
    expect(s.routeTo, {'G-2': 'Kempapura'}, reason: 'a removed route is forgotten');
    expect((s.home?.name, s.home?.detail, s.home?.lat, s.work), ('P1', 'd', 1.5, null));
    expect((s.alertMins, s.walkMaxMins, s.includeMetro, s.onboarded), (10, 25, false, true));
    expect([for (final r in s.recents) r.name], ['P5', 'P9', 'P8', 'P7', 'P6', 'P4', 'P3', 'P2']);
    expect(s.recents.length, maxRecents);
  });

  test('routes saved before directions were kept still load', () async {
    SharedPreferences.setMockInitialValues({'saved': '{"routes":["KIA-4"]}'});
    final s = await repo.load();
    expect(s.routes, {'KIA-4'});
    expect(s.routeTo, isEmpty);
  });

  test('the own planner is used until another known one is chosen', () async {
    SharedPreferences.setMockInitialValues({'saved': '{"routes":["KIA-4"]}'});
    expect((await repo.load()).planner, TripPlanner.own);
    SharedPreferences.setMockInitialValues({'saved': '{"routes":["KIA-4"],"planner":"other"}'});
    final s = await repo.load();
    expect(s.planner, TripPlanner.own);
    expect(s.routes, {'KIA-4'});
  });

  test('unreadable data starts blank', () async {
    SharedPreferences.setMockInitialValues({'saved': '{"routes":3'});
    expect((await repo.load()).onboarded, isFalse);
  });
}
