import 'package:material_ui/material_ui.dart';

import '../../core/geo.dart';

class SceneLine {
  const SceneLine(this.points, this.color, {this.width = 5, this.opacity = 1, this.dashed = false});
  final List<List<double>> points;
  final Color color;
  final double width, opacity;
  final bool dashed;
}

class SceneBus {
  const SceneBus({
    required this.key,
    required this.lat,
    required this.lon,
    required this.tag,
    this.bearing,
    this.label = '',
    this.faded = false,
    this.selected = false,
  });
  final String key, tag, label;
  final double lat, lon;
  final double? bearing;
  final bool faded, selected;
}

/// What the one shared map shows. Each screen describes its own; the map works out the difference.
class MapScene {
  const MapScene({
    this.key = '',
    this.fit = const [],
    this.top = 210,
    this.lines = const [],
    this.stops = const [],
    this.pin,
    this.end,
    this.buses = const [],
    this.metro = false,
    this.metroOpacity = .85,
    this.metroLines,
    this.stationIds,
    this.trainId,
    this.onBus,
    this.onStop,
    this.hidden = false,
  });

  /// The camera moves to [fit] when this changes, and only then.
  final String key;
  final List<LatLon> fit;

  /// Points kept clear above [fit] for what floats over the map.
  final double top;
  final List<SceneLine> lines;
  final List<({String id, double lat, double lon})> stops;
  final LatLon? pin, end;
  final List<SceneBus> buses;
  final bool metro;
  final double metroOpacity;

  /// Null shows every line.
  final Set<String>? metroLines;

  /// Set for a trip: only these stations are named, and lines and trains that are not part of it stay away.
  final Set<String>? stationIds;
  final String? trainId;
  final void Function(String key)? onBus;
  final void Function(String id)? onStop;

  /// Covered by a full screen page: nothing needs drawing.
  final bool hidden;
}

class MapHost {
  final scene = ValueNotifier(const MapScene());

  /// The middle of the visible map, set once the user has moved it well away from what was framed.
  final movedTo = ValueNotifier<LatLon?>(null);
  final _refit = ChangeNotifier();
  Listenable get refits => _refit;

  // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
  void refit() => _refit.notifyListeners();

  /// A place the map should move to, for the location button.
  final flyTo = ValueNotifier<LatLon?>(null);

  /// Set by the shell: moves to the user, or asks for their location first.
  VoidCallback? locate;
}

/// Hands [scene] to the shared map while this widget is on screen.
class SceneBinder extends StatefulWidget {
  const SceneBinder({super.key, required this.host, required this.scene, required this.child});
  final MapHost host;
  final MapScene scene;
  final Widget child;

  @override
  State<SceneBinder> createState() => _SceneBinderState();
}

class _SceneBinderState extends State<SceneBinder> {
  void _push() => WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.host.scene.value = widget.scene;
      });

  @override
  void initState() {
    super.initState();
    _push();
  }

  @override
  void didUpdateWidget(SceneBinder old) {
    super.didUpdateWidget(old);
    if (!identical(old.scene, widget.scene)) _push();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
