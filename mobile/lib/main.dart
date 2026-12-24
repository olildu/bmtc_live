import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import 'core/di.dart';
import 'core/theme.dart';
import 'data/datasources/chalo_socket.dart';
import 'domain/entities/saved.dart';
import 'domain/usecases/usecases.dart';
import 'presentation/nearby/nearby_cubit.dart';
import 'presentation/onboarding/onboarding_page.dart';
import 'presentation/plan/plan_cubit.dart';
import 'presentation/saved_cubit.dart';
import 'presentation/shell/nav.dart';
import 'presentation/shell/shell.dart';
import 'presentation/tracking/tracking_cubit.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  await initDi();
  // Lives as long as the app.
  AppLifecycleListener(onResume: sl<ChaloSocket>().kick);
  sl.registerLazySingleton(Nav.new);
  await sl<RestoreTracking>()();
  if (sl<WatchTrackedBuses>().current.isNotEmpty) sl<Nav>().go(AppTab.tracking);
  runApp(const BmtcLiveApp());
}

class BmtcLiveApp extends StatelessWidget {
  const BmtcLiveApp({super.key});

  @override
  Widget build(BuildContext context) {
    final saved = sl<SavedCubit>();
    return MultiBlocProvider(
      providers: [
        BlocProvider.value(value: saved),
        BlocProvider(create: (_) => TrackingCubit()),
        BlocProvider(
          create: (_) {
            final c = NearbyCubit();
            if (saved.state.onboarded) c.load();
            return c;
          },
        ),
        BlocProvider(
            create: (_) => PlanCubit()
              ..setIncludeMetro(saved.state.includeMetro)
              ..setWalkMax(saved.state.walkMaxMins)),
      ],
      child: MaterialApp(
        title: 'BMTC Live',
        debugShowCheckedModeBanner: false,
        theme: buildTheme(),
        themeMode: ThemeMode.dark,
        darkTheme: buildTheme(),
        home: AnnotatedRegion(
          value: SystemUiOverlayStyle.light,
          child: BlocBuilder<SavedCubit, Saved>(
            buildWhen: (a, b) => a.onboarded != b.onboarded,
            builder: (context, s) => s.onboarded
                ? const Shell()
                : OnboardingPage(onDone: () {
                    saved.setOnboarded();
                    context.read<NearbyCubit>().load();
                  }),
          ),
        ),
      ),
    );
  }
}
