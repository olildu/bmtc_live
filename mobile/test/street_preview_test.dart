import 'dart:io';
import 'dart:ui' as ui;

import 'package:bmtc_live/presentation/kit/street.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('every street paints, and they all look different', (tester) async {
    tester.view
      ..physicalSize = const Size(786, 1800)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final seen = <int>{};
    final out = Platform.environment['STREET_PREVIEW'];
    final key = GlobalKey();
    await tester.pumpWidget(Directionality(
      textDirection: TextDirection.ltr,
      child: MediaQuery(
        data: const MediaQueryData(),
        child: Align(
          alignment: Alignment.topLeft,
          child: RepaintBoundary(
            key: key,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              for (final (i, s) in Street.values.indexed)
                StreetScene(street: s, livery: const ['Non-AC', 'Feeder', 'AC', 'Non-AC', 'Airport'][i], eta: 150 + i * 130),
            ]),
          ),
        ),
      ),
    ));
    await tester.pump(const Duration(seconds: 9));
    await tester.runAsync(() async {
      final img = await (key.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage();
      final px = (await img.toByteData())!.buffer.asUint8List();
      final row = px.length ~/ Street.values.length;
      for (var i = 0; i < Street.values.length; i++) {
        seen.add(Object.hashAll(px.sublist(i * row, i * row + row ~/ 2)));
      }
      if (out != null) File(out).writeAsBytesSync((await img.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List());
    });
    expect(seen, hasLength(Street.values.length));
    await tester.pumpWidget(const SizedBox());
  });
}
