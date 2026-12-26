import 'package:bmtc_live/presentation/kit/motion.dart';
import 'package:bmtc_live/presentation/kit/widgets.dart';
import 'package:bmtc_live/presentation/onboarding/onboarding_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('only the second button has the bus, and a double tap on the first does not press it', (t) async {
    t.view
      ..physicalSize = const Size(393, 852)
      ..devicePixelRatio = 1;
    addTearDown(t.view.reset);
    var done = 0;
    await t.pumpWidget(MaterialApp(home: OnboardingPage(onDone: () => done++)));
    await t.pump(const Duration(seconds: 1));
    expect((find.byType(BigButton).evaluate().length, find.byType(RideButton).evaluate().length), (1, 0));
    final at = t.getCenter(find.text('Continue'));
    await t.tapAt(at);
    await t.pump(const Duration(milliseconds: 60));
    await t.tapAt(at);
    for (var i = 0; i < 20; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    expect((find.byType(RideButton).evaluate().length, done), (1, 0));
    await t.tap(find.byType(RideButton));
    for (var i = 0; i < 20; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    expect(done, 1);
    await t.pumpWidget(const SizedBox());
  });
}
