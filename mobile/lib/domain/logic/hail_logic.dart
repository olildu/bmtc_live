import 'dart:math' as math;

import '../entities/journey.dart';

const _soonSecs = 3600;

/// A rupee is worth this many seconds, as in the planner: 5 rupees a minute.
const _rupee = 12;

/// The one trip with a bike or auto part to list next to [others], like any other way there. One that rides a
/// bus or metro of theirs and gets there no sooner comes last. [shown] is the key of the one on screen.
Journey? bestHail(List<Journey> tries, List<Journey> others, {int startIn = 0, String? shown}) {
  // With no other way there, one to wait for or one without a live bus is still better than none.
  final only = !others.any((j) => j.arriveAt != null);
  bool soon(Journey j) => j.arriveAt != null && (only || (j.leaveIn ?? 0) - startIn <= _soonSecs);
  Set<String> rides(Journey j) => {for (final s in j.segs) s is BusSeg ? s.option.ride.routeNo : 'from ${s.fromName}'};
  bool pointless(Journey j) {
    final mine = rides(j);
    return others.any((o) => o.arriveAt != null && !j.arriveAt!.isBefore(o.arriveAt!) && rides(o).any(mine.contains));
  }

  // Under two minutes to spare after the bike: one slow pickup and the bus is gone.
  int tight(Journey j) => j.hailStart == null ? 0 : math.max(0, 120 - (j.leaveIn ?? 0) + startIn) * 2;

  // At the end there is no bus to miss when the rider is late: that is worth three minutes.
  num fare(Journey j) => j.fare ?? (j.hailStart?.fare ?? 0) + (j.hailEnd?.fare ?? 0) + 40 * j.segs.length;
  num cost(Journey j) =>
      j.arriveAt!.millisecondsSinceEpoch ~/ 1000 +
      fare(j) * _rupee +
      (j.hailStart == null ? 0 : 180) +
      tight(j) +
      (pointless(j) ? 600 : 0) -
      (j.key == shown ? 120 : 0);
  final ok = [for (final j in tries) if (soon(j)) j]..sort((a, b) => cost(a).compareTo(cost(b)));
  return ok.firstOrNull ?? (only && others.isEmpty ? tries.where((j) => j.arriveAt == null).firstOrNull : null);
}
