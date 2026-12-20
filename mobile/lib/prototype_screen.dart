import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'data/datasources/live_activity_channel.dart';
import 'domain/entities/entities.dart';

void main() => runApp(const PrototypeApp());

final _activities = LiveActivityChannel();

const _bg = Color(0xFF0B0D10);
const _panel = Color(0xFF14171C);
const _line = Color(0xFF262B33);
const _text = Color(0xFFEEF0F3);
const _muted = Color(0xFF9298A4);
const _live = Color(0xFF26B56B);

Color _tagColor(String tag) => tag.toLowerCase().contains('airport')
    ? const Color(0xFF6366F1)
    : tag == 'AC'
        ? const Color(0xFF2F80ED)
        : const Color(0xFF1FAE63);

class MockBus {
  MockBus(this.routeNo, this.headsign, this.stop, this.tag, this.reg, this.initialStops, this.minsPerStop);

  final String routeNo, headsign, stop, tag, reg;
  final int initialStops;
  final double minsPerStop;

  String? activityId;
  late int stopsAway = initialStops;
  BusStatus status = BusStatus.approaching;
  late DateTime eta = _etaFor(stopsAway);
  DateTime updatedAt = DateTime.now();

  DateTime _etaFor(int stops) =>
      DateTime.now().add(Duration(seconds: (stops * minsPerStop * 60).round() + 25));

  void reset() {
    stopsAway = initialStops;
    status = BusStatus.approaching;
    eta = _etaFor(stopsAway);
    updatedAt = DateTime.now();
  }

  void step() {
    updatedAt = DateTime.now();
    switch (status) {
      case BusStatus.approaching:
        stopsAway -= 1;
        if (stopsAway <= 0) {
          stopsAway = 0;
          status = BusStatus.arriving;
          eta = DateTime.now();
        } else {
          eta = _etaFor(stopsAway);
        }
      case BusStatus.arriving:
        status = BusStatus.departed;
      case BusStatus.departed:
      case BusStatus.noBus:
        break;
    }
  }

  BusState state() => BusState(status: status, eta: eta, stopsAway: stopsAway, vehicleReg: reg, updatedAt: updatedAt);
}

class PrototypeApp extends StatelessWidget {
  const PrototypeApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'BMTC Live',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          brightness: Brightness.dark,
          scaffoldBackgroundColor: _bg,
          colorScheme: const ColorScheme.dark(primary: _live, surface: _panel),
        ),
        home: const TrackScreen(),
      );
}

class TrackScreen extends StatefulWidget {
  const TrackScreen({super.key});

  @override
  State<TrackScreen> createState() => _TrackScreenState();
}

class _TrackScreenState extends State<TrackScreen> {
  final buses = [
    MockBus('500-D', 'Hebbal', 'Silk Board', 'AC', 'KA-57-F-1234', 6, 1.6),
    MockBus('KIA-9', 'Airport', 'Hebbal', 'Airport', 'KA-57-F-5521', 3, 2.2),
    MockBus('335-E', 'Kadugodi', 'Domlur', 'Non-AC', 'KA-01-F-8807', 5, 1.4),
  ];
  Timer? sim;
  String? error;

  @override
  void initState() {
    super.initState();
    const auto = String.fromEnvironment('PROTO_AUTOSTART');
    if (auto.isEmpty) return;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      for (final no in auto.split(',')) {
        final b = buses.where((b) => b.routeNo == no).firstOrNull;
        if (b != null) await start(b);
      }
      if (const bool.fromEnvironment('PROTO_SIMULATE')) toggleSim();
    });
  }

  @override
  void dispose() {
    sim?.cancel();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() f) async {
    try {
      await f();
      setState(() => error = null);
    } on PlatformException catch (e) {
      setState(() => error = e.message ?? e.code);
    } catch (e) {
      setState(() => error = '$e');
    }
  }

  Future<void> start(MockBus b) => _run(() async {
        b.reset();
        b.activityId = await _activities.start(
          routeNo: b.routeNo,
          headsign: b.headsign,
          boardStopName: b.stop,
          serviceTag: b.tag,
          state: b.state(),
        );
      });

  Future<void> end(MockBus b) => _run(() async {
        await _activities.end(b.activityId!);
        b.activityId = null;
      });

  void toggleSim() {
    if (sim != null) {
      sim!.cancel();
      setState(() => sim = null);
      return;
    }
    setState(() => sim = Timer.periodic(const Duration(seconds: 5), (_) => tick()));
  }

  Future<void> tick() async {
    for (final b in buses.where((b) => b.activityId != null)) {
      b.step();
      if (b.status == BusStatus.departed) {
        await _activities.end(b.activityId!, finalState: b.state());
        b.activityId = null;
      } else {
        await _activities.update(b.activityId!, b.state());
      }
    }
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final running = sim != null;
    return Scaffold(
      appBar: AppBar(
        backgroundColor: _bg,
        title: const Text('Tracked buses', style: TextStyle(fontWeight: FontWeight.w600)),
        actions: [
          TextButton(
            onPressed: () => _run(() async {
              await _activities.endAll();
              for (final b in buses) {
                b.activityId = null;
              }
            }),
            child: const Text('End all', style: TextStyle(color: _muted)),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          for (final b in buses) _BusCard(bus: b, onStart: () => start(b), onEnd: () => end(b)),
          const SizedBox(height: 8),
          FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: running ? _line : _live,
              foregroundColor: _text,
              minimumSize: const Size.fromHeight(48),
            ),
            onPressed: toggleSim,
            icon: Icon(running ? Icons.pause : Icons.play_arrow),
            label: Text(running ? 'Stop simulating' : 'Simulate (every 5 s)'),
          ),
          if (error != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(error!, style: const TextStyle(color: Color(0xFFF59E0B))),
            ),
        ],
      ),
    );
  }
}

class _BusCard extends StatelessWidget {
  const _BusCard({required this.bus, required this.onStart, required this.onEnd});

  final MockBus bus;
  final VoidCallback onStart, onEnd;

  String get _summary => switch (bus.status) {
        BusStatus.approaching =>
          '${bus.eta.difference(DateTime.now()).inMinutes.clamp(0, 99)} min · ${bus.stopsAway} stops away',
        BusStatus.arriving => 'Arriving',
        BusStatus.departed => 'Departed',
        BusStatus.noBus => 'No live bus',
      };

  @override
  Widget build(BuildContext context) {
    final active = bus.activityId != null;
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: _panel,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: active ? _live.withValues(alpha: 0.5) : _line),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(color: _tagColor(bus.tag), borderRadius: BorderRadius.circular(6)),
            child: Text(bus.routeNo, style: const TextStyle(fontWeight: FontWeight.w800, color: Colors.white)),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('→ ${bus.headsign}', style: const TextStyle(color: _text, fontWeight: FontWeight.w600, fontSize: 15)),
                const SizedBox(height: 2),
                Text('at ${bus.stop} · ${bus.tag}', style: const TextStyle(color: _muted, fontSize: 13)),
                if (active)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(_summary, style: const TextStyle(color: _live, fontSize: 13)),
                  ),
              ],
            ),
          ),
          active
              ? OutlinedButton(onPressed: onEnd, child: const Text('End'))
              : FilledButton(
                  style: FilledButton.styleFrom(backgroundColor: _live, foregroundColor: Colors.white),
                  onPressed: onStart,
                  child: const Text('Start'),
                ),
        ],
      ),
    );
  }
}
