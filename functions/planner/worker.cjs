// Runs the app's compiled planner (engine.cjs) off the main thread: a question takes about 0.1 s of work.
const { parentPort } = require('node:worker_threads');
const fs = require('node:fs'), path = require('node:path'), zlib = require('node:zlib');

globalThis.self = globalThis; // what Dart's compiled code expects of a browser
require('./engine.cjs');
const at = (...p) => path.join(__dirname, '..', '..', ...p);
globalThis.plannerLoad(zlib.gunzipSync(fs.readFileSync(at('data', 'timetable.json.gz'))).toString(), fs.readFileSync(at('public', 'metro.json'), 'utf8'));

parentPort.on('message', ({ id, q }) => {
  try { parentPort.postMessage({ id, text: globalThis.plannerAsk(q) }); }
  catch (e) { parentPort.postMessage({ id, error: String(e?.message || e) }); }
});
