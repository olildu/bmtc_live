import 'dart:io';
import 'dart:ui' as ui;

import 'package:bmtc_live/main_scenes.dart';
import 'package:bmtc_live/scenes/error_scenes.dart';
import 'package:bmtc_live/scenes/scene_kit.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// Where to put a picture of each scene, if anywhere: `ERROR_SHOTS=/some/dir flutter test test/scenes/error_scenes_test.dart`.
final _shots = Platform.environment['ERROR_SHOTS'];

/// What must never reach the screen.
final _raw = RegExp(r'Exception|Error|null|[{}<>]|http|Instance of|\b[45]\d\d\b(?!-| m)|api/', caseSensitive: true);

void main() {
  setUpAll(() async {
    for (final f in ['Geist', 'GeistMono']) {
      final bytes = File('assets/fonts/$f.ttf').readAsBytesSync();
      await (FontLoader(f)..addFont(Future.value(ByteData.sublistView(bytes)))).load();
    }
  });

  for (final (width, height, text) in [(393.0, 852.0, 1.0), (320.0, 568.0, 1.5)]) {
    for (final scene in errorScenes) {
      testWidgets('${scene.name} fits and reads well at $width pt, ${text}x', (t) async {
        t.view
          ..physicalSize = Size(width * 2, height * 2)
          ..devicePixelRatio = 2;
        addTearDown(t.view.reset);
        final shot = GlobalKey();
        await t.pumpWidget(RepaintBoundary(
          key: shot,
          child: SceneApp(
            scenes: [scene],
            frame: (_, child) => Builder(
                builder: (c) => MediaQuery(data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(text)), child: sceneFrame(c, child))),
          ),
        ));
        Map<String, Object?>? answer;
        t.state<SceneAppState>(find.byType(SceneApp)).goto(scene.name).then((a) => answer = a);
        for (var i = 0; i < 700 && answer == null; i++) {
          await t.pump(const Duration(milliseconds: 16));
        }
        for (var i = 0; i < 30; i++) {
          await t.pump(const Duration(milliseconds: 16));
        }
        expect(answer?['ok'], true, reason: '$answer');
        expect(t.takeException(), isNull);
        for (final w in t.widgetList<RichText>(find.byType(RichText))) {
          expect(w.text.toPlainText(), isNot(contains(_raw)));
        }
        if (_shots case final dir?) {
          await t.runAsync(() async {
            final image = await (shot.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage(pixelRatio: 2);
            final png = await image.toByteData(format: ui.ImageByteFormat.png);
            File('$dir/${scene.name}_${width.toInt()}.png')
              ..createSync(recursive: true)
              ..writeAsBytesSync(png!.buffer.asUint8List());
          });
        }
        await t.pumpWidget(const SizedBox());
        await t.pump(const Duration(seconds: 5));
      }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
    }
  }
}
