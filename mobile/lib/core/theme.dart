import 'package:material_ui/material_ui.dart';

import 'geo.dart';

export 'geo.dart';

class AppColors {
  static const bg = Color(0xFF0E0E0E);
  static const panel = Color(0xFF1A1A1A);
  static const panel2 = Color(0xFF272727);
  static const line = Color(0xFF2C2C2C);
  static const line2 = Color(0xFF3A3A3A);
  static const text = Color(0xFFEDEDED);
  static const soft = Color(0xFFC4C4C4);
  static const muted = Color(0xFF9A9A9A);
  static const faint = Color(0xFF6E6E6E);
  static const accent = Color(0xFF7C9BFF);
  static const accent2 = Color(0xFF7C9BFF);
  static const live = Color(0xFF4ADE80);
  static const warn = Color(0xFFF5B942);
  static const ordinary = Color(0xFF3D63E0);
  static const feeder = Color(0xFFC2741A);
  static const ac = Color(0xFF0F8577);
  /// Red, so an airport bus never looks like the Purple Line.
  static const airport = Color(0xFFC93C30);
  static const night = Color(0xFF1B2550);
}

const mapStyle = 'https://tiles.openfreemap.org/styles/dark';
const bengaluru = (lat: 12.9716, lon: 77.5946);

/// The platform's own page transition, deaf to taps until the page has slid in. Otherwise the second of two quick taps
/// lands on whatever passes under the thumb, such as the new page's Back button.
class _TapSafeTransitions extends PageTransitionsBuilder {
  const _TapSafeTransitions(this._platform);
  final PageTransitionsBuilder _platform;

  @override
  Duration get transitionDuration => _platform.transitionDuration;
  @override
  Duration get reverseTransitionDuration => _platform.reverseTransitionDuration;
  @override
  DelegatedTransitionBuilder? get delegatedTransition => _platform.delegatedTransition;

  @override
  Widget buildTransitions<T>(
          PageRoute<T> route, BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation, Widget child) =>
      _platform.buildTransitions(
        route,
        context,
        animation,
        secondaryAnimation,
        AnimatedBuilder(
          animation: animation,
          builder: (_, page) => AbsorbPointer(absorbing: animation.status == AnimationStatus.forward, child: page),
          child: child,
        ),
      );
}

ThemeData buildTheme() {
  final scheme = const ColorScheme.dark(
    primary: AppColors.accent,
    secondary: AppColors.accent2,
    surface: AppColors.panel,
    onSurface: AppColors.text,
    error: Color(0xFFEF4444),
  );
  return ThemeData(
    textTheme: const TextTheme(
      bodyLarge: TextStyle(letterSpacing: 0),
      bodyMedium: TextStyle(letterSpacing: 0),
    ),
    useMaterial3: true,
    pageTransitionsTheme: PageTransitionsTheme(builders: {
      for (final MapEntry(:key, :value) in const PageTransitionsTheme().builders.entries) key: _TapSafeTransitions(value),
    }),
    brightness: Brightness.dark,
    colorScheme: scheme,
    fontFamily: 'Geist',
    splashFactory: NoSplash.splashFactory,
    scaffoldBackgroundColor: AppColors.bg,
    dividerColor: AppColors.line,
    appBarTheme: const AppBarTheme(
      backgroundColor: AppColors.bg,
      foregroundColor: AppColors.text,
      elevation: 0,
      scrolledUnderElevation: 0,
      titleTextStyle: TextStyle(color: AppColors.text, fontSize: 20, fontWeight: FontWeight.w700),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: AppColors.panel,
      indicatorColor: AppColors.accent.withValues(alpha: 0.18),
      labelTextStyle: WidgetStateProperty.all(const TextStyle(fontSize: 12, color: AppColors.muted)),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: AppColors.panel2,
      hintStyle: const TextStyle(color: AppColors.faint),
      prefixIconColor: AppColors.muted,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(28), borderSide: BorderSide.none),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: AppColors.panel,
      showDragHandle: true,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
    ),
    snackBarTheme: const SnackBarThemeData(
      backgroundColor: AppColors.panel2,
      contentTextStyle: TextStyle(color: AppColors.text),
      behavior: SnackBarBehavior.floating,
    ),
  );
}

String serviceTagFromTags(List<String> tags) {
  final t = tags.map((e) => e.toLowerCase()).join(' ');
  if (t.contains('vayu vajra')) return 'Airport';
  if (t.contains('vajra')) return 'AC';
  return 'Non-AC';
}

String serviceTagFromName(String name) {
  final n = routeNo(name).toUpperCase();
  if (n.startsWith('KIA')) return 'Airport';
  if (n.startsWith('V-')) return 'AC';
  if (n.startsWith('MF-')) return 'Feeder';
  return 'Non-AC';
}

/// The feed tags metro feeders as ordinary buses, so the route number decides first.
String serviceTag(String routeNo, List<String> tags) {
  final byName = serviceTagFromName(routeNo);
  return byName == 'Non-AC' && tags.isNotEmpty ? serviceTagFromTags(tags) : byName;
}

Color metroColor(String line) => switch (line) {
      'Green' => const Color(0xFF23843D),
      'Yellow' => const Color(0xFF8F7000),
      'Pink' => const Color(0xFFC2477F),
      _ => const Color(0xFF9B5DE5),
    };

Color tagColor(String tag) => switch (tag) {
      'Airport' => AppColors.airport,
      'AC' => AppColors.ac,
      'Feeder' => AppColors.feeder,
      _ => AppColors.ordinary,
    };

String fmtEta(int? seconds) {
  if (seconds == null || seconds < 0) return '—';
  if (seconds < 60) return 'Now';
  final m = (seconds / 60).round();
  if (m < 60) return '$m min';
  return '${m ~/ 60} h ${m % 60} min';
}
