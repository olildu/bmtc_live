// API handler (served by server.js): our own trip planner, the same one as in the iPhone app, on BMTC's and BMRCL's
// published timetables. Chalo is asked only for the IDs of the buses found (for their live positions) and for fares the
// timetable lacks; without it the trips still come, just with no live buses.
//   GET /api/own?flat&flon&tlat&tlon[&at=ms]             {journeys, direct, stations, partial, stops, pending}
//   GET /api/own?flat&flon&tlat&tlon&hail=bike|auto[&at] {hail, whole, stops, pending}: trips with a bike or auto part
// `pending` rides were not looked up in time: asking again a little later finds them.
// The choices and limits here follow mobile/lib/data/repositories/own_journey_repository.dart and live_ids.dart.
import { Worker } from 'node:worker_threads';
import { API, getJson, istNow, istAt, tripPlans, legStop, dist } from './plan.js';

const WORKER = new URL('../planner/worker.cjs', import.meta.url);
const ASK_MS = 15000, MAX_WAITING = 40;
const MATCH_MS = 3000, PARALLEL = 6, MAX_DETAILS = 6, MAX_KNOWN = 6000, SURE_MS = 24 * 3600e3, UNSURE_MS = 3600e3, RETRY_MS = 30e3;
const OFF_M = 150, STATION_M = 350, KEEP = { bus: 0, busmetro: 12, metro: 4, transfer: 8 }, KEEP_PARTIAL = 6;
const MAX_SINGLE = 10, DUE_MS = 90 * 60e3, MAX_DUE = 12, MAX_DIRECT = 18, MAX_STATION = 14, MAX_FARES = 4;

const routeNo = n => String(n).trim().split(' ')[0];
const walkSecs = (a, b) => Math.round(dist(a, b) * 1.3 / 80 * 60);

// ---- the planner, in a worker that starts with the first question and again after a crash ----
let worker = null, asked = new Map(), nextId = 0;
function start() {
  const w = worker = new Worker(WORKER);
  const fail = e => { if (worker !== w) return; worker = null; for (const p of asked.values()) p.no(new Error(`planner stopped: ${e?.message || e}`)); asked = new Map(); };
  w.on('message', ({ id, text, error }) => { const p = asked.get(id); asked.delete(id); error ? p?.no(new Error(error)) : p?.ok(text); });
  w.on('error', fail); w.on('exit', fail); w.unref();
}
function ask(q) {
  if (asked.size >= MAX_WAITING) return Promise.reject(new Error('planner busy'));
  if (!worker) start();
  return new Promise((ok, no) => {
    const id = ++nextId, t = setTimeout(() => { asked.delete(id); no(new Error('planner timed out')); }, ASK_MS);
    asked.set(id, { ok: x => { clearTimeout(t); ok(JSON.parse(x)); }, no: e => { clearTimeout(t); no(e); } });
    worker.postMessage({ id, q: JSON.stringify(q) });
  });
}

// ---- Chalo's IDs for a ride of the timetable, which has only names and places ----
const number = n => routeNo(n).replaceAll('-', '').toUpperCase(), plain = s => String(s || '').toUpperCase().replace(/[^A-Z0-9]/g, '');
const known = new Map(), pending = new Map(), failed = new Map(), waiting = [];
let running = 0;
const place = s => `${s.lat.toFixed(5)},${s.lon.toFixed(5)}`;
const rideId = b => `tt~${b.route}~${place(b.board)}~${place(b.alight)}`;

// where a route passes the ride's first stop and later its last; if it comes by twice, the shorter ride
function passes(stops, b) {
  const ends = stops.map((s, j) => [j, dist(s, b.alight)]).filter(e => e[1] <= OFF_M), most = b.stops * 2 + 8;
  let best = null, least = Infinity;
  stops.forEach((s, i) => {
    const a = dist(s, b.board);
    if (a <= OFF_M) for (const [j, d] of ends) { const cost = a + d + 2 * (j - i); if (j > i && j - i <= most && cost < least) { least = cost; best = [s, stops[j]]; } }
  });
  return best;
}
async function lookUp(b) {
  const { day } = istNow(), no = routeNo(b.route), num = number(b.route), name = plain(b.route), to = plain(b.headsign), tried = new Set();
  let error = null, stale = null;
  for (const q of new Set([no, no.replaceAll('-', ''), b.route.trim()])) {
    if (stale) break;
    const found = ((await getJson(`${API}/v4/BENGALURU/search?str=${encodeURIComponent(q)}&day=${day}`, 8000)).routes || []).slice(0, 20)
      .filter(r => r.route_id && number(r.route_name) === num);
    const rank = r => { const end = plain(r.last_stop_name); return (plain(r.route_name) === name ? 0 : 2) + (to && end && (end.startsWith(to) || to.startsWith(end)) ? 0 : 1); };
    for (const r of found.map(r => [rank(r), r]).sort((x, y) => x[0] - y[0]).map(x => x[1])) {
      if ((stale && plain(r.route_name) !== name) || tried.size >= MAX_DETAILS || tried.has(r.route_id)) continue;
      tried.add(r.route_id);
      let d;
      try { d = (await getJson(`${API}/v4/BENGALURU/routedetails?route_id=${encodeURIComponent(r.route_id)}&day=${day}`, 8000)).route || {}; }
      catch (e) { error = e; continue; }
      const stops = (d.stopSequenceWithDetails || []).map(s => ({ id: s.stop_id, name: s.stop_name, lat: s.stop_lat, lon: s.stop_lon })), at = passes(stops, b);
      if (!at) continue;
      let same = null;
      try {
        const g = await getJson(`${API}/v5/BENGALURU/routesbetweenstops?fromStopId=${at[0].id}&toStopId=${at[1].id}&mTicketEnabled=true`, 8000);
        same = (Array.isArray(g) ? g : []).filter(x => x.routeId && routeNo(x.routeName || '') === routeNo(r.route_name)).map(x => x.routeId);
      } catch {} // its own ID still works
      const match = { board: at[0], alight: at[1], ids: [...new Set([r.route_id, ...(same || [])])], tags: d.spf || [], stops };
      if (!same) return [stale || match, false];
      if (same.includes(r.route_id)) return [match, true];
      stale ??= match; // Chalo no longer lists it between its own stops: a twin may have the buses
    }
  }
  if (!stale && error) throw error;
  return [stale, false];
}
// the match, null when Chalo has no such route, or undefined when that is not known (yet)
function matchOf(b) {
  const key = rideId(b), k = known.get(key);
  if (k && k.until > Date.now()) return Promise.resolve(k.match);
  if (failed.get(key) > Date.now()) return Promise.resolve(undefined);
  if (!pending.has(key)) pending.set(key, (async () => {
    if (running >= PARALLEL) await new Promise(go => waiting.push(go)); else running++;
    try {
      const [match, sure] = await lookUp(b);
      known.delete(key); known.set(key, { match, until: Date.now() + (sure ? SURE_MS : UNSURE_MS) });
      if (known.size > MAX_KNOWN) known.delete(known.keys().next().value);
      failed.delete(key);
      return match;
    } catch { failed.set(key, Date.now() + RETRY_MS); if (failed.size > MAX_KNOWN) failed.clear(); return undefined; }
    finally { pending.delete(key); waiting.length ? waiting.shift()() : running--; }
  })());
  return pending.get(key);
}
// fares missing from the timetable, or only guessed: Chalo's for the same bus between the same stops
const fares = new Map();
async function askFare(b, when) {
  for (const it of await tripPlans(b.board, b.alight, when, MATCH_MS)) {
    const rides = (it.legs || []).filter(l => l.mode === 'BUS'), l = rides[0];
    if (rides.length !== 1 || it.total_fare == null || routeNo(l.route_name || l.routeName || '') !== routeNo(b.route)) continue;
    if (dist(legStop(l, 'first'), b.board) > OFF_M || dist(legStop(l, 'last'), b.alight) > OFF_M) continue;
    if (fares.size > MAX_KNOWN) fares.clear();
    return fares.set(rideId(b), it.total_fare);
  }
}
async function matchAll(buses, when) {
  const rides = [...new Map(buses.map(b => [rideId(b), b]))], out = new Map();
  const unpriced = rides.filter(([k, b]) => (b.fare == null || b.about) && !fares.has(k)).slice(0, MAX_FARES);
  let timer;
  await Promise.race([
    Promise.all([...rides.map(async ([k, b]) => { const m = await matchOf(b); if (m !== undefined) out.set(k, m); }), ...unpriced.map(([, b]) => askFare(b, when).catch(() => {}))]),
    new Promise(ok => { timer = setTimeout(ok, MATCH_MS); }),
  ]);
  clearTimeout(timer);
  return { found: new Map(out), pending: rides.filter(([k]) => !out.has(k)).length };
}

// ---- answers ----
const stop = ([index, name, lat, lon]) => ({ index, name, lat, lon });
const bus = b => ({ ...b, board: stop(b.board), alight: stop(b.alight) });
const trip = t => ({ ...t, legs: t.legs.map(l => l.route ? bus(l) : l) });
const keyOf = t => `${t.hailStart ? 'HS' : t.hailEnd ? 'HE' : t.remainingM == null ? 'P' : 'R'}:own:` +
  t.legs.map(l => l.route ? `${routeNo(l.route)}@${l.board.index}>${l.alight.index}` : `m${l.from}>${l.to}`).join('|');
const kindOf = t => { const n = t.legs.filter(l => l.route).length; return n > 1 ? 'transfer' : n < t.legs.length ? (n ? 'busmetro' : 'metro') : 'bus'; };

function legOf(b, m) {
  const k = rideId(b), x = m.found.get(k), asked = fares.get(k), at = s => ({ id: `tt~${place(s)}`, name: s.name, lat: s.lat, lon: s.lon });
  return { mode: 'bus', routeId: x?.ids[0] || k, ids: x?.ids || [], name: b.route, to: b.headsign, tags: x?.tags || [], board: x?.board || at(b.board), alight: x?.alight || at(b.alight),
    stops: b.stops, travelTime: Math.round((b.arr - b.dep) / 1000), fare: asked ?? b.fare, ...(asked == null && b.about && { about: true }), dep: b.dep, arr: b.arr };
}
function journeyOf(t, m) {
  const legs = [];
  for (const l of t.legs) {
    if (l.route) legs.push(legOf(l, m));
    else if (legs.at(-1)?.mode === 'metro') legs.at(-1).to = l.to; // two trains are one ride: the metro timetable has the change
    else legs.push({ mode: 'metro', from: l.from, to: l.to });
  }
  return { key: keyOf(t), kind: kindOf(t), legs, ...(t.remainingM != null && { remainingM: t.remainingM }), ...(t.hailStart && { hailStart: t.hailStart }), ...(t.hailEnd && { hailEnd: t.hailEnd }) };
}
const busesOf = trips => trips.flatMap(t => t.legs.filter(l => l.route));
const stopLists = m => Object.fromEntries([...m.found.values()].filter(Boolean).map(x => [x.ids[0], x.stops]));

function pick(trips) {
  const single = new Map(), more = new Map();
  for (const t of trips) {
    if (t.legs.length === 1 && t.legs[0].route && t.remainingM == null) {
      const no = routeNo(t.legs[0].route), seen = single.get(no);
      if (!seen || t.arr < seen.arr) single.set(no, t);
    } else if (!more.has(keyOf(t))) more.set(keyOf(t), t);
  }
  const left = { ...KEEP }, all = [...more.values()], rough = t => t.legs.reduce((s, l) => s + 300 + (l.arr - l.dep) / 1000, t.walkM / 80 * 60);
  return {
    whole: [...[...single.values()].sort((a, b) => a.arr - b.arr).slice(0, MAX_SINGLE),
      ...all.filter(t => t.remainingM == null).sort((a, b) => rough(a) - rough(b)).filter(t => left[kindOf(t)]-- > 0)],
    partial: all.filter(t => t.remainingM != null).sort((a, b) => a.remainingM - b.remainingM).slice(0, KEEP_PARTIAL),
  };
}
// of the buses that go straight there: first those due soon, then a few more, which may be on the road off the timetable
function pickDirect(all, from, to, now) {
  const walk = b => dist(from, b.board) + dist(b.alight, to), there = b => b.arr + walkSecs(b.alight, to) * 1000, best = new Map();
  const add = (list, most) => { for (const b of list) if (best.size < most && !best.has(routeNo(b.route))) best.set(routeNo(b.route), b); };
  add(all.filter(b => b.dep < now + DUE_MS).sort((a, b) => there(a) - there(b)), MAX_DUE);
  add([...all].sort((a, b) => walk(a) - walk(b)), MAX_DIRECT);
  return [...best.values()];
}

let stations = null; // of the metro, by ID
async function stationMap() {
  if (stations) return stations;
  const { readFile } = await import('node:fs/promises');
  const j = JSON.parse(await readFile(new URL('../../public/metro.json', import.meta.url), 'utf8'));
  return stations = new Map(Object.values(j.lines).flatMap(l => l.stations.map(([id, name, lat, lon]) => [String(id), { id, name, lat, lon }])));
}

export async function own(q) {
  const [flat, flon, tlat, tlon] = ['flat', 'flon', 'tlat', 'tlon'].map(k => parseFloat(q[k]));
  if (![flat, tlat].every(x => x > 12 && x < 14) || ![flon, tlon].every(x => x > 76.5 && x < 78.8)) throw Object.assign(new Error('both places must be around Bengaluru'), { status: 400 });
  const now = Date.now(), at = Math.min(Math.max(parseFloat(q.at) || now, now), now + 60 * 86400e3), when = at > now ? istAt(at) : istNow();
  const from = { lat: flat, lon: flon }, to = { lat: tlat, lon: tlon }, base = { from: [flat, flon], to: [tlat, tlon], at: Math.round(at) };
  if (q.hail) {
    if (q.hail !== 'bike' && q.hail !== 'auto') throw Object.assign(new Error('hail is bike or auto'), { status: 400 });
    const a = await ask({ ...base, hail: q.hail, only: 'hail' }), trips = a.hail.map(trip), m = await matchAll(busesOf(trips), when);
    return { hail: trips.map(t => journeyOf(t, m)), whole: a.whole, stops: stopLists(m), pending: m.pending };
  }
  const [a, st] = await Promise.all([ask(base), stationMap()]);
  const { whole, partial } = pick(a.trips.map(trip)), direct = pickDirect(a.direct.map(bus), from, to, at), near = new Map();
  for (const [id, list] of Object.entries(a.stations)) for (const b of list.map(bus).sort((x, y) => dist(from, x.board) - dist(from, y.board)))
    if (st.has(id) && dist(b.alight, st.get(id)) <= STATION_M && !near.has(routeNo(b.route) + id)) near.set(routeNo(b.route) + id, { b, id });
  const feed = [...near.values()].sort((x, y) => dist(from, x.b.board) - dist(from, y.b.board)).slice(0, MAX_STATION);
  const m = await matchAll([...busesOf(whole), ...direct, ...feed.map(x => x.b), ...busesOf(partial)], when);
  return {
    journeys: whole.map(t => journeyOf(t, m)), partial: partial.map(t => journeyOf(t, m)), direct: direct.map(b => legOf(b, m)),
    stations: feed.map(({ b, id }) => ({ ...legOf(b, m), stationId: id })), stops: stopLists(m), pending: m.pending,
  };
}

export async function onRequestGet({ request }) {
  try { return Response.json(await own(Object.fromEntries(new URL(request.url).searchParams)), { headers: { 'cache-control': 'no-store' } }); }
  catch (e) { return Response.json({ error: String(e.message || e) }, { status: e.status || 502 }); }
}
