#!/bin/sh
# Compiles the iPhone app's trip planner (mobile/lib/data/planner) to functions/planner/engine.cjs for the website.
# Run it after changing the planner or mobile/tool/planner_*.dart, and commit the result: the Docker build has no Dart.
set -e
cd "$(dirname "$0")/../mobile"
dart compile js -O2 --no-source-maps -o ../functions/planner/engine.cjs tool/planner_js.dart
rm -f ../functions/planner/engine.cjs.deps
