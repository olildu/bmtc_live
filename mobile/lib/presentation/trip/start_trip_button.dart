import 'package:material_ui/material_ui.dart';

import '../../core/di.dart';
import '../../core/failure.dart';
import '../../core/theme.dart';
import '../../domain/entities/live_trip.dart';
import '../../domain/usecases/usecases.dart';
import '../access.dart';
import '../kit/motion.dart';
import '../kit/problem.dart';
import '../kit/widgets.dart';
import '../shell/nav.dart';

/// Starts [trip], in place of the one that is running, and opens it.
class StartTripButton extends StatefulWidget {
  const StartTripButton(this.trip, {super.key});
  final TripStart trip;
  @override
  State<StartTripButton> createState() => _StartTripButtonState();
}

class _StartTripButtonState extends State<StartTripButton> {
  String _text = '';

  /// Reduce Motion skips the ride, which otherwise swallows a second tap.
  bool _busy = false;

  Future<VoidCallback?> _start() async {
    if (_busy) return null;
    _busy = true;
    final bool card;
    try {
      await sl<StartTrip>()(widget.trip);
      card = !(await missingAccess()).contains(FailureKind.liveCardOff);
    } catch (e) {
      final f = Failure.from(e);
      _busy = false;
      return () {
        if (mounted) showFailure(context, f, what: 'Could not start the trip');
      };
    }
    return () {
      _busy = false;
      if (!mounted) return;
      toast(context, card ? 'Your trip is on the lock screen too.' : 'Your trip is running in the app');
      sl<Nav>().go(AppTab.tracking);
    };
  }

  @override
  Widget build(BuildContext context) {
    if (!_busy) {
      final running = sl<WatchTrip>().current;
      _text = running == null || running.phase == TripPhase.arrived ? 'Start trip' : 'Start this trip instead';
    }
    final (kind, livery) = switch (widget.trip.legs.first) {
      TripBusLeg(:final planned) => ('bus', serviceTag(planned.routeNo, planned.tags)),
      TripMetroLeg(:final leg) => ('metro', leg.lineName),
    };
    return RideButton(_text, kind: kind, livery: livery, onRide: _start);
  }
}
