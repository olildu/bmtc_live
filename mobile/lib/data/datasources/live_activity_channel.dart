import 'package:flutter/services.dart';

import '../../domain/entities/entities.dart';
import '../../domain/repositories/live_activity_gateway.dart';

class LiveActivityChannel implements LiveActivityGateway {
  static const _ch = MethodChannel('bmtc_live/bus_activity');

  static Map<String, Object?> _state(BusState s) => {
        'status': s.status.name,
        'etaMs': s.eta?.millisecondsSinceEpoch,
        'stopsAway': s.stopsAway,
        'vehicleReg': s.vehicleReg,
        'updatedMs': s.updatedAt.millisecondsSinceEpoch,
      };

  Future<bool> isEnabled() async {
    try {
      return await _ch.invokeMethod<bool>('isEnabled') ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  @override
  Future<String?> start({
    required String routeNo,
    required String headsign,
    required String boardStopName,
    required String serviceTag,
    required BusState state,
  }) =>
      _ch.invokeMethod<String>('start', {
        'routeNo': routeNo,
        'headsign': headsign,
        'boardStopName': boardStopName,
        'serviceTag': serviceTag,
        'state': _state(state),
      });

  @override
  Future<void> update(String activityId, BusState state) =>
      _ch.invokeMethod('update', {'id': activityId, 'state': _state(state)});

  @override
  Future<void> end(String activityId, {BusState? finalState}) => _ch.invokeMethod('end', {
        'id': activityId,
        if (finalState != null) 'state': _state(finalState),
      });

  @override
  Future<void> endAll() => _ch.invokeMethod('endAll');
}
