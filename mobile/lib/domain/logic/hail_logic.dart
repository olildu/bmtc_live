import '../entities/hail.dart';
import '../entities/journey.dart';

/// A trip with a bike or auto part has to get there this much sooner than the best one without, in seconds. One that is
/// already shown may lose some of that before it goes again.
const _worthSecs = 8 * 60, _stillWorthSecs = 5 * 60;

/// Of the usual price all the way by bike or auto; dearer ones have to be faster than that too.
const _worthShare = .7;
const _soonSecs = 3600;

/// By road. Beyond this nobody would rather ride all the way, so that is nothing to compare with.
const _farKm = 25;

/// The one trip with a bike or auto part to show next to [others], if any is worth it. [wholeArrive] and [whole] are the
/// ride all the way. [shown] is the key of the one on screen.
Journey? bestHail(List<Journey> tries, List<Journey> others, HailPart whole, DateTime wholeArrive, {int startIn = 0, String? shown}) {
  // With no other way there, one to wait for or one without a live bus is still better than none.
  final only = !others.any((j) => j.arriveAt != null);
  bool soon(Journey j) => j.arriveAt != null && (only || (j.leaveIn ?? 0) - startIn <= _soonSecs);
  final without = [for (final j in others) if (soon(j)) j.arriveAt!]..sort();
  // The ride all the way only counts against it on a short trip that has other ways too.
  final compare = without.isNotEmpty && whole.km <= _farKm;
  final ok = [
    for (final j in tries)
      if (soon(j))
        if (without.isEmpty || without.first.difference(j.arriveAt!).inSeconds >= (j.key == shown ? _stillWorthSecs : _worthSecs))
          if (!compare || j.arriveAt!.isBefore(wholeArrive) || (j.fare ?? (j.hailStart?.fare ?? 0) + (j.hailEnd?.fare ?? 0) + 30) <= whole.fare * _worthShare) j,
  ];
  // At the end there is no bus to miss when the rider is late: that is worth three minutes.
  int cost(Journey j) => j.arriveAt!.millisecondsSinceEpoch ~/ 1000 + (j.hailStart == null ? 0 : 180) - (j.key == shown ? 120 : 0);
  ok.sort((a, b) => cost(a).compareTo(cost(b)));
  return ok.firstOrNull ?? (only && others.isEmpty ? tries.where((j) => j.arriveAt == null).firstOrNull : null);
}
