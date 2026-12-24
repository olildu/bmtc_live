import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import 'core/di.dart';
import 'core/theme.dart';
import 'presentation/nearby/nearby_cubit.dart';
import 'presentation/plan/plan_cubit.dart';
import 'presentation/saved_cubit.dart';
import 'presentation/tracking/tracking_cubit.dart';
import 'scenes/scene_kit.dart';
import 'scenes/scenes.dart';

/// The app on fixed data, one scene at a time: `flutter run -t lib/main_scenes.dart`. main.dart never imports this, so
/// no scene can reach the shipped app.
void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(SceneApp(scenes: scenes, frame: sceneFrame));
}

/// The providers and theme of `BmtcLiveApp`. Change both together.
Widget sceneFrame(BuildContext context, Widget child) => MultiBlocProvider(
      providers: [
        BlocProvider.value(value: sl<SavedCubit>()),
        BlocProvider(create: (_) => TrackingCubit()),
        BlocProvider(create: (_) => NearbyCubit()..load()),
        BlocProvider(create: (_) => PlanCubit()),
      ],
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: buildTheme(),
        themeMode: ThemeMode.dark,
        darkTheme: buildTheme(),
        home: AnnotatedRegion(value: SystemUiOverlayStyle.light, child: child),
      ),
    );
