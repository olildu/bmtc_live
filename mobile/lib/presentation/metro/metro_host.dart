import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/di.dart';
import '../../domain/entities/metro.dart';
import '../../domain/usecases/usecases.dart';

/// Gives [builder] the metro timetable once it has loaded, and the time every 15 s.
class MetroHost extends StatefulWidget {
  const MetroHost({super.key, required this.builder, this.every = const Duration(seconds: 15)});
  final Widget Function(BuildContext context, MetroNetwork? net, DateTime now) builder;
  final Duration every;
  @override
  State<MetroHost> createState() => _MetroHostState();
}

class _MetroHostState extends State<MetroHost> {
  static MetroNetwork? _net;
  Timer? _t;

  @override
  void initState() {
    super.initState();
    _t = Timer.periodic(widget.every, (_) => setState(() {}));
    if (_net == null) {
      sl<LoadMetro>()().then((n) {
        _net = n;
        if (mounted) setState(() {});
      }).catchError((_) {});
    }
  }

  @override
  void dispose() {
    _t?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _net, DateTime.now());
}
