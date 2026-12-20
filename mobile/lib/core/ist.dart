const _offset = Duration(hours: 5, minutes: 30);

/// The wall clock in India as a UTC DateTime: read its fields, but don't compare it with real instants.
DateTime toIst(DateTime t) => t.toUtc().add(_offset);

/// The instant the Indian day holding [t] began, [days] later.
DateTime istMidnight(DateTime t, [int days = 0]) {
  final d = toIst(t);
  return DateTime.utc(d.year, d.month, d.day + days).subtract(_offset).toLocal();
}

String _two(int n) => n.toString().padLeft(2, '0');

/// HH:MM in India, whatever the phone's time zone.
String istClock(DateTime t) {
  final d = toIst(t);
  return '${_two(d.hour)}:${_two(d.minute)}';
}

/// HH:MM for minutes since midnight, which can pass 1440.
String minutesClock(int m) => '${_two(m % 1440 ~/ 60)}:${_two(m % 60)}';
