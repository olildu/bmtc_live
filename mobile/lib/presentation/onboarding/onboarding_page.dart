import 'package:material_ui/material_ui.dart';

import '../../core/theme.dart';
import '../kit/motion.dart';
import '../kit/street.dart';
import '../kit/widgets.dart';

/// Two screens. Notifications are asked for when the first bus is tracked, where the reason is obvious.
class OnboardingPage extends StatefulWidget {
  const OnboardingPage({super.key, required this.onDone});
  final VoidCallback onDone;
  @override
  State<OnboardingPage> createState() => _OnboardingPageState();
}

class _OnboardingPageState extends State<OnboardingPage> {
  int _page = 0;

  /// The second button comes up under the first, so the rest of a double tap must not press it.
  bool _settling = false;

  Future<void> _next() async {
    setState(() {
      _page = 1;
      _settling = true;
    });
    await Future<void>.delayed(const Duration(milliseconds: 500));
    if (mounted) setState(() => _settling = false);
  }

  @override
  Widget build(BuildContext context) {
    final (title, body, button) = _page == 0
        ? ('See your bus move', 'Live BMTC buses on the map, and how long until they reach your stop.', 'Continue')
        : ('Find buses near you', 'Your location shows the buses around you. It also keeps tracking alive when your phone is locked.', 'Continue to location');
    return Scaffold(
      body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        StreetScene(height: 150, clouds: 60, livery: _page == 0 ? 'Non-AC' : 'Feeder', eta: _page == 0 ? 300 : 120),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.all(22),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 10, children: [
              Enter(key: ValueKey('t$_page'), child: Text(title, style: T.large)),
              Enter(key: ValueKey('b$_page'), index: 2, child: Text(body, style: const TextStyle(fontSize: 17, height: 1.45, color: AppColors.soft))),
            ]),
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
            // The bus drives only through the last one, into the app.
            child: _page == 0
                ? BigButton(button, onTap: _next)
                : AbsorbPointer(absorbing: _settling, child: RideButton(button, livery: 'Feeder', onRide: () async => widget.onDone)),
          ),
        ),
      ]),
    );
  }
}
