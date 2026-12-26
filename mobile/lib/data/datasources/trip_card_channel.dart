import 'dart:async';

import 'package:flutter/services.dart';

import '../../domain/entities/live_trip.dart';
import '../../domain/repositories/trip_card_gateway.dart';

class TripCardChannel implements TripCardGateway {
  static const _ch = MethodChannel('bmtc_live/trip_activity');
  final _actions = StreamController<TripCardAction>.broadcast();

  TripCardChannel() {
    _ch.setMethodCallHandler((call) async {
      if (call.method != 'action') return;
      final a = _action(call.arguments);
      if (a != null) _actions.add(a);
    });
  }

  static TripCardAction? _action(Object? name) => TripCardAction.values.asNameMap()[name];

  static Map<String, Object?> _state(LiveTrip t) => {
        'phase': t.phase.name,
        'badge': t.badge,
        'badgeTag': t.badgeTag,
        'badgeKind': t.badgeKind.name,
        'title': t.title,
        'subtitle': t.subtitle,
        'big': t.big,
        'bigCaption': t.bigCaption,
        'tone': t.tone.name,
        'compact': t.compact,
        'dueMs': t.due?.millisecondsSinceEpoch,
        'parts': [for (final p in t.parts) {'kind': p.kind.name, 'tag': p.tag, 'weight': p.weight}],
        'position': t.position,
        'vehicle': t.vehicle.name,
        'vehicleLive': t.vehicleLive,
        'foot': t.foot,
        'footTone': t.footTone?.name,
        'arrival': t.arrival,
        'also': t.also,
        'asks': t.asks,
        'updatedMs': t.updatedAt.millisecondsSinceEpoch,
      };

  static Future<T?> _call<T>(String method, [Object? args]) async {
    try {
      return await _ch.invokeMethod<T>(method, args);
    } on MissingPluginException {
      return null;
    }
  }

  @override
  Stream<TripCardAction> get actions => _actions.stream;

  @override
  Future<String?> start(LiveTrip t) => _call('start', {'state': _state(t)});

  @override
  Future<void> update(String id, LiveTrip t) => _call<void>('update', {'id': id, 'state': _state(t)});

  @override
  Future<void> end(String id, {LiveTrip? last}) => _call<void>('end', {'id': id, if (last != null) 'state': _state(last)});

  @override
  Future<void> endAll() => _call<void>('endAll');

  @override
  Future<TripCardAction?> takeAction() async => _action(await _call<String>('takeAction'));
}
