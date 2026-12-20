import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme.dart';
import '../../domain/entities/entities.dart';
import '../widgets/route_badge.dart';
import 'bus_sheet.dart';
import 'route_map_cubit.dart';

String _hex(Color c) => '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';

class RouteMapPage extends StatelessWidget {
  const RouteMapPage({super.key, required this.summary});

  final RouteSummary summary;

  @override
  Widget build(BuildContext context) {
    return BlocProvider(
      create: (_) => RouteMapCubit(summary.id)..load(),
      child: _RouteMapView(summary: summary),
    );
  }
}

class _RouteMapView extends StatefulWidget {
  const _RouteMapView({required this.summary});

  final RouteSummary summary;

  @override
  State<_RouteMapView> createState() => _RouteMapViewState();
}

class _RouteMapViewState extends State<_RouteMapView> {
  MapLibreMapController? _map;
  bool _styleReady = false;
  bool _routeDrawn = false;
  final _busCircles = <String, Circle>{};
  final _busLabels = <String, Symbol>{};

  void _onMapCreated(MapLibreMapController c) {
    _map = c;
    c.onCircleTapped.add(_onCircleTapped);
  }

  void _onStyleLoaded() {
    _styleReady = true;
    _sync(context.read<RouteMapCubit>().state);
  }

  @override
  void dispose() {
    _map?.onCircleTapped.remove(_onCircleTapped);
    super.dispose();
  }

  Future<void> _sync(RouteMapState s) async {
    final map = _map;
    final route = s.route;
    if (map == null || !_styleReady || route == null) return;
    if (!_routeDrawn) {
      _routeDrawn = true;
      final color = _hex(tagColor(serviceTagFromTags(route.tags)));
      final pts = route.shape.isNotEmpty
          ? route.shape.map((p) => LatLng(p[0], p[1])).toList()
          : route.stops.map((p) => LatLng(p.lat, p.lon)).toList();
      if (pts.length > 1) {
        await map.addLine(LineOptions(geometry: pts, lineColor: color, lineWidth: 5, lineOpacity: 0.9));
      }
      for (final st in route.stops) {
        await map.addCircle(CircleOptions(
          geometry: LatLng(st.lat, st.lon),
          circleRadius: 3.5,
          circleColor: '#0b0d10',
          circleStrokeColor: '#eef0f3',
          circleStrokeWidth: 1.5,
        ));
      }
      if (pts.length > 1) {
        var s0 = pts.first.latitude, w = pts.first.longitude, n = s0, e = w;
        for (final p in pts) {
          if (p.latitude < s0) s0 = p.latitude;
          if (p.latitude > n) n = p.latitude;
          if (p.longitude < w) w = p.longitude;
          if (p.longitude > e) e = p.longitude;
        }
        await map.animateCamera(CameraUpdate.newLatLngBounds(
          LatLngBounds(southwest: LatLng(s0, w), northeast: LatLng(n, e)),
          left: 40,
          right: 40,
          top: 60,
          bottom: 120,
        ));
      }
    }
    final no = routeNo(route.name);
    for (final key in _busCircles.keys.toList()) {
      if (!s.buses.containsKey(key)) {
        await map.removeCircle(_busCircles.remove(key)!);
        final l = _busLabels.remove(key);
        if (l != null) await map.removeSymbol(l);
      }
    }
    for (final b in s.buses.values) {
      final at = LatLng(b.lat, b.lon);
      final c = _busCircles[b.key];
      if (c == null) {
        _busCircles[b.key] = await map.addCircle(
          CircleOptions(
            geometry: at,
            circleRadius: 9,
            circleColor: '#26b56b',
            circleStrokeColor: '#ffffff',
            circleStrokeWidth: 2,
          ),
          {'bus': b.key},
        );
        _busLabels[b.key] = await map.addSymbol(SymbolOptions(
          geometry: at,
          textField: no,
          textSize: 11,
          textColor: '#ffffff',
          textHaloColor: '#0b0d10',
          textHaloWidth: 1.5,
          textOffset: const Offset(0, -1.6),
        ));
      } else {
        await map.updateCircle(c, CircleOptions(geometry: at));
        final l = _busLabels[b.key];
        if (l != null) await map.updateSymbol(l, SymbolOptions(geometry: at));
      }
    }
  }

  void _onCircleTapped(Circle c) {
    final key = c.data?['bus'];
    if (key is! String) return;
    _openBus(key);
  }

  void _openBus(String key) {
    final cubit = context.read<RouteMapCubit>();
    final s = cubit.state;
    final bus = s.buses[key];
    final route = s.route;
    if (bus == null || route == null) return;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => BusSheet(route: route, bus: bus, user: s.user),
    );
  }

  @override
  Widget build(BuildContext context) {
    final sum = widget.summary;
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: Row(children: [
          RouteBadge(routeNo: routeNo(sum.name), serviceTag: serviceTagFromName(sum.name)),
          const SizedBox(width: 10),
          Expanded(child: Text('→ ${sum.to}', overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 17))),
        ]),
      ),
      body: BlocConsumer<RouteMapCubit, RouteMapState>(
        listener: (context, s) => _sync(s),
        builder: (context, s) {
          if (s.error != null) {
            return EmptyState(icon: Icons.cloud_off, title: 'Couldn\'t load this route', body: s.error);
          }
          return Stack(
            children: [
              MapLibreMap(
                styleString: mapStyle,
                initialCameraPosition: CameraPosition(target: LatLng(bengaluru.lat, bengaluru.lon), zoom: 11),
                onMapCreated: _onMapCreated,
                onStyleLoadedCallback: _onStyleLoaded,
                myLocationEnabled: s.user != null,
                compassEnabled: false,
                attributionButtonPosition: AttributionButtonPosition.bottomLeft,
              ),
              Positioned(
                left: 16,
                right: 16,
                bottom: 24,
                child: _BusStrip(state: s, onTap: _openBus),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _BusStrip extends StatelessWidget {
  const _BusStrip({required this.state, required this.onTap});

  final RouteMapState state;
  final void Function(String key) onTap;

  @override
  Widget build(BuildContext context) {
    final route = state.route;
    final String text;
    if (state.loading || route == null) {
      text = 'Loading route…';
    } else if (state.buses.isEmpty) {
      text = 'Waiting for live buses…';
    } else {
      text = '${state.buses.length} live bus${state.buses.length == 1 ? '' : 'es'} · tap one to track it';
    }
    final buses = state.buses.values.toList()..sort((a, b) => a.vNo.compareTo(b.vNo));
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.panel.withValues(alpha: 0.96),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.line),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            LiveDot(color: state.buses.isEmpty ? AppColors.faint : AppColors.accent),
            const SizedBox(width: 8),
            Expanded(child: Text(text, style: const TextStyle(color: AppColors.text, fontSize: 13))),
          ]),
          if (buses.isNotEmpty && route != null) ...[
            const SizedBox(height: 10),
            SizedBox(
              height: 34,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: buses.length,
                separatorBuilder: (_, _) => const SizedBox(width: 8),
                itemBuilder: (_, i) {
                  final b = buses[i];
                  final next = route.stops.where((s) => s.id == b.nextStopId).firstOrNull;
                  return ActionChip(
                    backgroundColor: AppColors.panel2,
                    side: const BorderSide(color: AppColors.line2),
                    label: Text(next == null ? b.vNo : '${b.vNo} · ${next.name}',
                        style: const TextStyle(color: AppColors.text, fontSize: 12)),
                    onPressed: () => onTap(b.key),
                  );
                },
              ),
            ),
          ],
        ],
      ),
    );
  }
}
