import 'package:shared_preferences/shared_preferences.dart';

import 'package:http/http.dart' as http;

import '../../core/di.dart';
import '../../core/theme.dart';

const _key = 'bmtc.mapstyle.v2';

/// OpenFreeMap's dark style is close to black, too dark to read outdoors, so its colours are lifted once and kept.
Future<String> loadMapStyle() async {
  final prefs = await SharedPreferences.getInstance();
  final kept = prefs.getString(_key);
  if (kept != null) return kept;
  try {
    final r = await sl<http.Client>().get(Uri.parse(mapStyle)).timeout(const Duration(seconds: 8));
    if (r.statusCode != 200) return mapStyle;
    final s = lighten(r.body);
    await prefs.setString(_key, s);
    return s;
  } catch (_) {
    return mapStyle;
  }
}

String lighten(String style) => style
    .replaceAllMapped(RegExp(r'rgb\(\s*(\d+)\s*,\s*(\d+)\s*,\s*(\d+)\s*\)'),
        (m) => 'rgb(${[1, 2, 3].map((i) => (int.parse(m[i]!) * 2 + 6).round().clamp(0, 255)).join(',')})')
    .replaceAllMapped(RegExp(r'hsl\((\d+),(\d+)%,(\d+)%\)'),
        (m) => 'hsl(${m[1]},${m[2]}%,${(int.parse(m[3]!) * 1.9 + 4).round().clamp(0, 100)}%)')
    .replaceAll('#181818', '#343434')
    .replaceAll('#2a2a2a', '#545454');
