import 'package:bmtc_live/main_scenes.dart';
import 'package:bmtc_live/scenes/scene_kit.dart';
import 'package:bmtc_live/scenes/scenes.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

Future<Map<String, Object?>> drive(WidgetTester tester, Future<Map<String, Object?>> Function(SceneAppState s) run) async {
  tester.view.physicalSize = const Size(1179, 2556);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(SceneApp(scenes: scenes, frame: sceneFrame));
  Map<String, Object?>? answer;
  run(tester.state<SceneAppState>(find.byType(SceneApp))).then((a) => answer = a);
  for (var i = 0; i < 6000 && answer == null; i++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 5));
  return answer ?? {'ok': false, 'error': 'no answer'};
}

/// The iPhone's page transition. The default, Android's, hides taps that land on a page sliding in.
final _iPhone = TargetPlatformVariant.only(TargetPlatform.iOS);

void main() {
  for (final scene in scenes) {
    testWidgets('${scene.name} opens', (tester) async {
      expect(await drive(tester, (s) => s.goto(scene.name)), {'ok': true, 'scene': scene.name});
    }, variant: _iPhone);
    if (scene.steps.isEmpty) continue;
    testWidgets('${scene.name} responds 5 times', (tester) async {
      final a = await drive(tester, (s) => s.repeat(scene.name, fresh: scene.name == 'onboarding'));
      expect(a['ok'], true, reason: '$a');
    }, variant: _iPhone);
  }
}
