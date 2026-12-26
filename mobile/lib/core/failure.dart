import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/services.dart' show PlatformException;
import 'package:geolocator/geolocator.dart' show LocationServiceDisabledException, PermissionDeniedException;
import 'package:http/http.dart' show ClientException;

/// The way forward a failure offers.
enum Fix { none, retry, settings, tracking }

/// Everything that can go wrong, in the words the user reads.
enum FailureKind {
  offline('No internet', 'Check your connection, then try again.', Fix.retry),
  slow('This is taking too long', 'Your connection may be slow. Try again in a moment.', Fix.retry),
  server('Our server is not answering', 'Your phone is fine. Try again in a few minutes.', Fix.retry),
  liveDown('No live updates', 'Check your connection. Live buses come back on their own.', Fix.retry),
  nothing('Nothing found', 'Try a different search.', Fix.none),
  locationOff('Location is off', 'Turn on Location Services in Settings, under Privacy.', Fix.settings),
  locationDenied('Location is not allowed', 'Allow location for BMTC Live in Settings.', Fix.settings),
  locationUnknown('Could not find where you are', 'Try again outdoors or near a window.', Fix.retry),
  notificationsOff('Notifications are off', 'Turn on notifications for BMTC Live in Settings.', Fix.settings),
  liveCardOff('Lock screen card is off', 'Turn on Live Activities for BMTC Live in Settings.', Fix.settings),
  trackLimit('No room for another bus', 'Stop one in Tracking, then add this one.', Fix.tracking),

  /// Something the user can put right on this screen. It always comes with its own words.
  notNow('Not possible right now', 'Try another bus.', Fix.none),
  unknown('Something went wrong', 'Try again. If it keeps happening, close the app and open it again.', Fix.retry);

  const FailureKind(this.title, this.message, this.fix);
  final String title, message;
  final Fix fix;
}

/// A failure as the user sees it: [title], one sentence and a [fix]. [detail] is for the log and never shown.
class Failure implements Exception {
  const Failure(this.detail, {this.kind = FailureKind.unknown})
      : _title = null,
        _message = null;
  const Failure.of(this.kind, {this._title, this._message}) : detail = '';

  /// Turns anything thrown into words, and logs what it really was.
  factory Failure.from(Object e) {
    if (e is Failure) return e;
    final f = Failure('${e.runtimeType}: $e', kind: _kindOf(e));
    f.log();
    return f;
  }

  final FailureKind kind;
  final String detail;
  final String? _title, _message;

  String get title => _title ?? kind.title;
  String get message => _message ?? kind.message;
  Fix get fix => kind.fix;

  void log() => debugPrint('Failure ${kind.name}: $detail');

  static FailureKind _kindOf(Object e) => switch (e) {
        TimeoutException() => FailureKind.slow,
        // The phone is online when somebody refused it.
        SocketException(:final message, :final osError) when '$message $osError'.toLowerCase().contains('refused') => FailureKind.server,
        SocketException() || ClientException() => FailureKind.offline,
        // A bad certificate, or a page where data was expected.
        TlsException() || HttpException() || FormatException() => FailureKind.server,
        LocationServiceDisabledException() => FailureKind.locationOff,
        PermissionDeniedException() => FailureKind.locationDenied,
        PlatformException(:final code) when code.toUpperCase().contains('PERMISSION_DENIED') => FailureKind.locationDenied,
        _ => FailureKind.unknown,
      };

  @override
  String toString() => message;
}
