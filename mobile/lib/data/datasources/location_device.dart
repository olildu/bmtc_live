import 'dart:async';

import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';

import '../../core/geo.dart';
import '../../domain/entities/live_trip.dart';

enum _Profile {
  /// Only keeps the app running, for tracked buses.
  keepAlive(LocationAccuracy.reduced, 50),
  relaxed(LocationAccuracy.medium, 0),
  precise(LocationAccuracy.best, 0);

  final LocationAccuracy accuracy;

  /// How far to move before the next update, 0 for steady ones.
  final int metres;
  const _Profile(this.accuracy, this.metres);
}

const _stillEvery = Duration(seconds: 10);

class LocationDevice {
  static const _events = EventChannel('bmtc_live/location'), _tuner = MethodChannel('bmtc_live/location_tune');

  final Stream<Position> Function(LocationSettings settings) _open;

  /// Changes the updates that are running, without stopping them.
  final Future<void> Function(LocationSettings settings) _tune;
  LocationDevice({Stream<Position> Function(LocationSettings settings)? open, Future<void> Function(LocationSettings settings)? tune})
      : _open = open ?? ((s) => _events.receiveBroadcastStream(_args(s)).map(_position)),
        _tune = tune ?? ((s) => _tuner.invokeMethod('tune', _args(s)));

  static Map<String, Object> _args(LocationSettings s) => {'accuracy': s.accuracy.name, 'metres': s.distanceFilter.toDouble()};

  static Position _position(dynamic m) => Position(
      latitude: m['lat'] as double, longitude: m['lon'] as double, accuracy: m['accuracy'] as double, speed: m['speed'] as double,
      timestamp: DateTime.fromMillisecondsSinceEpoch(m['ms'] as int),
      altitude: 0, altitudeAccuracy: 0, heading: 0, headingAccuracy: 0, speedAccuracy: 0);

  final _fixes = StreamController<TripFix>.broadcast();
  StreamSubscription<Position>? _sub;
  _Profile? _running;
  bool _tracking = false;
  TripAccuracy? _trip;

  Future<bool> ensurePermission() async {
    if (!await Geolocator.isLocationServiceEnabled()) return false;
    var p = await Geolocator.checkPermission();
    if (p == LocationPermission.denied) p = await Geolocator.requestPermission();
    return p == LocationPermission.whileInUse || p == LocationPermission.always;
  }

  /// Without asking.
  Future<bool> hasPermission() async {
    try {
      final p = await Geolocator.checkPermission();
      return p == LocationPermission.whileInUse || p == LocationPermission.always;
    } catch (_) {
      return false;
    }
  }

  Future<Position?> current() async {
    if (!await ensurePermission()) return null;
    try {
      return await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(accuracy: LocationAccuracy.high, timeLimit: Duration(seconds: 10)));
    } catch (_) {
      return Geolocator.getLastKnownPosition();
    }
  }

  /// Where the phone is, while a trip is followed.
  Stream<TripFix> get fixes => _fixes.stream;

  /// Background location updates are what keep the app process (and so the live socket) running while
  /// buses are tracked: without a paid developer account there is no push to update Live Activities.
  Future<void> startBackground() async {
    _tracking = true;
    if (await _allowed()) _apply();
  }

  Future<void> stopBackground() async {
    _tracking = false;
    _apply();
  }

  /// Keeps the app running like [startBackground] and sends [fixes]. Call it again to change [accuracy], or with
  /// [restart] to open the updates afresh. Without permission there are just no fixes.
  Future<void> followTrip(TripAccuracy accuracy, {bool restart = false}) async {
    _trip = accuracy;
    if (await _allowed()) _apply(restart: restart);
  }

  Future<void> stopTrip() async {
    _trip = null;
    _last = null;
    _apply();
  }

  Future<bool> _allowed() async {
    try {
      return await ensurePermission();
    } catch (_) {
      // Another permission question is still open.
      return false;
    }
  }

  void _apply({bool restart = false}) {
    final want = switch (_trip) {
      TripAccuracy.precise => _Profile.precise,
      TripAccuracy.relaxed => _Profile.relaxed,
      null => _tracking ? _Profile.keepAlive : null,
    };
    if (want == _running && !restart) return;
    _running = want;
    if (want == null) {
      _sub?.cancel().ignore();
      _sub = null;
      return;
    }
    final settings = LocationSettings(accuracy: want.accuracy, distanceFilter: want.metres);
    if (_sub != null) {
      // iOS suspends an app in the background the moment its updates stop, so running ones are never stopped to change.
      _tune(settings).ignore();
      return;
    }
    late final StreamSubscription<Position> sub;
    sub = _open(settings).listen(_onPosition, onError: (_) {}, onDone: () {
      if (_sub != sub) return;
      _sub = null;
      _running = null;
    });
    _sub = sub;
  }

  Position? _last;

  /// A phone that stays put keeps saying so: silence means that it doesn't know where it is.
  void _onPosition(Position p) {
    if (_trip == null) return;
    final last = _last;
    if (last != null) {
      final age = p.timestamp.difference(last.timestamp), moved = distanceM(last.latitude, last.longitude, p.latitude, p.longitude);
      if (!age.isNegative && age < _stillEvery && moved < (_trip == TripAccuracy.precise ? 5 : 50) && p.accuracy >= last.accuracy / 2) return;
    }
    _last = p;
    // iOS says -1 when it can't tell.
    _fixes.add(TripFix(lat: p.latitude, lon: p.longitude, accuracy: p.accuracy, speed: p.speed < 0 ? null : p.speed, at: p.timestamp));
  }
}
