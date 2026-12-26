/// Metres a minute this person walks, from Settings. The planner's isolate has its own copy, set with every question.
double walkPace = normalPace;
const normalPace = 80.0;

/// Streets are this much longer than the straight line.
const walkDetour = 1.3;

/// Seconds to walk [straightM] metres measured in a straight line.
int walkTime(double straightM) => (straightM * walkDetour / walkPace * 60).round();

/// Seconds to allow between two buses on top of the walk, by the [second] of the Indian day it starts: longer late in
/// the evening, when missing one costs most.
int changeSecsAt(int second) {
  final s = second % 86400;
  return s >= 21 * 3600 || s < 4 * 3600 ? 300 : 180;
}
