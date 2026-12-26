import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/di.dart';
import '../../core/theme.dart';
import '../../domain/entities/metro.dart';
import '../../domain/usecases/usecases.dart';
import '../kit/art.dart';
import '../kit/sprites.dart';
import 'map_scene.dart';
import 'map_style.dart';

const _pxPerArt = 4;
const _artPt = 1.15;
const _glide = Duration(milliseconds: 900);
const _frame = Duration(milliseconds: 66);
const _movedM = 500.0;

String hexOf(Color c) => '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';

Map<String, dynamic> _fc(List<Map<String, dynamic>> f) => {'type': 'FeatureCollection', 'features': f};
Map<String, dynamic> _point(String id, double lat, double lon, Map<String, dynamic> props) => {
      'type': 'Feature',
      'id': id,
      'properties': {'id': id, ...props},
      'geometry': {
        'type': 'Point',
        'coordinates': [lon, lat]
      },
    };
Map<String, dynamic> _line(List<List<double>> pts, Map<String, dynamic> props) => {
      'type': 'Feature',
      'properties': props,
      'geometry': {
        'type': 'LineString',
        'coordinates': [for (final p in pts) [p[1], p[0]]]
      },
    };

Future<Uint8List> _pill(Color color) async {
  final r = ui.PictureRecorder();
  Canvas(r).drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(0, 0, 120, 54), const Radius.circular(14)), Paint()..color = color);
  final img = await r.endRecording().toImage(120, 54);
  return (await img.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
}

class _Mover {
  _Mover(this.lat, this.lon, this.dir);
  double lat, lon, fromLat = 0, fromLon = 0, toLat = 0, toLon = 0;
  String dir;
}

/// The one map behind every screen. Screens change it through [MapHost.scene].
class LiveMap extends StatefulWidget {
  const LiveMap({super.key, required this.host, required this.located, this.onStation, this.onTrain});
  final MapHost host;
  final bool located;
  final void Function(String id)? onStation;
  final void Function(String id)? onTrain;

  @override
  State<LiveMap> createState() => _LiveMapState();
}

class _LiveMapState extends State<LiveMap> {
  late final Future<String> _style = loadMapStyle();
  MapLibreMapController? _map;
  MetroNetwork? _metro;
  bool _ready = false, _fitting = false;
  LatLon? _base;
  String? _fitKey;
  final _last = <String, Object?>{}, _busy = <String, bool>{}, _queued = <String, Map<String, dynamic>>{};
  final _movers = <String, _Mover>{};
  Timer? _anim, _trains;
  DateTime _animFrom = DateTime.now();

  MapScene get _scene => widget.host.scene.value;

  @override
  void initState() {
    super.initState();
    widget.host.scene.addListener(_apply);
    widget.host.refits.addListener(_refit);
    widget.host.flyTo.addListener(_fly);
    sl<LoadMetro>()().then((m) {
      _metro = m;
      if (mounted) _apply();
    }).catchError((_) {});
    _trains = Timer.periodic(const Duration(seconds: 1), (_) => _drawTrains());
  }

  @override
  void dispose() {
    widget.host.scene.removeListener(_apply);
    widget.host.refits.removeListener(_refit);
    widget.host.flyTo.removeListener(_fly);
    _anim?.cancel();
    _trains?.cancel();
    super.dispose();
  }

  Future<void> _onStyle() async {
    final m = _map!;
    for (final kind in vehicleSprites.keys) {
      for (final livery in liveries.keys) {
        if ((metroColors.contains(livery)) != (kind == 'metro')) continue;
        for (final dir in const ['e', 'w', 's', 'n']) {
          await m.addImage('$kind-$livery-$dir', await VehicleArt(kind, livery, dir).png(_pxPerArt), false, _pxPerArt / _artPt);
        }
      }
    }
    for (final s in const ['metro', 'lines', 'stops', 'stations', 'trains', 'buses', 'pins']) {
      await m.addGeoJsonSource(s, _fc(const []), promoteId: 'id');
    }
    const round = (lineCap: 'round', lineJoin: 'round');
    await m.addLineLayer('metro', 'l-metro',
        LineLayerProperties(lineColor: const ['get', 'color'], lineWidth: const ['interpolate', ['linear'], ['zoom'], 10, 2.5, 14, 5], lineOpacity: const ['get', 'o'], lineCap: round.lineCap, lineJoin: round.lineJoin),
        enableInteraction: false);
    await m.addLineLayer('lines', 'l-lines',
        LineLayerProperties(lineColor: const ['get', 'color'], lineWidth: const ['get', 'w'], lineOpacity: const ['get', 'o'], lineCap: round.lineCap, lineJoin: round.lineJoin),
        filter: const ['==', ['get', 'dash'], 0], enableInteraction: false);
    await m.addLineLayer('lines', 'l-dash',
        LineLayerProperties(lineColor: const ['get', 'color'], lineWidth: 4, lineDasharray: const [.1, 2], lineCap: round.lineCap, lineJoin: round.lineJoin),
        filter: const ['==', ['get', 'dash'], 1], enableInteraction: false);
    await m.addCircleLayer('stops', 'l-stops',
        const CircleLayerProperties(circleRadius: ['interpolate', ['linear'], ['zoom'], 11, 2, 14, 4.5], circleColor: '#0e0e0e', circleStrokeColor: '#d8d8d8', circleStrokeWidth: 2));
    await m.addCircleLayer('stations', 'l-stations',
        const CircleLayerProperties(circleRadius: ['interpolate', ['linear'], ['zoom'], 11, 2.5, 14, 5], circleColor: '#0e0e0e', circleStrokeColor: ['get', 'color'], circleStrokeWidth: 2.5));
    await m.addSymbolLayer('stations', 'l-station-names',
        const SymbolLayerProperties(textField: ['get', 'name'], textFont: ['Noto Sans Regular'], textSize: 11.5, textColor: '#cfcfcf', textHaloColor: '#0e0e0e', textHaloWidth: 1.4, textAnchor: 'left', textOffset: [.8, 0], textOptional: true),
        minzoom: 13, enableInteraction: false);
    SymbolLayerProperties vehicle() => const SymbolLayerProperties(
        iconImage: ['get', 'icon'], iconOpacity: ['get', 'o'], iconAllowOverlap: true, iconIgnorePlacement: true, //
        symbolSortKey: ['get', 'z']);
    // The route number on a dark pill above the vehicle, as its own layer so the pill can fit the text.
    SymbolLayerProperties tag() => const SymbolLayerProperties(
        iconImage: ['get', 'pill'], iconTextFit: 'both', iconTextFitPadding: [2, 5, 2, 5], iconOpacity: ['get', 'o'], textField: ['get', 'label'], //
        textFont: ['Noto Sans Bold'], textSize: 11.5, textColor: ['get', 'ink'], textOffset: [0, -1.75], textOpacity: ['get', 'o'],
        textAllowOverlap: true, iconAllowOverlap: true);
    const labelled = ['!=', ['get', 'label'], ''];
    await m.addImage('pill', await _pill(const Color(0xE60E0E0E)), false, 3);
    await m.addImage('pill-on', await _pill(AppColors.text), false, 3);
    await m.addSymbolLayer('trains', 'l-trains', vehicle(), minzoom: 10.5); // across the whole city they would cover it
    await m.addSymbolLayer('trains', 'l-train-tags', tag(), minzoom: 10.5, filter: labelled, enableInteraction: false);
    await m.addCircleLayer('pins', 'l-pins',
        const CircleLayerProperties(circleRadius: ['get', 'r'], circleColor: ['get', 'in'], circleStrokeColor: ['get', 'out'], circleStrokeWidth: ['get', 'w']), enableInteraction: false);
    await m.addSymbolLayer('buses', 'l-buses', vehicle());
    await m.addSymbolLayer('buses', 'l-bus-tags', tag(), filter: labelled, enableInteraction: false);
    m.onFeatureTapped.add((_, _, id, layer, _) {
      HapticFeedback.selectionClick();
      switch (layer) {
        case 'l-buses':
          _scene.onBus?.call(id);
        case 'l-stops':
          _scene.onStop?.call(id);
        case 'l-stations':
          widget.onStation?.call(id);
        case 'l-trains':
          widget.onTrain?.call(id);
      }
    });
    _ready = true;
    _apply();
  }

  /// One write per source at a time; a newer one replaces whatever is waiting.
  Future<void> _set(String source, Map<String, dynamic> data) async {
    if (_busy[source] == true) {
      _queued[source] = data;
      return;
    }
    _busy[source] = true;
    try {
      await _map?.setGeoJsonSource(source, data);
    } on PlatformException catch (e) {
      debugPrint('map $source: ${e.message}');
    } finally {
      _busy[source] = false;
    }
    final next = _queued.remove(source);
    if (next != null && mounted) unawaited(_set(source, next));
  }

  void _setIfChanged(String source, Object sig, Map<String, dynamic> Function() data) {
    if (_last[source] == sig) return;
    _last[source] = sig;
    _set(source, data());
  }

  void _apply() {
    if (!_ready || !mounted) return;
    final s = _scene;
    if (s.hidden) return;
    final lineSig = s.lines.map((l) => '${l.points.length}:${l.points.firstOrNull}:${l.points.lastOrNull}:${l.color.toARGB32()}:${l.width}:${l.opacity}').join('|');
    _setIfChanged('lines', lineSig, () => _fc([
          for (final l in s.lines)
            if (l.points.length > 1) _line(l.points, {'color': hexOf(l.color), 'w': l.width, 'o': l.opacity, 'dash': l.dashed ? 1 : 0}),
        ]));
    _setIfChanged('stops', s.stops.map((p) => p.id).join(','), () => _fc([for (final p in s.stops) _point(p.id, p.lat, p.lon, const {})]));
    _setIfChanged('pins', '${s.pin}${s.end}', () => _fc([
          if (s.pin case final p?) _point('pin', p.lat, p.lon, const {'r': 6.5, 'in': '#ffffff', 'out': '#4ade80', 'w': 5}),
          if (s.end case final p?) _point('end', p.lat, p.lon, const {'r': 7, 'in': '#4ade80', 'out': '#ffffff', 'w': 3}),
        ]));
    final net = _metro;
    if (net != null) {
      final on = s.metro && s.stationIds == null ? net.lines.where((l) => s.metroLines?.contains(l.name) ?? true).toList() : const <MetroLine>[];
      _setIfChanged('metro', '${on.map((l) => l.name).join()}${s.metroOpacity}',
          () => _fc([for (final l in on) _line(l.shape, {'color': hexOf(metroColor(l.name)), 'o': s.metroOpacity})]));
      final names = {for (final l in on) l.name}, only = s.stationIds;
      _setIfChanged('stations', '${names.join()}|${only?.join()}', () => _fc([

            for (final st in net.stations)
              if (only?.contains(st.id) ?? st.lines.any(names.contains))
                _point(st.id, st.lat, st.lon, {'name': st.name, 'color': st.lines.length > 1 ? '#ffffff' : hexOf(metroColor(st.lines.first))}),
          ]));
    }
    _drawTrains();
    _moveBuses();
    if (s.key != _fitKey) {
      _fitKey = s.key;
      widget.host.movedTo.value = null;
      _refit();
    }
  }

  void _drawTrains() {
    final net = _metro, s = _scene;
    if (!_ready || net == null || s.hidden) return;
    if (!s.metro || s.stationIds != null) {
      _setIfChanged('trains', 'none', () => _fc(const []));
      return;
    }
    _last['trains'] = null;
    _set('trains', _fc([
      for (final t in net.trainsAt(DateTime.now()))
        if (s.metroLines?.contains(t.lineName) ?? true)
          _point(t.id, t.lat, t.lon, {
            'icon': 'metro-${t.lineName}-${headingFromDelta(t.dLat, t.dLon)}',
            'label': t.id == s.trainId ? '${t.lineName} Line' : '',
            'o': 1,
            'z': 0,
            'pill': 'pill-on',
            'ink': '#111111',
          }),
    ]));
  }

  /// Positions arrive every 10 to 20 s, so each bus glides to its new one instead of jumping.
  void _moveBuses() {
    final s = _scene, keys = {for (final b in s.buses) b.key};
    _movers.removeWhere((k, _) => !keys.contains(k));
    var moving = false;
    for (final b in s.buses) {
      final bearing = b.bearing;
      final m = _movers[b.key];
      if (m == null) {
        _movers[b.key] = _Mover(b.lat, b.lon, bearing == null ? 'e' : headingOf(bearing))
          ..toLat = b.lat
          ..toLon = b.lon;
        continue;
      }
      if (m.toLat == b.lat && m.toLon == b.lon) continue;
      final d = distanceM(m.toLat, m.toLon, b.lat, b.lon);
      if (bearing != null) {
        m.dir = headingOf(bearing);
      } else if (d > 8) {
        m.dir = headingFromDelta(b.lat - m.toLat, b.lon - m.toLon);
      }
      if (d > 2000) {
        m
          ..lat = b.lat
          ..lon = b.lon;
      }
      m
        ..fromLat = m.lat
        ..fromLon = m.lon
        ..toLat = b.lat
        ..toLon = b.lon;
      moving = true;
    }
    if (!moving || MediaQuery.disableAnimationsOf(context)) {
      for (final m in _movers.values) {
        if (_anim == null) {
          m
            ..lat = m.toLat
            ..lon = m.toLon;
        }
      }
      if (_anim == null) _drawBuses();
      return;
    }
    _animFrom = DateTime.now();
    _anim?.cancel();
    _anim = Timer.periodic(_frame, (t) {
      final k = (DateTime.now().difference(_animFrom).inMilliseconds / _glide.inMilliseconds).clamp(0.0, 1.0);
      final e = 1 - math.pow(1 - k, 3).toDouble();
      for (final m in _movers.values) {
        if (m.lat == m.toLat && m.lon == m.toLon) continue;
        m
          ..lat = k >= 1 ? m.toLat : m.fromLat + (m.toLat - m.fromLat) * e
          ..lon = k >= 1 ? m.toLon : m.fromLon + (m.toLon - m.fromLon) * e;
      }
      if (k >= 1) {
        t.cancel();
        _anim = null;
      }
      _drawBuses();
    });
  }

  void _drawBuses() {
    if (!mounted || !_ready) return;
    _set('buses', _fc([
      for (final b in _scene.buses)
        if (_movers[b.key] case final m?)
          _point(b.key, m.lat, m.lon, {'icon': 'bus-${b.tag}-${m.dir}', 'label': b.label, 'o': b.faded ? .4 : 1, 'z': b.label.isEmpty ? 0 : 1, 'pill': b.selected ? 'pill-on' : 'pill', 'ink': b.selected ? '#111111' : '#ffffff'}),
    ]));
  }

  Size get _size => context.size ?? MediaQuery.sizeOf(context);
  /// The sheet's top edge is at the same height with the tab bar or, on taller views, with a button below it.
  double get _bottom {
    final h = _size.height, full = h > MediaQuery.sizeOf(context).height - 10;
    return full ? h - (h - 88) * .52 : h * .48;
  }

  Future<void> _refit() => _show(_scene.fit);

  void _fly() {
    final p = widget.host.flyTo.value;
    if (p == null) return;
    widget.host.flyTo.value = null;
    _show([p]);
  }

  Future<void> _show(List<LatLon> pts) async {
    final map = _map;
    if (map == null || !_ready || pts.isEmpty) return;
    var s = pts.first.lat, n = s, w = pts.first.lon, e = w;
    for (final p in pts) {
      s = math.min(s, p.lat);
      n = math.max(n, p.lat);
      w = math.min(w, p.lon);
      e = math.max(e, p.lon);
    }
    // At least about 500 m, so one point does not zoom in to a doorstep.
    const min = .0065;
    if (n - s < min) (s, n) = ((s + n - min) / 2, (s + n + min) / 2);
    if (e - w < min) (w, e) = ((w + e - min) / 2, (w + e + min) / 2);
    _fitting = true;
    await map.animateCamera(
        CameraUpdate.newLatLngBounds(LatLngBounds(southwest: LatLng(s, w), northeast: LatLng(n, e)),
            left: 44, right: 44, top: _scene.top, bottom: _bottom + 44),
        duration: const Duration(milliseconds: 650));
    if (!mounted) return;
    _base = await _visibleCentre();
    _fitting = false;
    widget.host.movedTo.value = null;
  }

  Future<LatLon?> _visibleCentre() async {
    final s = _size;
    try {
      final p = await _map!.toLatLng(math.Point(s.width / 2, (130 + s.height - _bottom) / 2));
      return (lat: p.latitude, lon: p.longitude);
    } catch (_) {
      return null;
    }
  }

  Future<void> _onIdle() async {
    if (_fitting || !_ready) return;
    final b = _base, c = await _visibleCentre();
    if (!mounted || b == null || c == null) return;
    widget.host.movedTo.value = distanceM(b.lat, b.lon, c.lat, c.lon) > _movedM ? c : null;
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
        future: _style,
        builder: (context, snap) => !snap.hasData
            ? const ColoredBox(color: AppColors.bg)
            : MapLibreMap(
                styleString: snap.data!,
                initialCameraPosition: const CameraPosition(target: LatLng(12.9716, 77.5946), zoom: 12),
                onMapCreated: (c) => _map = c,
                onStyleLoadedCallback: _onStyle,
                onCameraIdle: _onIdle,
                trackCameraPosition: true,
                myLocationEnabled: widget.located,
                myLocationStyle: const MyLocationStyle(fillColor: AppColors.accent, accuracyCircleEnabled: false),
                compassEnabled: false,
                rotateGesturesEnabled: false,
                tiltGesturesEnabled: false,
                attributionButtonPosition: AttributionButtonPosition.topLeft,
                attributionButtonMargins: const math.Point(16, 116),
                attributionButtonColor: AppColors.faint,
              ),
      );
}
