// The app's trip planner for the website's server: scripts/build_planner.sh compiles it to functions/planner/engine.cjs.
// Two functions, text in and text out: plannerLoad(timetable, metro) once, then plannerAsk(question).
import 'dart:js_interop';


import 'planner_json.dart';

@JS('plannerLoad')
external set _load(JSFunction f);
@JS('plannerAsk')
external set _ask(JSFunction f);

void main() {
  late PlannerJson planner;
  _load = ((JSString timetable, JSString metro) {
    planner = PlannerJson.load(timetable.toDart, metro.toDart);
  }).toJS;
  _ask = ((JSString question) => planner.ask(question.toDart).toJS).toJS;
}
