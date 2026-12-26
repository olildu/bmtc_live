// Plan trip: every way to get there (one bus, bus + metro, metro, two buses) becomes a list of legs, ranked by LIVE
// ARRIVAL TIME: walk to the stop, the first bus you can catch (its live ETA at your stop), when that same bus reaches
// your drop-off, scheduled metro trains, then the walk. The trips come from our own planner (/api/own, the iPhone app's),
// or from Chalo's when that is chosen in Settings or ours can't be reached. A trip with a bike taxi or auto at one end is
// one more option among them, by the app's rules (mobile/lib/domain/logic/hail_logic.dart).
import * as E from './engine.js';

const BUS_MPM = 250, STATION_ENTRY = 180, METRO_TRANSFER = 240, NO_BUS_WAIT = 600, SETTLE_MS = 6000, NO_FEED_MS = 12000;
const MAX_METRO_WAIT = 3600, EST_WAIT = 480, MISSED_MS = 90e3, MAX_LIVE = 46, MAX_PARTIAL = 6;
const HAIL_TRIP_M = 4500, HAIL_STALE = 300e3, HAIL_RETRY = 60e3, RUPEE = 12, LATER_TRIES = 3, LATER_MS = 5000;
const KEEP = { bus: 20, busmetro: 12, metro: 6, transfer: 8 }; // options kept of each kind, by rough time

const getJ = async u => { const r = await fetch(u), j = await r.json(); if (!r.ok || j?.error) throw new Error(j?.error || r.status); return j; };
const round = p => ({ lat: p.lat, lon: p.lon, name: p.name, ...(p.id != null && { id: p.id }) });
const todayMs = () => Date.now() - E.istNow() * 1000;
const toSecs = ms => (ms - todayMs()) / 1000;

const state = { from: null, to: null, when: { mode: 'now' }, sort: 'fast', status: 'idle', error: null, night: false };
let opts = [], lists = new Map(), groups = {}, seq = 0, since = 0, heard = 0, wanted = null, scoredAt = 0, pass = new Map(), emitT = null;
let hailOpts = [], hailAt = 0, hailShown = null, whole = null, laterT = null;
const MAX_BUS_WAIT = 7200; // nobody changes buses to wait longer than this
const rideTimes = new Map(), rideKey = l => `${E.routeNo(l.name)}@${l.board.id}>${l.alight.id}`; // published times of each bus leg, kept between plans

const planned = () => state.when.mode !== 'now';
const settled = () => planned() || (heard > 0 && Date.now() - heard > SETTLE_MS) || (since > 0 && Date.now() - since > NO_FEED_MS);
const setStops = (id, stops) => lists.set(id, { stops, idx: new Map(stops.map((s, k) => [s.id, k])) });
const changed = () => { scoredAt = 0; emitT ??= setTimeout(() => { emitT = null; E.emit('trip'); }, 60); };

// ---- stations ----
const stationOf = id => E.stations().find(s => s.id === id);
const near = (p, maxM, n) => E.stations().map(s => ({ ...s, d: E.dist(p, s) })).filter(s => s.d <= maxM).sort((a, b) => a.d - b.d).slice(0, n);
// stations worth taking a bus to: least (bus ride there + metro to the destination station)
const boardingStations = (from, dst) => near(from, 9000, 999).filter(s => s.id !== dst.id && s.d > 1200)
  .map(s => ({ ...s, score: s.d * 1.4 / BUS_MPM * 60 + E.staticMetro(s.id, dst.id) })).sort((a, b) => a.score - b.score).slice(0, 3);

// ---- building the options ----
const walkLeg = (a, b) => ({ t: 'walk', from: round(a), to: round(b) });
const busLeg = r => ({ t: 'bus', routeId: r.routeId, name: r.name, tags: r.tags || [], board: r.board, alight: r.alight, fare: r.fare ?? null, travelTime: r.travelTime || null, dep: r.dep || null, arr: r.arr || null });
const busKey = r => `${r.routeId}@${r.board.id}>${r.alight.id}`;

function build(journeys, direct, tometro, dSt, from, to, hasMetro) {
  const out = new Map();
  const add = o => { const prev = out.get(o.key); if (!prev || (o.src === 'plan' && prev.src !== 'plan')) out.set(o.key, o); };
  for (const j of journeys) { // the trip planner: exact itineraries, with fares
    const rides = j.legs.filter(l => l.mode !== 'walk'), nb = rides.filter(l => l.mode === 'bus').length, nm = rides.length - nb;
    const kind = nb > 1 ? 'transfer' : nm ? (nb ? 'busmetro' : 'metro') : 'bus';
    let legs = [], at = from;
    for (const l of rides) {
      if (l.mode === 'bus') { legs.push(walkLeg(at, l.board), busLeg(l)); at = l.alight; continue; }
      const a = hasMetro && near(l.board, 400, 1)[0], b = hasMetro && near(l.alight, 400, 1)[0];
      if (!a || !b) { legs = null; break; }
      legs.push(walkLeg(at, a), { t: 'metro', from: a.id, to: b.id }); at = b;
    }
    if (!legs || !rides.length) continue;
    legs.push(walkLeg(at, to));
    // a metro-only journey gets the same key as the one built below, so it isn't listed twice
    const m = legs.filter(l => l.t === 'metro');
    add({ key: kind === 'metro' && m.length === 1 ? `M:${m[0].from}>${m[0].to}` : 'P:' + j.key, kind, legs, fare: j.fare, src: 'plan' });
  }
  for (const d of Array.isArray(direct) ? direct : []) // direct buses between stops near both ends (any hour)
    add({ key: 'P:' + busKey(d), kind: 'bus', legs: [walkLeg(from, d.board), busLeg(d), walkLeg(d.alight, to)], fare: null, src: 'direct' });
  const dst = dSt[0];
  if (dst) {
    for (const r of (Array.isArray(tometro) ? tometro : []).slice(0, 14)) { // a bus to a metro station, then the metro
      const st = stationOf(r.stationId);
      if (st && st.id !== dst.id) add({ key: `T:${busKey(r)}>${st.id}`, kind: 'busmetro', legs: [walkLeg(from, r.board), busLeg(r), walkLeg(r.alight, st), { t: 'metro', from: st.id, to: dst.id }, walkLeg(dst, to)], fare: null, src: 'tometro' });
    }
    for (const a of near(from, 1500, 2)) for (const b of dSt) if (a.id !== b.id) // walk to a station near you
      add({ key: `M:${a.id}>${b.id}`, kind: 'metro', legs: [walkLeg(from, a), { t: 'metro', from: a.id, to: b.id }, walkLeg(b, to)], fare: null, src: 'metro' });
  }
  return [...out.values()];
}

// ---- our own planner ----
// A bus that isn't matched to Chalo has no IDs: it is shown from the timetable and never asked for live.
const ownBus = l => ({ ...busLeg(l), ids: l.ids, to: l.to, stops: l.stops, about: !!l.about });
function ownOption(j, from, to) {
  const legs = [], hail = (a, b, h) => ({ t: 'hail', from: round(a), to: round(b), h });
  let at = from;
  for (const [i, l] of j.legs.entries()) {
    const metro = l.mode === 'metro', a = metro ? stationOf(l.from) : l.board, b = metro ? stationOf(l.to) : l.alight;
    if (!a || !b) return null;
    legs.push(!i && j.hailStart ? hail(at, a, j.hailStart) : walkLeg(at, a), metro ? { t: 'metro', from: l.from, to: l.to } : ownBus(l)); at = b;
  }
  if (j.remainingM == null) legs.push(j.hailEnd ? hail(at, to, j.hailEnd) : walkLeg(at, to));
  return { key: j.key, kind: j.kind, legs, fare: null, src: 'own', hail: !!(j.hailStart || j.hailEnd), ...(j.remainingM != null && { partial: true, remainingM: j.remainingM }) };
}
function buildOwn(r, dSt, from, to) {
  const out = r.journeys.map(j => ownOption(j, from, to)).filter(Boolean), dst = dSt[0];
  for (const d of r.direct) out.push({ key: `D:own:${E.routeNo(d.name)}`, kind: 'bus', legs: [walkLeg(from, d.board), ownBus(d), walkLeg(d.alight, to)], fare: null, src: 'direct' });
  for (const s of dst ? r.stations : []) {
    const st = stationOf(s.stationId);
    if (st && st.id !== dst.id) out.push({ key: `T:own:${E.routeNo(s.name)}>${st.id}`, kind: 'busmetro', legs: [walkLeg(from, s.board), ownBus(s), walkLeg(s.alight, st), { t: 'metro', from: st.id, to: dst.id }, walkLeg(dst, to)], fare: null, src: 'tometro' });
  }
  return [...out, ...build([], [], [], dSt, from, to, dSt.length > 0)];
}
// the times BMTC publishes for these rides, for buses nobody has seen live yet; without them the wait is a guess
function loadTimes(list) {
  const legs = [...new Map(list.flatMap(o => o.legs.filter(l => l.t === 'bus')).filter(l => !rideTimes.has(rideKey(l))).map(l => [rideKey(l), l])).values()].slice(0, 40);
  if (legs.length) getJ(`/api/timetable?ride=${encodeURIComponent(legs.map(l => `${E.routeNo(l.name)}@${l.board.lat},${l.board.lon}>${l.alight.lat},${l.alight.lon}`).join(';'))}`)
    .then(j => { legs.forEach((l, i) => rideTimes.set(rideKey(l), j.rides?.[i] || [])); changed(); }, () => {});
}

// ---- a bike taxi or auto for one end ----
const hailKind = () => ['bike', 'auto'].includes(E.saved.hail) ? E.saved.hail : null;
// The one to list next to the others. Costs are seconds: the arrival, the whole fare, and what can go wrong with the bike.
function bestHail(others) {
  const now = E.istNow(), able = others.filter(o => !o.partial && !o.eff.noBus && !o.eff.late), startIn = state.when.mode === 'at' ? toSecs(state.when.ms) - now : 0;
  const rides = o => new Set(o.eff.steps.flatMap(s => s.l.t === 'bus' ? [E.routeNo(s.l.name)] : s.sched ? s.sched.legs.map(m => 'from ' + m.from.id) : []));
  const seen = able.map(o => ({ at: o.eff.arrive, r: rides(o) })), leaveIn = o => Math.max(0, o.eff.leaveAt - now);
  const cost = o => {
    const start = o.legs[0].t === 'hail', mine = rides(o), fare = o.total ?? o.legs.reduce((s, l) => s + (l.t === 'hail' ? l.h.fare : l.t === 'walk' ? 0 : 40), 0);
    // on a bus or metro of theirs and there no sooner: last. Under two minutes to spare after the bike: one slow pickup and the bus is gone.
    const pointless = seen.some(x => o.eff.arrive >= x.at && [...x.r].some(r => mine.has(r)));
    return o.eff.arrive + fare * RUPEE + (start ? 180 + Math.max(0, 120 - leaveIn(o) + startIn) * 2 : 0) + (pointless ? 600 : 0) - (o.key === hailShown ? 120 : 0);
  };
  const max = (E.saved.walkMax || 15) * 60 + 30, far = o => o.legs[0].t === 'walk' && E.walkSecs(o.legs[0].from, o.legs[0].to) > max;
  const ok = hailOpts.filter(o => !o.eff.noBus && !o.eff.late && !far(o) && (E.saved.metro || !o.legs.some(l => l.t === 'metro')) && (!able.length || state.when.mode === 'by' || leaveIn(o) - startIn <= 3600));
  return ok.map(o => [cost(o), o]).sort((a, b) => a[0] - b[0])[0]?.[1] || null;
}
// Worked out again when it has got old, as a bike is booked for now; sooner when the listed one lost its bus.
async function loadHail(lost = false) {
  const kind = hailKind(), { from, to } = state, me = seq;
  if (!kind) { if (hailOpts.length || whole) { hailOpts = []; whole = null; changed(); } hailAt = 0; return; }
  if (!from || !to || !E.has('plan') || Date.now() - hailAt < (lost ? HAIL_RETRY : HAIL_STALE)) return;
  hailAt = Date.now();
  try {
    const at = planAt(), r = await getJ(`/api/own?${where(at)}&hail=${kind}`);
    if (me !== seq || kind !== hailKind()) return;
    for (const [id, stops] of Object.entries(r.stops || {})) setStops(id, stops);
    whole = r.whole;
    hailOpts = E.dist(from, to) < HAIL_TRIP_M ? [] : r.hail.map(j => ownOption(j, from, to)).filter(Boolean);
    if (r.pending) hailAt = Date.now() - HAIL_STALE + 8000; // the rest of the live buses are known by then
    loadTimes(hailOpts);
    if (!planned() && state.status === 'ok') connect(true);
    changed();
  } catch { hailAt = Date.now() - HAIL_STALE + HAIL_RETRY; }
}

// a direct bus that passes a metro station on the way: "get off there and take the metro" is an option of its own
function forks(dst, from, to) {
  const out = [];
  if (!dst) return out;
  const have = new Set(opts.filter(o => o.kind === 'busmetro').map(o => { const b = o.legs.find(l => l.t === 'bus'); return `${E.routeNo(b.name)}@${b.board.id}`; }));
  for (const o of opts) {
    if (o.kind !== 'bus') continue;
    const l = o.legs.find(x => x.t === 'bus'), sl = lists.get(l.routeId), a = sl?.idx.get(l.board.id), b = sl?.idx.get(l.alight.id);
    if (a == null || b == null || b <= a || have.has(`${E.routeNo(l.name)}@${l.board.id}`)) continue;
    let best = null;
    for (let k = a + 1; k < b; k++) {
      const stop = sl.stops[k], st = near(stop, 400, 1)[0];
      // a station right where you start is just the plain metro option
      if (!st || st.id === dst.id || E.dist(from, st) < 1500) continue;
      const est = ((k - a) / (b - a)) * rideSecs(l) + E.walkSecs(stop, st) + E.staticMetro(st.id, dst.id) + E.walkSecs(dst, to);
      if (!best || est < best.est) best = { est, stop, st, f: (k - a) / (b - a) };
    }
    if (best) out.push({ est: best.est, o: { key: 'F:' + o.key, kind: 'busmetro', parent: o, fare: null, src: 'fork',
      // the planner's times are for the whole ride: only its share up to this stop counts
      legs: [o.legs[0], { ...l, alight: best.stop, fare: null, arr: null, dep: l.dep, travelTime: l.travelTime ? l.travelTime * best.f : null }, walkLeg(best.stop, best.st), { t: 'metro', from: best.st.id, to: dst.id }, walkLeg(dst, to)] } });
  }
  return out.sort((x, y) => x.est - y.est).slice(0, 6).map(x => x.o);
}

// every route ID of the same number that runs board -> alight: live buses appear under any of them
function groupLeg(l) {
  const ids = (groups?.[`${l.board.id}>${l.alight.id}`] || []).filter(r => E.routeNo(r.name) === E.routeNo(l.name)).map(r => r.routeId);
  l.ids = [...new Set([l.routeId, ...ids])];
  return l;
}
// two options are the same ride when every leg matches by route number and stops. One-bus trips on the same number from
// the same stop catch the same buses: keep the quickest drop-off.
function dedupe(list) {
  const seen = new Set();
  return [...list].sort((a, b) => roughSecs(a.legs) - roughSecs(b.legs)).filter(o => {
    const bus = o.legs.filter(l => l.t === 'bus');
    const sig = o.kind === 'bus' && bus.length === 1 ? `bus:${E.routeNo(bus[0].name)}@${bus[0].board.id}`
      : o.kind + ':' + o.legs.map(l => l.t === 'bus' ? `${E.routeNo(l.name)}@${l.board.id}>${l.alight.id}` : l.t === 'metro' ? `m${l.from}>${l.to}` : '').join('|');
    if (seen.has(sig)) return false;
    seen.add(sig); return true;
  });
}
function rideSecs(l) {
  if (l.travelTime) return l.travelTime;
  const sl = lists.get(l.routeId), a = sl?.idx.get(l.board.id), b = sl?.idx.get(l.alight.id);
  if (a != null && b != null && b > a) { let m = 0; for (let k = a; k < b; k++) m += E.dist(sl.stops[k], sl.stops[k + 1]); return m / BUS_MPM * 60; }
  return E.dist(l.board, l.alight) * 1.4 / BUS_MPM * 60;
}
const roughSecs = legs => legs.reduce((t, l) => t + (l.t === 'walk' ? E.walkSecs(l.from, l.to) : l.t === 'hail' ? l.h.secs : l.t === 'bus' ? 300 + rideSecs(l) : E.staticMetro(l.from, l.to)), 0);
const prune = list => Object.keys(KEEP).flatMap(k => list.filter(o => o.kind === k).map(o => ({ o, t: roughSecs(o.legs) })).sort((a, b) => a.t - b.t).slice(0, KEEP[k]).map(x => x.o));

// ---- live scoring ----
// the first bus that reaches your stop after you do (30 s grace), and when that same bus reaches your drop-off.
// arrivalsAt() leaves out vehicles that stopped reporting; one already past your stop is left out here.
function catchBus(l, readyIn) {
  const k = l.board.id + '|' + l.ids.join();
  if (!pass.has(k)) pass.set(k, E.arrivalsAt(l.board.id, l.ids));
  const sl = lists.get(l.routeId), bi = sl?.idx.get(l.board.id);
  let best = null;
  for (const a of pass.get(k)) {
    if (a.eta < readyIn - 30 || (a.bus && E.fresh(a.bus.ts) !== 'live')) continue;
    if (bi != null && (sl.idx.get(a.bus?.nextStop) ?? 0) > bi) continue;
    const ea = E.etaOf(l.alight.id, a.routeId, a.key), liveRide = ea != null && ea > a.eta, arr = liveRide ? ea : a.eta + rideSecs(l);
    if (!best || arr < best.arr) best = { key: a.key, vNo: a.bus?.vNo || '', routeId: a.routeId, bus: a.bus || null, eb: a.eta, arr, liveRide };
  }
  return best;
}
// the live bus that gets to your stop last before you can: worth showing, though this trip is not in time for it
function missedBus(l, readyIn) {
  const a = (pass.get(l.board.id + '|' + l.ids.join()) || []).filter(x => x.eta >= 0 && x.eta < readyIn - 30 && x.bus && E.fresh(x.bus.ts) === 'live').at(-1);
  return a ? { key: a.key, bus: a.bus, at: E.istNow() + a.eta, by: readyIn - a.eta } : null;
}
// The next bus in BMTC's timetable from `ready` on, as seconds of today. A live bus that comes too soon is most likely
// the trip listed closest to it, so the next one is after that.
function timetabled(l, ready, missedAt = null) {
  const all = [-86400, 0, 86400].flatMap(d => (rideTimes.get(rideKey(l)) || []).map(([m, ride]) => [m * 60 + d, ride * 60])).sort((a, b) => a[0] - b[0]);
  const gone = missedAt == null || !all.length ? -Infinity : all.reduce((a, b) => Math.abs(b[0] - missedAt) < Math.abs(a[0] - missedAt) ? b : a)[0];
  const t = all.find(x => x[0] >= ready && x[0] > gone);
  return t ? { dep: t[0], arr: t[0] + t[1] } : null;
}
// to allow between two buses on top of the walk: more late in the evening, when missing one costs most
const changeSecs = at => { const s = (at % 86400 + 86400) % 86400; return s >= 21 * 3600 || s < 4 * 3600 ? 300 : 180; };
// base == null: leaving now, with live buses. Otherwise for `base` (IST secs): the planner's scheduled times when that
// bus fits, else an estimated wait and ride; metro from its timetable.
function scoreLegs(legs, base = null) {
  const now = base == null ? E.istNow() : base, steps = [];
  let t = 0, walk = 0, noBus = false, live = false, metroUsed = false, first = null, sawRide = false;
  for (const l of legs) {
    if (l.t === 'walk') { const w = E.walkSecs(l.from, l.to); steps.push({ l, secs: w }); t += w; walk += w; continue; }
    if (l.t === 'hail') { steps.push({ l, secs: l.h.secs }); t += l.h.secs; continue; }
    if (l.t === 'bus' && base != null) {
      const spare = sawRide ? changeSecs(now + t) : 0; sawRide = true;
      const ready = now + t; let dep = null, arr = null, est = false;
      if (l.dep) { const d = toSecs(l.dep); if (d >= ready - 60) { dep = d; arr = l.arr ? toSecs(l.arr) : d + rideSecs(l); } }
      const tt = dep == null ? timetabled(l, ready + spare) : null;
      if (tt && tt.dep - ready <= MAX_BUS_WAIT) { dep = tt.dep; arr = tt.arr; }
      if (dep == null) { dep = ready + EST_WAIT; arr = dep + rideSecs(l); est = true; }
      if (dep - ready > MAX_BUS_WAIT) noBus = true; // it runs, but hours later
      steps.push({ l, dep, arr, est });
      first ??= { l, leaveAt: dep - t };
      t = arr - now;
    } else if (l.t === 'bus') {
      const b = catchBus(l, t);
      // no live bus on a connecting leg is only an estimate; on the first one it means there's nothing to board
      if (!b) {
        const missed = missedBus(l, t), tt = sawRide ? timetabled(l, now + t + changeSecs(now + t), missed?.at) : null, dep = tt?.dep ?? now + t + NO_BUS_WAIT, arr = tt?.arr ?? dep + rideSecs(l);
        steps.push({ l, dep: sawRide ? dep : null, arr: sawRide ? arr : null, est: true, tt: !!tt, missed });
        if (!sawRide || dep - now - t > MAX_BUS_WAIT) noBus = true;
        sawRide = true; t = arr - now; continue;
      }
      sawRide = true; live = true; steps.push({ l, bus: b, dep: now + b.eb, arr: now + b.arr, est: false });
      first ??= { l, bus: b, leaveIn: Math.max(0, b.eb - t), leaveAt: now + b.eb - t };
      t = b.arr;
    } else {
      metroUsed = true;
      const ready = now + t + STATION_ENTRY, sc = E.scheduleMetro(l.from, l.to, ready);
      // after the last train the next one is tomorrow morning: that counts as no metro tonight
      if (!sc || sc.legs[0].dep - ready > MAX_METRO_WAIT) { steps.push({ l, none: true }); noBus = true; sawRide = true; t += 1800; continue; }
      sawRide = true;
      const at = sc.legs[0].dep - STATION_ENTRY;
      first ??= { l, leaveIn: Math.max(0, at - now - t), leaveAt: at - t };
      steps.push({ l, sched: sc }); t = sc.arrive - now;
    }
  }
  return { arrive: now + t, secs: t, walk, noBus, live, metroUsed, steps, first, leaveAt: first?.leaveAt ?? now };
}
// "arrive by": start early, then push the departure as late as it can go and still arrive on time
function scoreFor(legs) {
  const w = state.when;
  if (w.mode === 'now') return scoreLegs(legs);
  if (w.mode === 'at') return scoreLegs(legs, toSecs(w.ms));
  const by = toSecs(w.ms);
  let base = by - roughSecs(legs) - 900, s = scoreLegs(legs, base), best = s.arrive <= by ? s : null;
  for (let k = 0; k < 5; k++) {
    const slack = by - s.arrive;
    if (slack >= 0 && slack < 120) break;
    base += slack - 60; s = scoreLegs(legs, base);
    if (s.arrive <= by && (!best || s.leaveAt > best.leaveAt)) best = s;
  }
  const r = best || s; r.late = r.arrive > by; return r;
}
function fareOf(o) {
  if (o.fare != null) return o.fare;
  let sum = 0;
  for (const l of o.legs) {
    const f = l.t === 'bus' ? l.fare : l.t === 'metro' ? E.metroFare(l.from, l.to) : l.t === 'hail' ? l.h.fare : 0;
    if (f == null) return null;
    sum += f;
  }
  return sum;
}
// when the bus an option counted on passes before you could get there, the option stays a while, marked as just missed
function trackMissed(o) {
  const s = o.eff, was = o.caught;
  o.caught = !s.noBus && s.first?.bus ? { key: s.first.bus.key, vNo: s.first.bus.vNo, routeId: s.first.bus.routeId, stop: s.first.l.board } : null;
  if (o.caught || !s.noBus || planned()) { o.missed = null; return; }
  if (!o.missed && was && typeof E.etaOf(was.stop.id, was.routeId, was.key) === 'number') o.missed = { at: Date.now(), vNo: was.vNo, stop: was.stop.name };
  if (o.missed && Date.now() - o.missed.at > MISSED_MS) o.missed = null;
}
function score() {
  if (Date.now() - scoredAt < 900) return;
  scoredAt = Date.now(); pass = new Map();
  for (const o of [...opts, ...hailOpts]) { o.eff = scoreFor(o.legs); o.total = fareOf(o); trackMissed(o); }
}
function rank(o) {
  if (o.partial) return 2e7 + o.remainingM;
  const s = o.eff, idle = s.noBus || s.late ? 1e7 : 0;
  if (state.when.mode === 'by' && state.sort === 'fast') return idle - s.leaveAt - (s.metroUsed ? 180 : 0); // latest you can leave
  if (state.sort === 'walk') return idle + s.walk * 10 + s.secs / 100;
  if (state.sort === 'cheap') return idle + (o.total ?? 500) * 1000 + s.secs / 100;
  return idle + s.secs - (s.metroUsed ? 180 : 0); // metro wins near-ties: it's more comfortable
}

// ---- geometry: road shapes and footpaths, loaded for the options someone looks at ----
const shapes = new Map(), paths = new Map();
function decodePoly(s) {
  const out = []; let i = 0, lat = 0, lon = 0;
  while (i < s.length) for (const k of [0, 1]) {
    let sh = 0, r = 0, b;
    do { b = s.charCodeAt(i++) - 63; r |= (b & 31) << sh; sh += 5; } while (b >= 32);
    const d = r & 1 ? ~(r >> 1) : r >> 1;
    if (k) { lon += d; out.push([lat / 1e5, lon / 1e5]); } else lat += d;
  }
  return out;
}
function lazy(map, key, load) {
  if (!map.has(key)) { map.set(key, null); load().then(v => { map.set(key, v); if (v) changed(); }, () => map.set(key, [])); }
  return map.get(key);
}
function cut(shape, a, b) { // the part of a road shape between two stops, in travel order
  const at = (p, from) => { let best = -1, d = Infinity; for (let i = from; i < shape.length; i++) { const x = (shape[i][0] - p.lat) ** 2 + ((shape[i][1] - p.lon) * .975) ** 2; if (x < d) { d = x; best = i; } } return best; };
  const i = at(a, 0), j = at(b, i);
  return j > i ? [[a.lat, a.lon], ...shape.slice(i, j + 1), [b.lat, b.lon]] : null;
}
function busPoints(l, fetchIt) {
  const key = busKey(l);
  const road = fetchIt && l.ids?.length ? lazy(shapes, key, async () => cut((await E.route(l.routeId)).shape || [], l.board, l.alight) || []) : shapes.get(key);
  if (road?.length) return road;
  const sl = lists.get(l.routeId), a = sl?.idx.get(l.board.id), b = sl?.idx.get(l.alight.id);
  return a != null && b > a ? sl.stops.slice(a, b + 1).map(s => [s.lat, s.lon]) : [[l.board.lat, l.board.lon], [l.alight.lat, l.alight.lon]];
}
function walkPoints(a, b, fetchIt) {
  const key = [a.lat, a.lon, b.lat, b.lon].map(x => x.toFixed(4)).join();
  const p = fetchIt && E.dist(a, b) > 30 ? lazy(paths, key, async () => { const r = await getJ(`/api/walk?flat=${a.lat}&flon=${a.lon}&tlat=${b.lat}&tlon=${b.lon}`); return r.polyline ? decodePoly(r.polyline) : []; }) : paths.get(key);
  return p?.length > 1 ? p : null;
}

// ---- view models ----
function view(o, detail) {
  const s = o.eff, now = E.istNow(), segs = [], walks = [];
  let at = o.legs[0]?.from || state.from;
  const walkTo = (to, l) => {
    const p = walkPoints(at, to, detail);
    if (l?.t === 'hail') return walks.push({ from: at, to, secs: l.h.secs, hail: l.h });
    walks.push({ from: at, to, secs: l ? E.walkSecs(l.from, l.to) : E.walkSecs(at, to), ...(p && { points: p }) });
  };
  let walkL = null;
  for (const st of s.steps) {
    const l = st.l;
    if (l.t === 'walk' || l.t === 'hail') { walkL = l; continue; }
    if (l.t === 'bus') {
      walkTo(l.board, walkL);
      const sl = lists.get(l.routeId), a = sl?.idx.get(l.board.id), b = sl?.idx.get(l.alight.id), no = E.routeNo(l.name);
      segs.push({ t: 'bus', no, name: l.name, tag: E.tagOf(no, l.tags), to: sl?.stops.at(-1)?.name || l.to || '', routeId: st.bus?.routeId || l.routeId, board: l.board, alight: l.alight,
        dep: st.dep ?? null, arr: st.arr ?? null, live: st.bus?.bus || null, key: st.bus?.key || null, vNo: st.bus?.vNo || '', missed: st.missed || null, tt: !!st.tt, ids: l.ids, points: busPoints(l, detail), stops: a != null && b > a ? b - a : l.stops ?? null, est: st.est });
      at = l.alight;
    } else if (st.sched) {
      st.sched.legs.forEach((m, k) => {
        const a = stationOf(m.from.id), b = stationOf(m.to.id);
        walkTo(a, k ? null : walkL);
        if (k) walks.at(-1).secs = METRO_TRANSFER;
        segs.push({ t: 'metro', line: m.line, from: a, to: b, towards: m.towards, stops: m.stops, dep: m.dep, arr: m.arr, points: m.shape, est: false });
        at = b;
      });
    } else {
      const a = stationOf(l.from), b = stationOf(l.to);
      walkTo(a, walkL);
      segs.push({ t: 'metro', line: a.lines[0], from: a, to: b, towards: '', stops: null, dep: null, arr: null, points: [[a.lat, a.lon], [b.lat, b.lon]], est: true, none: true });
      at = b;
    }
    walkL = null;
  }
  if (o.partial) walks.push(null); else walkTo(state.to, walkL);
  const ok = !s.noBus;
  return { key: o.key, kind: o.kind, arrive: ok ? s.arrive : null, leaveIn: !ok ? null : planned() ? s.leaveAt - now : s.first?.leaveIn ?? 0, leaveAt: ok ? s.leaveAt : null,
    secs: ok ? (planned() ? s.arrive - s.leaveAt : s.secs) : null, walk: s.walk, fare: o.total, about: o.fare == null && o.legs.some(l => l.t === 'hail' || l.about), hail: !!o.hail, noBus: s.noBus, settled: settled(), missed: o.missed || null, late: !!s.late, scheduled: planned() || !s.live,
    partial: !!o.partial, remainingM: o.remainingM ?? null, segs, walks };
}
function visible() {
  score();
  const byBike = bestHail(opts), list = byBike ? [...opts, byBike] : opts;
  hailShown = byBike?.key ?? null;
  const s = E.saved, max = (s.walkMax || 15) * 60 + 30, hidden = { transfer: 0, walk: 0, metro: 0 }, out = [];
  let partial = 0;
  // two buses although they are switched off, when nothing simpler can be caught
  const able = o => !o.partial && !o.hail && !o.eff.noBus && (s.metro || !o.legs.some(l => l.t === 'metro')) && (o.legs[0].t !== 'walk' || E.walkSecs(o.legs[0].from, o.legs[0].to) <= max);
  const two = planner.twoOnly = !s.twoBus && settled() && !opts.some(o => o.kind !== 'transfer' && able(o)) && opts.some(o => o.kind === 'transfer' && able(o));
  for (const o of [...list].sort((a, b) => rank(a) - rank(b))) {
    if (o.partial) { if (partial < MAX_PARTIAL) { partial++; out.push(o); } continue; }
    if (!s.metro && o.kind !== 'bus' && o.legs.some(l => l.t === 'metro')) { hidden.metro++; continue; }
    if (o.hail) { out.push(o); continue; } // listed whatever it rides
    if (!s.twoBus && !two && o.kind === 'transfer') { hidden.transfer++; continue; }
    if (E.walkSecs(o.legs[0].from, o.legs[0].to) > max) { hidden.walk++; continue; }
    // getting off early for the metro is only worth a place when it beats staying on
    if (o.parent && (o.eff.noBus || (!o.parent.eff.noBus && rank(o) >= rank(o.parent)))) continue;
    out.push(o);
  }
  planner.hidden = hidden;
  return out;
}

// ---- planning ----
const where = at => `flat=${state.from.lat}&flon=${state.from.lon}&tlat=${state.to.lat}&tlon=${state.to.lon}${at ? `&at=${Math.round(at)}` : ''}`;
const planAt = () => { const w = state.when; return w.mode === 'at' ? w.ms : w.mode === 'by' ? Math.max(Date.now(), w.ms - Math.max(75, 45 + E.dist(state.from, state.to) / 250) * 60e3) : null; };
// Buses not matched to live ones in time are asked for again, and the same trips come back with them.
async function askOwn(at, dSt, tries = 0) {
  const me = seq, { from, to } = state, r = await getJ(`/api/own?${where(at)}`);
  if (me !== seq) return null;
  for (const [id, stops] of Object.entries(r.stops || {})) setStops(id, stops);
  const had = new Map(opts.map(o => [o.key, o]));
  const all = prune(dedupe(buildOwn(r, dSt, from, to)));
  if (!all.length && !r.partial.length) return [];
  opts = all; opts.push(...forks(dSt[0], from, to), ...r.partial.map(j => ownOption(j, from, to)).filter(Boolean));
  for (const o of opts) { const h = had.get(o.key); if (h) { o.caught = h.caught; o.missed = h.missed; } }
  clearTimeout(laterT);
  if (r.pending && tries < LATER_TRIES) laterT = setTimeout(() => { if (me === seq) askOwn(at, dSt, tries + 1).then(l => { if (!l?.length) return; loadTimes(opts); if (!planned()) connect(true); changed(); }, () => {}); }, LATER_MS);
  return opts;
}
function connect(more = false) {
  const want = new Set();
  scoredAt = 0; score();
  for (const o of [...hailOpts, ...[...opts].sort((a, b) => rank(a) - rank(b)).slice(0, MAX_LIVE)])
    for (const l of o.legs) if (l.t === 'bus') for (const id of l.ids) want.add('routes:' + id).add(`etas:${l.board.id}:${id}`).add(`etas:${l.alight.id}:${id}`);
  wanted = want;
  if (more && since) return E.want('trip', want); // the buses already heard still count
  heard = 0; since = Date.now();
  if (!want.size) heard = Date.now() - SETTLE_MS - 1;
  E.want('trip', want);
}

export const planner = {
  state,
  hidden: { transfer: 0, walk: 0, metro: 0 },
  twoOnly: false, // see visible()
  whole: () => whole && hailKind() === whole.kind ? whole : null, // by bike or auto from door to door

  async plan() {
    const { from, to, when } = state, me = ++seq;
    E.want('trip', new Set()); wanted = null;
    clearTimeout(laterT); opts = []; hailOpts = []; hailAt = 0; whole = hailShown = null; lists = new Map(); heard = since = 0; scoredAt = 0;
    if (!from || !to) { state.status = 'idle'; return changed(); }
    Object.assign(state, { status: 'loading', error: null, night: false }); changed();
    try {
      if (!E.has('plan')) throw new Error('Trip planning is only available in Bengaluru');
      const hasMetro = E.has('metro') && await Promise.resolve(E.loadMetro()).then(() => true, () => false);
      const at = planAt(), q = where(at), dSt = hasMetro ? near(to, 1500, 2) : [];
      loadHail();
      if (E.saved.planner !== 'chalo') {
        const found = await askOwn(at, dSt).catch(() => []); // then Chalo's planner gets a try
        if (me !== seq) return;
        if (found?.length) {
          const h = (E.istNow() / 3600 + 24) % 24;
          Object.assign(state, { status: 'ok', night: !planned() && (h >= 23 || h < 4) });
          loadTimes([...opts, ...hailOpts]);
          if (!planned()) connect();
          return changed();
        }
      }
      const cand = dSt.length ? boardingStations(from, dSt[0]) : [];
      const [p, direct, tometro] = await Promise.all([
        getJ(`/api/plan?${q}`).catch(error => ({ journeys: [], stops: {}, error })),
        getJ(`/api/direct?${q}`).catch(() => []),
        cand.length ? getJ(`/api/tometro?flat=${from.lat}&flon=${from.lon}&st=${cand.map(s => `${s.lat},${s.lon},${s.id}`).join(';')}`).catch(() => []) : [],
      ]);
      if (me !== seq) return;
      if (p.error && !direct.length && !tometro.length && !dSt.length) throw p.error;
      state.night = !!p.night;
      for (const [id, stops] of Object.entries(p.stops || {})) setStops(id, stops);
      const all = build(p.journeys || [], direct, tometro, dSt, from, to, hasMetro);
      // stop lists for buses the planner didn't cover, and every route ID of the same number for each ride
      const bus = all.flatMap(o => o.legs.filter(l => l.t === 'bus'));
      const missing = [...new Set(bus.filter(l => !lists.has(l.routeId)).map(l => l.routeId))].slice(0, 24);
      const pairs = [...new Set([...all].sort((a, b) => roughSecs(a.legs) - roughSecs(b.legs)).flatMap(o => o.legs.filter(l => l.t === 'bus').map(l => `${l.board.id}>${l.alight.id}`)))].slice(0, 30);
      const [g] = await Promise.all([
        pairs.length ? getJ(`/api/group?p=${pairs.join(',')}`).catch(() => ({})) : {},
        ...missing.map(async id => setStops(id, (await getJ(`/api/route?id=${encodeURIComponent(id)}`).catch(() => null))?.stops || [])),
      ]);
      if (me !== seq) return;
      groups = g;
      for (const l of bus) groupLeg(l);
      opts = prune(dedupe(all));
      opts.push(...forks(dSt[0], from, to));
      for (const pj of p.partial || []) { // trips that only get you closer
        const rides = pj.legs.filter(l => l.mode !== 'walk');
        if (!rides.length || rides.some(l => l.mode !== 'bus')) continue;
        const legs = []; let here = from;
        for (const l of rides) { legs.push(walkLeg(here, l.board), groupLeg(busLeg(l))); here = l.alight; }
        opts.push({ key: 'R:' + pj.key, kind: rides.length > 1 ? 'transfer' : 'bus', legs, fare: pj.fare, partial: true, remainingM: pj.remainingM });
      }
      state.status = 'ok';
      scoredAt = 0; // a redraw while loading may have just scored an empty list
      score();
      loadTimes(opts);
      if (!planned()) connect();
    } catch (e) {
      if (me !== seq) return;
      Object.assign(state, { status: 'error', error: e.message || String(e) });
    }
    changed();
  },

  // from, to, when, sort. Anything but the sort order needs a new plan.
  set(patch) {
    const again = ['from', 'to', 'when'].some(k => k in patch && patch[k] !== state[k]);
    Object.assign(state, patch);
    if (again) return planner.plan();
    changed();
  },

  // the first few get their road shapes and footpaths loaded; the rest show stop to stop until opened
  options() { return visible().map((o, i) => view(o, i < 1)); },
  get(key) { score(); const o = [...opts, ...hailOpts].find(x => x.key === key); return o ? view(o, true) : null; },
  hailChanged() { hailAt = 0; hailOpts = []; whole = null; loadHail(); changed(); },
  stop() { E.want('trip', new Set()); },
  resume() { if (wanted && !planned()) E.want('trip', wanted); },
};

E.on('live', () => { if (!wanted) return; if (!heard && Date.now() - since > 300) heard = Date.now(); changed(); });
// the waiting label and the metro countdowns also move when no bus reports
setInterval(() => {
  if (state.status !== 'ok') return;
  changed();
  if (wanted && !document.hidden) { score(); loadHail(hailOpts.length > 0 && !bestHail(opts)); }
}, 5000);
