import '../../core/failure.dart';

/// What the phone lets the app do.
abstract class AccessRepository {
  /// Of location, notifications and lock screen cards, the ones that are switched off.
  Future<Set<FailureKind>> missing();

  /// The live feed was asked for and can't be reached.
  bool get liveDown;
  Future<void> openSettings();
}
