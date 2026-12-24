import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import '../../core/walking.dart';
import '../../domain/entities/hail.dart';
import '../../domain/entities/metro.dart';
import '../../domain/logic/own_planner.dart';
import 'planner_engine.dart';
import 'timetable_data.dart';

/// Keeps the timetable in one isolate that lives as long as the app: reading it takes a while and much memory.
/// [load] gives the gzipped timetable (assets/timetable.json.gz). [PlannerTrip.walkM] counts metres along streets.
class OwnPlannerImpl implements OwnPlanner, HailSearch {
  final Future<ByteData> Function() load;
  final Future<MetroNetwork> Function() metro;
  OwnPlannerImpl({required this.load, required this.metro});

  Future<SendPort>? _worker;

  Future<SendPort> _start() async {
    final (bytes, net) = await (load(), metro()).wait;
    final ready = ReceivePort();
    try {
      final file = TransferableTypedData.fromList([bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes)]);
      await Isolate.spawn(_work, (ready.sendPort, file, net),
          onError: ready.sendPort, onExit: ready.sendPort, debugName: 'planner');
      final first = await ready.first;
      return first is SendPort ? first : throw StateError('planner: $first');
    } finally {
      ready.close();
    }
  }

  Future<T> _ask<T>(Object Function(PlannerEngine) question) async {
    final worker = await _ready(), answer = ReceivePort();
    worker.send((answer.sendPort, question));
    final reply = await answer.first;
    return reply is RemoteError ? throw reply : reply as T;
  }

  /// A failed start is tried again at the next question.
  Future<SendPort> _ready() {
    final running = _worker;
    if (running != null) return running;
    final started = _worker = _start();
    started.then((_) {}, onError: (_) {
      if (_worker == started) _worker = null;
    });
    return started;
  }

  static void _work((SendPort, TransferableTypedData, MetroNetwork) args) {
    final (ready, file, net) = args;
    final engine = PlannerEngine(TimetableData.fromGzip(file.materialize().asUint8List(), net), net);
    final questions = ReceivePort();
    ready.send(questions.sendPort);
    questions.listen((message) {
      final (SendPort reply, Object Function(PlannerEngine) question) = message as (SendPort, Object Function(PlannerEngine));
      try {
        reply.send(question(engine));
      } catch (e, s) {
        reply.send(RemoteError('$e', '$s'));
      }
    });
  }

  // Static, so that the questions sent over hold only their own arguments and not this object.
  static Object Function(PlannerEngine) _plan(PlannerPoint from, PlannerPoint to, DateTime at, int max, int maxRides, double pace) => (e) {
        walkPace = pace;
        return e.plan(from, to, at, max: max, maxRides: maxRides);
      };
  static Object Function(PlannerEngine) _direct(PlannerPoint from, PlannerPoint to, DateTime at, double pace) => (e) {
        walkPace = pace;
        return e.direct(from, to, at);
      };

  @override
  Future<List<PlannerTrip>> plan(PlannerPoint from, PlannerPoint to, DateTime at, {int max = 25, int maxRides = 3}) =>
      _ask(_plan(from, to, at, max, maxRides, walkPace));

  @override
  Future<List<PlannerBus>> direct(PlannerPoint from, PlannerPoint to, DateTime at) => _ask(_direct(from, to, at, walkPace));

  static Object Function(PlannerEngine) _hail(PlannerPoint from, PlannerPoint to, DateTime at, HailKind kind, double pace) => (e) {
        walkPace = pace;
        return e.withHail(from, to, at, kind);
      };

  @override
  Future<List<PlannerTrip>> withHail(PlannerPoint from, PlannerPoint to, DateTime at, HailKind kind) => _ask(_hail(from, to, at, kind, walkPace));

  @override
  Future<void> warmUp() async => _ready();
}
