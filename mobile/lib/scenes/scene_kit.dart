import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Named screens the app can jump to with no taps, on fixed data, and the
/// `ext.posha.qa.*` service extensions `cook shots` drives them through.
/// Depends on Flutter only, so the file can be copied into any app.

/// What `ext.posha.qa.motion` does while the speed is measured.
enum SceneMotion { still, scroll }

/// One thing a tester does, and what must follow it.
class Do {
  const Do(this.tap, {this.see, this.gone, this.taps = 1}) : assert(see != null || gone != null);

  /// The exact text, or the semantics label, of what is tapped.
  final String tap;

  /// Text that must appear, or disappear, for the app to have responded.
  final String? see, gone;

  /// More than 1 taps the same point again every 60 ms, like an impatient thumb.
  final int taps;
}

class Scene {
  const Scene(
    this.name, {
    required this.setUp,
    required this.build,
    required this.expect,
    this.open,
    this.kind = 'screen',
    this.motion = SceneMotion.still,
    this.steps = const [],
    this.note,
  });

  /// snake_case and unique: it is also the PNG's file name.
  final String name;

  /// Puts fixed data where the screen reads it. Runs with no screen up.
  final Future<void> Function() setUp;

  /// The app's own widget, never a copy of its layout.
  final WidgetBuilder build;

  /// Text the finished screen shows. `goto` answers once it is there.
  final String expect;

  /// Raises a dialog or sheet over [build]; must not wait for it to close.
  final void Function(BuildContext context)? open;

  /// `screen`, `dialog`, `sheet` or `snackbar`.
  final String kind;
  final SceneMotion motion;

  /// What `repeat` does over and over. End where they began, or call it with `fresh=true`.
  final List<Do> steps;
  final String? note;
}

typedef SceneFrame = Widget Function(BuildContext context, Widget child);

class SceneApp extends StatefulWidget {
  const SceneApp({super.key, required this.scenes, required this.frame});

  final List<Scene> scenes;

  /// The app's MaterialApp, theme and app-wide providers around one scene. It is built again for every scene.
  final SceneFrame frame;

  @override
  State<SceneApp> createState() => SceneAppState();
}

class SceneAppState extends State<SceneApp> {
  static const enterTimeout = Duration(seconds: 10);
  static const stepTimeout = Duration(seconds: 5);
  static const motionTime = Duration(seconds: 4);
  static bool _registered = false;
  static SceneAppState? _live;

  final _body = GlobalKey();
  Scene? _scene;
  int _visit = 0;
  bool _still = true;

  @override
  void initState() {
    super.initState();
    final names = {for (final s in widget.scenes) s.name};
    if (names.length != widget.scenes.length) throw StateError('two scenes share a name');
    _live = this;
    if (_registered) return;
    _registered = true;
    _add('scenes', (s, _) async => s.catalogue());
    _add('goto', (s, p) => s.goto(p['scene']));
    _add('freeze', (s, p) async => s.freeze(p['on']));
    _add('motion', (s, _) => s.motion());
    _add('repeat', (s, p) => s.repeat(p['scene'], times: int.parse(p['times'] ?? '5'), fresh: p['fresh'] == 'true'));
  }

  @override
  void dispose() {
    if (_live == this) _live = null;
    super.dispose();
  }

  static void _add(String name, Future<Map<String, Object?>> Function(SceneAppState s, Map<String, String> p) run) {
    developer.registerExtension('ext.posha.qa.$name', (_, params) async {
      Map<String, Object?> answer;
      try {
        final live = _live;
        answer = live == null ? {'ok': false, 'error': 'no scene app on screen'} : await run(live, params);
      } catch (e) {
        answer = {'ok': false, 'error': '$e'};
      }
      return developer.ServiceExtensionResponse.result(jsonEncode(answer));
    });
  }

  Map<String, Object?> catalogue() => {
        'ok': true,
        'scenes': [
          for (final s in widget.scenes)
            {
              'name': s.name,
              'kind': s.kind,
              'timeoutMs': enterTimeout.inMilliseconds,
              'motion': {'kind': s.motion == SceneMotion.scroll ? 'fling' : 'still', 'ms': motionTime.inMilliseconds},
              if (s.steps.isNotEmpty) 'steps': s.steps.length,
              if (s.note != null) 'note': s.note,
            },
        ],
      };

  Future<Map<String, Object?>> goto(String? name) async {
    final scene = widget.scenes.where((s) => s.name == name).firstOrNull;
    if (scene == null) return {'ok': false, 'error': 'no scene $name'};
    // The old screen goes first, so nothing it does lands on the new data.
    setState(() => _scene = null);
    await _frame();
    await scene.setUp();
    setState(() {
      _scene = scene;
      _visit++;
    });
    await _frame();
    final open = scene.open;
    final context = _body.currentContext;
    if (open != null && context != null && context.mounted) open(context);
    final clock = Stopwatch()..start();
    while (!_shows(scene.expect)) {
      if (clock.elapsed > enterTimeout) return {'ok': false, 'scene': name, 'error': '"${scene.expect}" never showed'};
      await _frame();
    }
    return {'ok': true, 'scene': name};
  }

  /// Holds everything that honours Reduce Motion. On until a speed run needs movement.
  Map<String, Object?> freeze(String? on) {
    if (on != 'true' && on != 'false') return {'ok': false, 'error': 'on must be true or false'};
    setState(() => _still = on == 'true');
    return {'ok': true, 'frozen': _still, 'covers': const ['MediaQuery.disableAnimations']};
  }

  /// The same movement on every run, so two builds draw the same thing.
  Future<Map<String, Object?>> motion() async {
    final scene = _scene;
    if (scene == null) return {'ok': false, 'error': 'call goto first'};
    final clock = Stopwatch()..start();
    double? extent;
    if (scene.motion == SceneMotion.scroll) {
      final position = _mainScroll();
      if (position == null || position.maxScrollExtent <= 0) return {'ok': false, 'error': 'nothing to scroll'};
      extent = position.maxScrollExtent;
      final half = motionTime ~/ 2;
      await position.animateTo(extent, duration: half, curve: Curves.easeInOut);
      await position.animateTo(0, duration: half, curve: Curves.easeInOut);
    } else {
      await Future<void>.delayed(motionTime);
    }
    return {
      'ok': true,
      'scene': scene.name,
      'kind': scene.motion == SceneMotion.scroll ? 'fling' : 'still',
      'ms': clock.elapsedMilliseconds,
      'extent': extent,
    };
  }

  /// Opens [name] once and does its steps [times] times with the animations on, as a user would. `ms` is, per round and
  /// step, how long the app took to respond. [fresh] opens the scene again before every round.
  Future<Map<String, Object?>> repeat(String? name, {int times = 5, bool fresh = false}) async {
    final scene = widget.scenes.where((s) => s.name == name).firstOrNull;
    if (scene == null || scene.steps.isEmpty) return {'ok': false, 'error': 'no scene $name with steps'};
    final ms = <List<int>>[];
    Map<String, Object?> failed(int step, String why) =>
        {'ok': false, 'scene': name, 'round': ms.length, 'step': step + 1, 'tap': scene.steps[step].tap, 'error': why, 'ms': ms};
    final wasStill = _still;
    setState(() => _still = false);
    try {
      for (var round = 0; round < times; round++) {
        if (round == 0 || fresh) {
          final opened = await goto(name);
          if (opened['ok'] != true) return opened;
        }
        ms.add([]);
        for (final (i, step) in scene.steps.indexed) {
          final (at, why) = await _settled(step.tap);
          if (at == null) return failed(i, why);
          final clock = Stopwatch()..start();
          for (var t = 0; t < step.taps; t++) {
            if (t > 0) await Future<void>.delayed(const Duration(milliseconds: 60));
            _tap(at);
          }
          while (!((step.see == null || _shows(step.see!)) && (step.gone == null || !_shows(step.gone!)))) {
            if (clock.elapsed > stepTimeout) {
              return failed(i, step.see == null ? '"${step.gone}" is still there' : '"${step.see}" never showed');
            }
            await _frame();
          }
          ms.last.add(clock.elapsedMilliseconds);
          final see = step.see;
          if (step.taps > 1 && see != null) {
            // Long enough for a second page to be built, or the first one to leave.
            await Future<void>.delayed(const Duration(milliseconds: 500));
            final n = _count(see);
            if (n == 0) return failed(i, '${step.taps} quick taps opened "$see" and closed it again');
            if (n > 1) return failed(i, '${step.taps} quick taps opened "$see" $n times');
          }
        }
      }
      final all = [for (final r in ms) ...r]..sort();
      return {'ok': true, 'scene': name, 'rounds': times, 'ms': ms, 'slowest': all.last};
    } finally {
      if (mounted) setState(() => _still = wasStill);
    }
  }

  static int _pointer = 9000;

  void _tap(Offset at) {
    final view = View.of(context).viewId, id = ++_pointer;
    GestureBinding.instance
      ..handlePointerEvent(PointerDownEvent(viewId: view, pointer: id, position: at))
      ..handlePointerEvent(PointerUpEvent(viewId: view, pointer: id, position: at));
  }

  /// The middle of what reads [label] once it has stopped moving and nothing covers it, or why there is none.
  Future<(Offset?, String)> _settled(String label) async {
    final view = View.of(context).viewId;
    final clock = Stopwatch()..start();
    Offset? last;
    var same = 0;
    var why = 'nothing reads "$label"';
    while (clock.elapsed < stepTimeout) {
      final box = _labelled(label);
      final at = box?.localToGlobal(box.size.center(Offset.zero));
      same = at != null && at == last ? same + 1 : 0;
      last = at;
      if (box != null && at != null && same >= 3) {
        final hit = HitTestResult();
        WidgetsBinding.instance.hitTestInView(hit, at, view);
        if (hit.path.any((h) => h.target == box)) return (at, '');
        why = '"$label" is covered or off screen';
      }
      await _frame();
    }
    return (null, why);
  }

  /// The last match in paint order, so a sheet's button wins over the page's.
  RenderBox? _labelled(String label) {
    RenderBox? found;
    _walk((e) {
      final w = e.widget;
      final reads = w is RichText && w.text.toPlainText() == label || w is Semantics && w.properties.label == label;
      final box = reads ? e.findRenderObject() : null;
      if (box is RenderBox && box.hasSize) found = box;
    });
    return found;
  }

  Future<void> _frame() {
    WidgetsBinding.instance.scheduleFrame();
    return WidgetsBinding.instance.endOfFrame;
  }

  void _walk(void Function(Element e) visit) {
    void down(Element e) {
      visit(e);
      e.debugVisitOnstageChildren(down);
    }

    context.visitChildElements(down);
  }

  bool _shows(String text) {
    var found = false;
    _walk((e) {
      final w = e.widget;
      if (w is RichText && w.text.toPlainText().contains(text)) found = true;
    });
    return found;
  }

  /// How many times [text] is in the tree, pages hidden under others included.
  int _count(String text) {
    var n = 0;
    void down(Element e) {
      final w = e.widget;
      if (w is RichText && w.text.toPlainText().contains(text)) n++;
      e.visitChildren(down);
    }

    context.visitChildElements(down);
    return n;
  }

  /// The tallest vertical scrollable on screen.
  ScrollPosition? _mainScroll() {
    ScrollPosition? best;
    _walk((e) {
      if (e is! StatefulElement || e.state is! ScrollableState) return;
      final position = (e.state as ScrollableState).position;
      if (position.axis != Axis.vertical || !position.hasViewportDimension) return;
      if (best == null || position.viewportDimension > best!.viewportDimension) best = position;
    });
    return best;
  }

  @override
  Widget build(BuildContext context) {
    final scene = _scene;
    final media = MediaQueryData.fromView(View.of(context));
    return MediaQuery(
      data: media.copyWith(disableAnimations: _still, textScaler: TextScaler.noScaling),
      child: scene == null
          ? const SizedBox.expand()
          : KeyedSubtree(
              key: ValueKey(_visit),
              child: widget.frame(context, Builder(key: _body, builder: scene.build)),
            ),
    );
  }
}
