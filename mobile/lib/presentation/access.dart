import '../core/di.dart';
import '../core/failure.dart';
import '../domain/usecases/usecases.dart';

PhoneAccess? get _access => sl.isRegistered<PhoneAccess>() ? sl<PhoneAccess>() : null;

/// What is switched off on the phone. Empty when nobody can tell.
Future<Set<FailureKind>> missingAccess() async {
  try {
    return await _access?.missing() ?? const {};
  } catch (e) {
    Failure.from(e);
    return const {};
  }
}

/// Why there is no position.
Future<Failure> locationFailure() async {
  final off = await missingAccess();
  for (final k in const [FailureKind.locationOff, FailureKind.locationDenied]) {
    if (off.contains(k)) return Failure.of(k);
  }
  return const Failure.of(FailureKind.locationUnknown);
}

bool get liveDown => _access?.liveDown ?? false;

Future<void> openSettings() async {
  try {
    await _access?.openSettings();
  } catch (e) {
    Failure.from(e);
  }
}

/// Said once a bus is tracked. Tracking itself explains how to switch the card on.
Future<String> trackedText(String no) async =>
    (await missingAccess()).contains(FailureKind.liveCardOff) ? 'Tracking $no in the app' : "Tracking $no. It's on your lock screen too.";
