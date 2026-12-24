import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/di.dart';
import '../../core/failure.dart';
import '../../domain/entities/metro.dart';
import '../../domain/usecases/usecases.dart';

/// Gives [builder] the metro timetable once it has loaded, and the time every 15 s.
class MetroHost extends StatefulWidget {
  const MetroHost({super.key, required this.builder, this.problem, this.every = const Duration(seconds: 15)});
  final Widget Function(BuildContext context, MetroNetwork? net, DateTime now) builder;

  /// Shown instead when the timetable can't be read. Without it [builder] just gets none.
  final Widget Function(Failure f, VoidCallback retry)? problem;
  final Duration every;

  /// The timetable is kept for the whole run; this forgets it.
  static void forget() => _MetroHostState._net = null;
  @override
  State<MetroHost> createState() => _MetroHostState();
}

class _MetroHostState extends State<MetroHost> {
  static MetroNetwork? _net;
  Timer? _t;
  Failure? _error;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _t = Timer.periodic(widget.every, (_) => setState(() {}));
    if (_net == null) _load();
  }

  Future<void> _load() async {
    if (_loading) return;
    _loading = true;
    if (_error != null) setState(() => _error = null);
    try {
      _net = await sl<LoadMetro>()();
    } catch (e) {
      _error = Failure.from(e);
    }
    _loading = false;
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _t?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final f = _error, problem = widget.problem;
    if (f != null && _net == null && problem != null) return problem(f, _load);
    return widget.builder(context, _net, DateTime.now());
  }
}
