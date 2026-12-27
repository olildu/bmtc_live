// The data behind the app's screens: live buses, location, routes, places, tracked buses, metro, timetables, signals.
// No DOM here. Positions are {lat, lon}, line points [lat, lon], times in seconds unless a name says otherwise.
// The rules for what counts as live follow the iPhone app (mobile/lib/domain/logic).

const T = () => Date.now();
const read = (k, d) => { try { return JSON.parse(localStorage.getItem(k)) ?? d; } catch { return d; } };
const write = (k, v) => { try { localStorage.setItem(k, JSON.stringify(v)); } catch {} };

// --- events ---
const handlers = new Map();
export function on(event, fn) {
  if (!handlers.has(event)) handlers.set(event, new Set());
  handlers.get(event).add(fn);
  return () => handlers.get(event).delete(fn);
}
export function emit(event, data) {
  for (const fn of [...(handlers.get(event) || [])]) try { fn(data); } catch (e) { console.error(e); }
}
let liveT = null;
const liveSoon = () => { liveT ??= setTimeout(() => { liveT = null; emit('live'); }, 500); };

// --- small helpers ---
const STALE_MS = 90e3, GONE_MS = 600e3;
/** Chalo keeps serving vehicles that stopped reporting, some for weeks, so every reading carries its age. */
export const fresh = ts => { const a = T() - ts; return a > GONE_MS ? 'gone' : a > STALE_MS ? 'stale' : 'live'; };
export function dist(a, b) {
  const k = 111320, dx = (b.lon - a.lon) * k * Math.cos(a.lat * Math.PI / 180), dy = (b.lat - a.lat) * k;
  return Math.hypot(dx, dy);
}
export const walkSecs = (a, b) => Math.round(dist(a, b) * 1.3 / 80 * 60);
export const minsOf = secs => secs < 90 ? 1 : Math.round(secs / 60);
export const routeNo = name => String(name || '').trim().split(' ')[0];
const mod = (a, n) => ((a % n) + n) % n;
const istOf = ms => new Date(ms + 5.5 * 3600e3); // read it with the getUTC… methods
const midnight = (ms = T()) => ms - mod(ms + 5.5 * 3600e3, 86400e3);
export const istNow = () => (T() - midnight()) / 1000;
/** HH:MM in India, from seconds since IST midnight (may pass 86400) or a Date in milliseconds. */
export function hhmm(x) {
  const m = Math.floor(mod(x > 1e9 ? (x - midnight(x)) / 1000 : x, 86400) / 60);
  return `${String(Math.floor(m / 60)).padStart(2, '0')}:${String(m % 60).padStart(2, '0')}`;
}
/** The feed tags metro feeders as ordinary buses, so the route number decides first. */
export function tagOf(no, tags = []) {
  const n = routeNo(no).toUpperCase(), t = (tags || []).join(' ').toLowerCase();
  if (n.startsWith('KIA')) return 'airport';
  if (n.startsWith('V-')) return 'ac';
  if (n.startsWith('MF-')) return 'feeder';
  if (t.includes('vayu vajra')) return 'airport';
  if (t.includes('vajra')) return 'ac';
  return 'ordinary';
}
async function getJ(url) {
  const r = await fetch(url), j = await r.json().catch(() => null);
  if (!r.ok || !j || j.error) throw new Error(j?.error || `The server answered ${r.status}`);
  return j;
}
const enc = encodeURIComponent;

// --- city ---
let cityNow = (() => {
  try { return location.hash.includes('city=jaipur') || localStorage.getItem('bmtc.city') === 'jaipur' ? 'jaipur' : 'bengaluru'; } catch { return 'bengaluru'; }
})();
export const city = {
  get: () => cityNow,
  set(c) {
    if (c === cityNow || (c !== 'jaipur' && c !== 'bengaluru')) return;
    cityNow = c;
    try { localStorage.setItem('bmtc.city', c); } catch {}
    jaipurTick();
    emit('city', c);
  },
  center: () => cityNow === 'jaipur' ? { lat: 26.9036, lon: 75.8142 } : { lat: 12.9716, lon: 77.5946 },
};
const inJaipur = () => cityNow === 'jaipur';
/** 'plan', 'timetable', 'metro', 'signals' and 'track' only exist for Bengaluru. */
export const has = () => !inJaipur();

// --- live store: one Chalo socket (Socket.IO v2) for everything ---
// Subscribe payloads must be JSON strings. The snapshot's payloads are strings and later ones objects; null means the
// vehicle left the feed. A ref's snapshot comes once per subscription, so what it said is kept while it is wanted.
const LINGER_MS = 8e3;
const owners = new Map(), subs = new Map(); // owner -> refs; ref -> when to drop it (0 = wanted)
const busData = new Map(), etaData = new Map(); // routeId -> Map(key -> Bus); 'stop|route' -> Map(key -> {sec, ts})
let sock = null, sweepT = null;
export const live = { connected: false, lastMessage: 0, refs: () => [...subs.keys()] };

const send = (event, ref) => { if (sock?.connected) sock.emit(event, JSON.stringify({ ref })); };

export function want(owner, refs) {
  if (refs?.size) owners.set(owner, new Set(refs)); else owners.delete(owner);
  const all = new Set();
  for (const s of owners.values()) for (const r of s) all.add(r);
  for (const ref of all) {
    const known = subs.has(ref);
    subs.set(ref, 0);
    if (!known) send('subscribe', ref);
  }
  for (const [ref, until] of subs) if (!all.has(ref) && !until) subs.set(ref, T() + LINGER_MS);
  if (all.size && !sock) connect();
  sweep();
}
function sweep() {
  clearTimeout(sweepT); sweepT = null;
  let next = Infinity;
  for (const [ref, until] of subs) {
    if (!until) continue;
    if (until > T()) { next = Math.min(next, until); continue; }
    subs.delete(ref); send('unsubscribe', ref);
    const p = ref.split(':');
    if (p[0] === 'routes') busData.delete(p[1]); else etaData.delete(p[1] + '|' + p[2]);
  }
  if (next < Infinity) sweepT = setTimeout(sweep, next - T() + 20);
  if (!subs.size && sock) { const s = sock; sock = null; s.close(); setConn(false); }
}
function setConn(v) { if (live.connected !== v) { live.connected = v; emit('conn', v); } }
function connect() {
  if (!globalThis.io) return;
  const s = sock = globalThis.io('https://crtslb.chalo.com', {
    path: '/products/live/partitions/0', transports: ['websocket'], forceNew: true, reconnectionDelayMax: 30000,
    query: { city: 'bengaluru', userId: 'bmtc-web', language: 'en' },
  });
  s.on('connect', () => { if (s !== sock) return; setConn(true); for (const ref of subs.keys()) send('subscribe', ref); });
  s.on('disconnect', reason => {
    if (s !== sock) return;
    setConn(false);
    if (reason === 'io server disconnect') setTimeout(() => { if (s === sock) s.connect(); }, 1000); // not retried by itself
  });
  s.on('message', raw => { if (s === sock) onMessage(raw); });
}
const parse = v => { if (typeof v !== 'string') return v; try { return JSON.parse(v); } catch { return undefined; } };
function onMessage(raw) {
  const m = parse(raw);
  if (!m?.ref || !m.res || !subs.has(m.ref)) return;
  const [kind, a, b] = m.ref.split(':'), store = kind === 'routes' ? busData : etaData, id = kind === 'routes' ? a : a + '|' + b;
  if (!store.has(id)) store.set(id, new Map());
  const map = store.get(id);
  for (const [key, val] of Object.entries(m.res)) {
    const d = parse(val);
    if (d === undefined) continue;
    if (d === null) { map.delete(key); continue; }
    const ts = typeof d.tS === 'number' ? d.tS : T();
    if (kind === 'routes') {
      if (d._latitude == null || d._longitude == null) continue;
      map.set(key, { key, routeId: a, vNo: String(d.vNo ?? ''), lat: +d._latitude, lon: +d._longitude, bearing: d.bearing ?? null, halted: d._isHalted === true, nextStop: d.sId ?? null, ts });
    } else if (typeof d.eta === 'number') map.set(key, { sec: Math.trunc(d.eta), ts });
  }
  live.lastMessage = T();
  liveSoon();
}
// phones drop the socket while the page is asleep
addEventListener('online', () => sock && !sock.connected && sock.connect());
document.addEventListener('visibilitychange', () => {
  if (document.hidden) return;
  if (sock && !sock.connected) sock.connect();
  jaipurTick();
});

/** A vehicle can be frozen on one ID of a route and reporting on another: the newest wins. key -> Bus */
export function busesOf(ids) {
  if (inJaipur()) return jaipurBusesOf(ids);
  const out = new Map();
  for (const id of ids) for (const [k, b] of busData.get(id) || []) if (!(out.get(k)?.ts >= b.ts)) out.set(k, b);
  return out;
}
// Chalo works out the ETA when the bus reports, so a reading a minute old is a minute too long. -1 stays -1.
const etaAt = e => e.sec < 0 ? -1 : Math.max(0, e.sec - Math.max(0, Math.floor((T() - e.ts) / 1000)));
/** Seconds to the stop now, -1 if it has passed, null when there is no reading or it is no longer live. */
export function etaOf(stopId, routeId, key) {
  const e = etaData.get(stopId + '|' + routeId)?.get(key);
  return !e || fresh(e.ts) !== 'live' ? null : etaAt(e);
}
function newestEtas(stopId, ids) {
  const out = new Map();
  for (const id of ids) for (const [k, e] of etaData.get(stopId + '|' + id) || []) if (!(out.get(k)?.e.ts >= e.ts)) out.set(k, { routeId: id, e });
  return out;
}
/** Buses still reporting and still coming to the stop, soonest first. */
export function arrivalsAt(stopId, ids) {
  if (inJaipur()) watchStop(stopId);
  const buses = busesOf(ids), out = [];
  for (const [key, { routeId, e }] of newestEtas(stopId, ids)) {
    const bus = buses.get(key) || null;
    if (e.sec >= 0 && fresh(e.ts) === 'live' && (!bus || fresh(bus.ts) === 'live')) out.push({ eta: etaAt(e), key, routeId, bus });
  }
  return out.sort((a, b) => a.eta - b.eta);
}
/** Buses of any of the route's IDs whose next stop is on it: [{bus, stale, next}], next = index of its next stop. */
export function busesOnRoute(route, ids = [route.id]) {
  const out = [];
  for (const bus of busesOf(ids).values()) {
    const f = fresh(bus.ts), next = inJaipur() ? nearestIndex(route.stops, bus) : route.idx.get(bus.nextStop);
    if (f !== 'gone' && next != null && next >= 0) out.push({ bus, stale: f === 'stale', next });
  }
  return out.sort((a, b) => a.next - b.next);
}
/**
 * Buses standing at the route's first stop that have not started: [{bus, quiet}]. Chalo keeps a parked bus under the
 * trip it finished, in the other direction ([back], from backOf), until it leaves. When it leaves is not known.
 * The same rule as waitingAtStart in mobile/lib/domain/logic/route_logic.dart, which explains each step.
 */
export function waitingAtStart(route, ids, back) {
  const first = route.stops[0], out = new Map(), started = new Map(), end = back?.stops.length - 3;
  if (!first || !back) return [];
  for (const b of busesOf(ids).values()) started.set(b.vNo, Math.max(started.get(b.vNo) || 0, b.ts));
  for (const b of busesOf(back.ids.filter(id => !ids.includes(id))).values()) {
    if (!b.vNo || fresh(b.ts) === 'gone' || dist(b, first) > WAITING_M) continue;
    if (b.nextStop != null && !(back.idx.get(b.nextStop) >= end)) continue;
    if (started.get(b.vNo) > b.ts - HANDOVER_MS || out.get(b.vNo)?.bus.ts > b.ts) continue;
    out.set(b.vNo, { bus: b, quiet: fresh(b.ts) === 'stale' });
  }
  return [...out.values()].sort((a, b) => a.quiet - b.quiet || b.bus.ts - a.bus.ts);
}
const WAITING_M = 300, HANDOVER_MS = 120e3;
function nearestIndex(stops, p) {
  let best = -1, m = Infinity;
  stops.forEach((s, i) => { const d = dist(s, p); if (d < m) { m = d; best = i; } });
  return best;
}

// --- location ---
export const me = { pos: null, denied: false, failed: false, acc: null };
let watchId = null;
export function startLocation() {
  if (!navigator.geolocation) { me.denied = true; emit('loc'); return; }
  if (watchId != null) navigator.geolocation.clearWatch(watchId);
  me.denied = me.failed = false;
  watchId = navigator.geolocation.watchPosition(p => {
    Object.assign(me, { pos: { lat: p.coords.latitude, lon: p.coords.longitude }, acc: p.coords.accuracy, denied: false, failed: false });
    emit('loc');
  }, e => {
    if (e.code === 1) { me.denied = true; navigator.geolocation.clearWatch(watchId); watchId = null; } else me.failed = !me.pos;
    emit('loc');
  }, { enableHighAccuracy: true, timeout: 15000, maximumAge: 5000 });
}

// --- saved on this device ---
const SAVED = { home: null, work: null, recents: [], routes: [], alertMins: 5, walkMax: 15, metro: true, twoBus: false, signals: true, sort: 'fast', onboarded: false, planner: 'own', hail: 'bike' };
export const saved = (() => {
  const s = read('bmtc.app', null);
  return { ...SAVED, ...(s && typeof s === 'object' ? s : fromOldSite()) };
})();
function fromOldSite() {
  const o = read('bmtc.saved', null);
  if (!o || typeof o !== 'object') return {};
  const ok = p => p && isFinite(p.lat) && isFinite(p.lon), place = p => ({ name: p.name || p.label || 'Saved place', detail: p.detail || '', lat: +p.lat, lon: +p.lon });
  const places = (Array.isArray(o.places) ? o.places : []).filter(ok).map(place), named = n => places.find(p => p.name.trim().toLowerCase() === n) || null;
  const home = named('home'), work = named('work');
  const last = ok(o.last?.to) ? [place(o.last.to)] : [];
  const recents = [...last, ...places.filter(p => p !== home && p !== work)].filter((p, i, a) => a.findIndex(q => q.name === p.name) === i);
  const p = o.prefs || {};
  const out = {
    home, work, recents: recents.slice(0, 8), routes: [...new Set((Array.isArray(o.routes) ? o.routes : []).map(r => routeNo(r.name)).filter(Boolean))],
    alertMins: [2, 5, 10].includes(o.alertMins) ? o.alertMins : 5, metro: p.metro !== false, twoBus: !!p.twoBus, sort: { walk: 'walk', cheap: 'cheap' }[p.priority] || 'fast',
  };
  write('bmtc.app', { ...SAVED, ...out });
  return out;
}
export function save(patch) { Object.assign(saved, patch); write('bmtc.app', saved); emit('saved', patch); }

// --- nearby ---
let nearCache = [];
/** One row per route number, headsign and boarding stop, whichever IDs run it. Empty in Jaipur: see jaipurBuses. */
export async function nearby(at, r = null) {
  if (inJaipur()) return [];
  nearCache = nearCache.filter(c => T() - c.t < 300e3);
  const hit = nearCache.find(c => c.r === r && dist(c.at, at) < (r ? 5 : 100));
  if (hit) return hit.groups;
  const list = await getJ(`/api/nearby?lat=${at.lat}&lon=${at.lon}${r ? `&r=${r}` : ''}`), by = new Map();
  for (const x of list) {
    if (!x.stop) continue;
    const no = routeNo(x.name), k = `${no}|${x.towards}|${x.stop.id}`;
    const g = by.get(k) || by.set(k, { key: k, no, to: x.towards || '', tags: [], tag: '', stop: { id: x.stop.id, name: x.stop.name, lat: +x.stop.lat, lon: +x.stop.lon }, ids: [] }).get(k);
    g.tags = [...new Set([...g.tags, ...(x.tags || [])])];
    if (!g.ids.includes(x.routeId)) g.ids.push(x.routeId);
  }
  const groups = [...by.values()];
  for (const g of groups) g.tag = tagOf(g.no, g.tags);
  nearCache = [{ at: { ...at }, r, t: T(), groups }, ...nearCache].slice(0, 8);
  return groups;
}
/** The live refs a set of groups needs. */
export const refsFor = groups => new Set(groups.flatMap(g => g.ids.flatMap(id => ['routes:' + id, `etas:${g.stop.id}:${id}`])));
/** Rows with a live bus first, by the bus each shows: the first you can catch, else the first. The rest by walk. */
export function rowsFor(groups, at) {
  const shown = r => (r.catchable || r.arrivals[0]).eta;
  return groups.map(g => {
    const walk = walkSecs(at, g.stop), arrivals = arrivalsAt(g.stop.id, g.ids);
    return { ...g, walk, arrivals, catchable: arrivals.find(a => a.eta >= walk) || null };
  }).sort((a, b) => !a.arrivals.length - !b.arrivals.length || (a.arrivals.length ? shown(a) - shown(b) : 0) || a.walk - b.walk);
}

// --- routes ---
function decodePoly(s) {
  const out = []; let i = 0, lat = 0, lon = 0;
  while (i < s.length) {
    for (const k of [0, 1]) {
      let sh = 0, r = 0, b;
      do { b = s.charCodeAt(i++) - 63; r |= (b & 31) << sh; sh += 5; } while (b >= 32 && i < s.length);
      const d = r & 1 ? ~(r >> 1) : r >> 1;
      if (k) lon += d; else lat += d;
    }
    out.push([lat / 1e5, lon / 1e5]);
  }
  return out;
}
/** Caches the promise per key and forgets failures. */
function memo(fn) {
  const m = new Map();
  return (key, ...rest) => { if (!m.has(key)) m.set(key, fn(key, ...rest).catch(e => { m.delete(key); throw e; })); return m.get(key); };
}
const blrRoute = memo(async id => {
  const j = await getJ(`/api/route?id=${enc(id)}`);
  const stops = (j.stops || []).map(s => ({ id: s.id, name: s.name, lat: +s.lat, lon: +s.lon }));
  const shape = j.polyline ? decodePoly(j.polyline) : stops.map(s => [s.lat, s.lon]);
  return { id, name: j.name, no: routeNo(j.name), from: j.from, to: j.to, tags: j.tags || [], tag: tagOf(j.name, j.tags), stops, idx: new Map(stops.map((s, i) => [s.id, i])), shape };
});
export const route = id => inJaipur() ? jaipurRoute(id) : blrRoute(id);
const blrIds = memo(async (id, r) => {
  const n = r.stops.length; if (n < 2) return [id];
  const at = f => r.stops[Math.round(f * (n - 1))].id;
  const pairs = [[0, .5], [.5, 1], [.25, .75]].map(([a, b]) => [at(a), at(b)]).filter(([a, b]) => a !== b).map(p => p.join('>'));
  const g = await getJ(`/api/group?p=${[...new Set(pairs)].map(enc).join(',')}`);
  return [...new Set([id, ...Object.values(g).flatMap(l => l || []).filter(x => routeNo(x.name) === r.no).map(x => x.routeId)])];
});
/** Every ID of this route number in this direction, its own first: Chalo puts live buses on any of them. */
export const routeIds = r => inJaipur() ? Promise.resolve([r.id]) : blrIds(r.id, r).catch(() => [r.id]);
export async function searchRoutes(q) {
  q = q.trim(); if (!q) return [];
  if (inJaipur()) {
    const l = q.toLowerCase();
    return (await jaipurRoutes()).filter(r => r.name.toLowerCase().includes(l) || r.no.toLowerCase().includes(l))
      .sort((a, b) => (b.no.toLowerCase() === l) - (a.no.toLowerCase() === l)).slice(0, 20);
  }
  return (await getJ(`/api/route?q=${enc(q)}`)).map(r => ({ id: r.routeId, name: r.name, no: routeNo(r.name), from: r.from, to: r.to, tag: tagOf(r.name, r.tags) }));
}
export async function reverseOf(r) {
  const same = (await searchRoutes(r.no)).filter(s => s.no === r.no && s.id !== r.id);
  if (inJaipur()) return same[0] || null;
  return same.find(s => s.from === r.to && s.to === r.from) || same.find(s => s.from === r.to || s.to === r.from) || null;
}

/** The other direction with all its IDs, for the buses it leaves at this route's first stop. Null without one. */
export async function backOf(r) {
  if (inJaipur()) return null;
  const s = await reverseOf(r);
  if (s?.to !== r.from) return null;
  const b = await route(s.id);
  return { stops: b.stops, idx: b.idx, ids: await routeIds(b) };
}

// --- places ---
/** Photon (OpenStreetMap), around Bengaluru, with matching metro stations first. */
export async function places(q) {
  q = q.trim(); if (!q || inJaipur()) return [];
  const l = q.toLowerCase().replace(/\s*metro( station)?$/, ''), c = city.center();
  const st = l.length < 2 ? [] : (await loadMetro().then(() => stations(), () => [])).filter(s => s.name.toLowerCase().split(/[\s,(]+/).some((_, i, a) => a.slice(i).join(' ').startsWith(l)))
    .slice(0, 3).map(s => ({ name: s.name + ' metro', detail: s.lines.join(' and ') + ' Line', lat: s.lat, lon: s.lon }));
  let f;
  try { f = (await getJ(`https://photon.komoot.io/api/?q=${enc(q)}&lat=${c.lat}&lon=${c.lon}&bbox=77.3,12.7,77.95,13.25&limit=8`)).features || []; } catch (e) { if (st.length) return st; throw new Error('Place search is not answering'); }
  const out = [...st];
  for (const { properties: p, geometry: g } of f) {
    const name = p.name || p.street; if (!name || !g?.coordinates) continue;
    const detail = [...new Set([p.locality, p.district, p.city])].filter(x => x && x !== name).slice(0, 2).join(', ');
    const at = { name, detail, lat: g.coordinates[1], lon: g.coordinates[0] };
    if (!out.some(o => o.name === name && dist(o, at) < 300)) out.push(at);
  }
  return out;
}

// --- alerts ---
let audio = null;
const unlock = () => { try { audio ??= new (window.AudioContext || window.webkitAudioContext)(); if (audio.state === 'suspended') audio.resume(); } catch {} };
addEventListener('pointerdown', unlock, { passive: true }); addEventListener('keydown', unlock);
function alertUser(title, text) {
  emit('alert', { title, text });
  try { navigator.vibrate?.([250, 120, 250]); } catch {}
  try {
    unlock();
    const o = audio.createOscillator(), g = audio.createGain(), t = audio.currentTime;
    o.connect(g); g.connect(audio.destination); g.gain.value = .15;
    o.frequency.setValueAtTime(880, t); o.frequency.setValueAtTime(1175, t + .18); o.start(t); o.stop(t + .42);
  } catch {}
  try { if (window.Notification?.permission === 'granted') new Notification(title, { body: text, icon: '/app/icon-180.png' }); } catch {} // Android only allows this from a service worker
}

// --- tracked buses ---
const STREETS = ['vidhanaSoudha', 'lalbagh', 'palace', 'techPark', 'temple'];
const MAX_TRACKED = 5, FIRST_SEEN_MS = 45e3, RELOCK_MS = 120e3, MAX_TRACK_MS = 7200e3, KEEP_GONE_MS = 120e3;
export const tracked = [];
const sessions = new Map(); // id -> what the list doesn't show
let trackT = null, trackSeq = 0;

export function track({ no, to, ids, stop, key = null, tag, alertMins = saved.alertMins }) {
  if (tracked.some(t => t.state.status !== 'gone' && t.stop.id === stop.id && (key ? t.key === key : !t.key && t.no === no))) return 'Already tracking this bus';
  if (tracked.length >= MAX_TRACKED) { const old = tracked.find(t => t.state.status === 'gone'); if (!old) return `You can track up to ${MAX_TRACKED} buses`; remove(old.id); }
  begin({ id: `t${T()}${++trackSeq}`, no, to, ids: [...ids], stop: { id: stop.id, name: stop.name, lat: stop.lat, lon: stop.lon }, key, tag: tag || tagOf(no), alertMins, startedAt: T() });
  trackSync();
  return null;
}
function begin(t) {
  if (!t.street || tracked.some(o => o.street === t.street)) t.street = STREETS.find(s => !tracked.some(o => o.street === s)) || STREETS[0];
  t.state = { status: 'looking', eta: null, away: null, vNo: '', age: null, stale: false };
  tracked.push(t);
  const s = { began: T(), seen: 0, seenSec: 0, stops: [], alerted: false, arriving: false, gone: 0, busTs: 0, sig: '' };
  sessions.set(t.id, s);
  (async () => { for (const id of t.ids) try { const r = await blrRoute(id); if (r.idx.has(t.stop.id)) { s.stops = r.idx; return evaluate(); } } catch {} })();
}
function remove(id) { const i = tracked.findIndex(t => t.id === id); if (i >= 0) tracked.splice(i, 1); sessions.delete(id); }
export function untrack(id) { if (sessions.has(id)) { remove(id); trackSync(); } }
export function setAlert(id, m) {
  const t = tracked.find(x => x.id === id); if (!t) return;
  t.alertMins = m; sessions.get(id).alerted = false; trackSync();
}
function trackSync() {
  want('track', new Set(tracked.filter(t => t.state.status !== 'gone').flatMap(t => t.ids.flatMap(id => ['routes:' + id, `etas:${t.stop.id}:${id}`]))));
  write('bmtc.app.tracked', tracked.filter(t => t.state.status !== 'gone').map(({ state, ...t }) => t));
  if (tracked.length && !trackT) trackT = setInterval(evaluate, 1000);
  if (!tracked.length) { clearInterval(trackT); trackT = null; }
  evaluate();
  emit('tracked');
}
// Reads the stores directly: tracked Bengaluru buses carry on while Jaipur is open.
const blrBuses = ids => { const out = new Map(); for (const id of ids) for (const [k, b] of busData.get(id) || []) if (!(out.get(k)?.ts >= b.ts)) out.set(k, b); return out; };
function evaluate() {
  let changed = false, structural = false;
  for (const t of [...tracked]) {
    const s = sessions.get(t.id), now = T();
    if (now - t.startedAt > MAX_TRACK_MS || (s.gone && now - s.gone > KEEP_GONE_MS)) { remove(t.id); structural = true; continue; }
    if (s.gone) continue;
    const buses = blrBuses(t.ids), away = b => { const i = s.stops.get?.(t.stop.id), n = s.stops.get?.(b?.nextStop); return i == null || n == null ? null : i - n; };
    const passed = c => c.eta < 0 || (away(c.bus) ?? 0) < 0;
    // only vehicles that are still reporting can be followed or announced
    const all = [];
    for (const [key, { e }] of newestEtas(t.stop.id, t.ids)) {
      const bus = buses.get(key);
      if (fresh(e.ts) === 'live' && (!bus || fresh(bus.ts) === 'live')) all.push({ key, eta: etaAt(e), bus });
    }
    const soonest = () => all.filter(c => !passed(c)).sort((a, b) => a.eta - b.eta)[0];
    let c = t.key ? all.find(x => x.key === t.key) : soonest();
    const lb = t.key && buses.get(t.key);
    if (!c && lb && fresh(lb.ts) === 'live' && (away(lb) ?? 0) < 0) c = { key: t.key, eta: -1, bus: lb };
    if (lb) s.busTs = lb.ts;
    if (!c) {
      // updates can be 20 to 30 s apart and buses drop out for a while: hold the last state before giving up on it
      if (now - (s.seen || s.began) < (s.seen ? RELOCK_MS : FIRST_SEEN_MS)) {
        if (s.seen) Object.assign(t.state, { eta: Math.max(0, s.seenEta - Math.round((now - s.seen) / 1000)), stale: true, age: Math.round((now - (s.busTs || s.seen)) / 1000) });
        changed = mark(t, s) || changed;
        continue;
      }
      if (t.key) { t.key = null; s.seen = s.busTs = 0; s.alerted = s.arriving = false; structural = true; c = soonest(); }
    }
    if (c) { s.seen = now; s.seenEta = Math.max(0, c.eta); s.busTs = c.bus?.ts || now; if (!t.key) { t.key = c.key; structural = true; } }
    const gone = c && passed(c);
    t.state = !c ? { status: 'none', eta: null, away: null, vNo: '', age: null, stale: false }
      : { status: gone ? 'gone' : c.eta >= 60 ? 'coming' : 'arriving', eta: gone ? 0 : c.eta, away: gone ? 0 : away(c.bus), vNo: c.bus?.vNo || '', age: c.bus ? Math.max(0, Math.round((now - c.bus.ts) / 1000)) : null, stale: false };
    if (gone) { s.gone = now; structural = true; }
    else if (c) {
      const title = `${t.no} to ${t.to}`;
      if (c.eta < 60 && !s.arriving) { s.alerted = s.arriving = true; alertUser(title, `Arriving at ${t.stop.name} now`); }
      else if (c.eta >= 60 && !s.alerted && c.eta <= t.alertMins * 60) { s.alerted = true; alertUser(title, `${minsOf(c.eta)} min from ${t.stop.name}`); }
    }
    changed = mark(t, s) || changed;
  }
  if (structural) return trackSync();
  if (changed) emit('tracked');
}
function mark(t, s) {
  const x = t.state, sig = [x.status, x.eta == null ? '' : minsOf(x.eta), x.away, x.vNo, x.stale].join('|');
  if (sig === s.sig) return false;
  s.sig = sig; return true;
}

// --- metro: scheduled times from /metro.json, never live ---
export const metro = { lines: [], ready: false };
const STATION_ENTRY = 180, METRO_TRANSFER = 240;
let M = null, metroP = null;
export const loadMetro = () => metroP ??= getJ('/metro.json').then(m => {
  M = m; M.on = new Map();
  metro.lines = Object.entries(m.lines).map(([key, L]) => ({ key, name: L.name, shape: decodePoly(L.shape), stations: L.stations.map(([id, name, lat, lon]) => ({ id, name, lat, lon })) }));
  for (const l of metro.lines) {
    l.off = m.offsets[key(l)]; l.idx = new Map(l.stations.map((s, i) => [s.id, i]));
    l.cum = [0]; for (let i = 1; i < l.shape.length; i++) l.cum[i] = l.cum[i - 1] + dist(ll(l.shape[i - 1]), ll(l.shape[i]));
    l.sd = l.stations.map(s => along(l, s));
    for (const s of l.stations) { const o = M.on.get(s.id) || M.on.set(s.id, { ...s, lines: [] }).get(s.id); o.lines.push(l.name); }
  }
  M.fareIdx = new Map(m.fares.stations.map((id, i) => [id, i]));
  M.holidays = new Set(m.calendar.holidays);
  metro.ready = true;
  return metro;
}).catch(e => { metroP = null; throw e; });
const key = l => l.key, ll = p => ({ lat: p[0], lon: p[1] });
function along(l, s) { // metres along the shape nearest the station
  let best = Infinity, at = 0;
  for (let i = 1; i < l.shape.length; i++) {
    const a = l.shape[i - 1], b = l.shape[i], dx = b[1] - a[1], dy = b[0] - a[0], q = dx * dx + dy * dy;
    const t = q ? Math.max(0, Math.min(1, ((s.lon - a[1]) * dx + (s.lat - a[0]) * dy) / q)) : 0, d = Math.hypot(s.lon - a[1] - t * dx, s.lat - a[0] - t * dy);
    if (d < best) { best = d; at = l.cum[i - 1] + t * (l.cum[i] - l.cum[i - 1]); }
  }
  return at;
}
function pointAt(l, d) {
  d = Math.max(0, Math.min(l.cum.at(-1), d));
  let i = 1; while (i < l.cum.length - 1 && l.cum[i] < d) i++;
  const a = l.shape[i - 1], b = l.shape[i], span = l.cum[i] - l.cum[i - 1], f = span ? (d - l.cum[i - 1]) / span : 0;
  return [a[0] + (b[0] - a[0]) * f, a[1] + (b[1] - a[1]) * f];
}
function between2(l, i, j) { // the track between two of its stations
  const a = l.sd[i], b = l.sd[j], lo = Math.min(a, b), hi = Math.max(a, b);
  const out = [pointAt(l, lo), ...l.shape.filter((_, k) => l.cum[k] > lo && l.cum[k] < hi), pointAt(l, hi)];
  return a <= b ? out : out.reverse();
}
const serviceCache = new Map();
function serviceOn(day) { // day: ms of an IST midnight
  if (!serviceCache.has(day)) { const d = istOf(day); serviceCache.set(day, M.holidays.has(d.toISOString().slice(0, 10).replace(/-/g, '')) ? 'holiday' : M.calendar.dow[(d.getUTCDay() + 6) % 7]); }
  return serviceCache.get(day);
}
/** Runs of the days `from` to `to` around now, as [first, last, start] with start in seconds of today. */
function* runs(l, dir, from, to, day0 = midnight()) {
  for (let s = from; s <= to; s++) for (const r of M.trips[serviceOn(day0 + s * 86400e3)]?.[l.key]?.[dir] || []) yield [r[0], r[1], r[2] + s * 86400];
}
export const stations = () => M ? [...M.on.values()] : [];
export const station = id => M?.on.get(id) || null;
export const stationsNear = (p, maxM = 2600, n = Infinity) => stations().map(s => ({ ...s, d: dist(p, s) })).filter(s => s.d <= maxM).sort((a, b) => a.d - b.d).slice(0, n);
export const headingOf = bearing => ['n', 'e', 's', 'w'][Math.floor((mod(bearing, 360) + 45) / 90) % 4];

function findTrains(ms, id = null) {
  const out = [], day0 = midnight(ms), now = (ms - day0) / 1000;
  if (!M) return out;
  for (const l of metro.lines) for (const dir of [0, 1]) {
    const off = l.off[dir], n = l.stations.length, ix = j => dir ? n - 1 - j : j;
    for (const [a, b, start] of runs(l, dir, -1, 0, day0)) {
      const t = now - start + off[a];
      if (t < off[a] || t > off[b]) continue;
      const tid = `${l.key}_${dir}_${Math.round(day0 / 1000) + start}_${a}_${b}`;
      if (id && tid !== id) continue;
      let j = a; while (j < b - 1 && off[j + 1] <= t) j++;
      const span = off[j + 1] - off[j], f = span > 0 ? (t - off[j]) / span : 0, sa = l.sd[ix(j)], sb = l.sd[ix(j + 1)], at = sa + (sb - sa) * f;
      const p = pointAt(l, at), sign = dir ? -60 : 60, p0 = pointAt(l, at - sign), p1 = pointAt(l, at + sign), dy = p1[0] - p0[0], dx = p1[1] - p0[1];
      out.push({ id: tid, line: l.name, lat: p[0], lon: p[1], dir: Math.abs(dx) >= Math.abs(dy) ? (dx >= 0 ? 'e' : 'w') : dy > 0 ? 'n' : 's', l, run: [a, b, start], j, ix, off });
    }
  }
  return out;
}
const bare = ({ id, line, lat, lon, dir }) => ({ id, line, lat, lon, dir });
export const trains = (now = T()) => inJaipur() ? [] : findTrains(now).map(bare);
/** One train with its stops; next is an index into them. Null once it has finished. */
export function train(id, now = T()) {
  const t = findTrains(now, id)[0]; if (!t) return null;
  const [a, b, start] = t.run, stops = [];
  for (let k = a; k <= b; k++) { const s = t.l.stations[t.ix(k)]; stops.push({ id: s.id, name: s.name, lat: s.lat, lon: s.lon, at: start + t.off[k] - t.off[a] }); }
  return { ...bare(t), to: stops.at(-1).name, next: t.j + 1 - a, stops };
}
/** The next n trains each way on every line of the station, as seconds of today; after the last, tomorrow's first. */
export function departures(id, n = 3, from = istNow()) {
  const out = []; if (!M) return out;
  for (const l of metro.lines) {
    const i = l.idx.get(id), N = l.stations.length; if (i == null) continue;
    for (const dir of [0, 1]) {
      const j = dir ? N - 1 - i : i, off = l.off[dir], seen = new Set(); if (j === N - 1) continue;
      const at = []; for (const [a, b, start] of runs(l, dir, -1, 1)) if (a <= j && b > j) { const t = start + off[j] - off[a]; if (t >= from - 30) at.push(t); }
      at.sort((x, y) => x - y); // short runs are listed next to full ones, so a minute can appear twice
      out.push({ line: l.name, to: (dir ? l.stations[0] : l.stations[N - 1]).name, at: at.filter(t => { const m = Math.floor(t / 60); return !seen.has(m) && seen.add(m); }).slice(0, n) });
    }
  }
  return out;
}
// ways between two stations, with at most two changes
function metroPaths(a, b) {
  if (!M || a === b) return [];
  const onA = metro.lines.filter(l => l.idx.has(a)), onB = metro.lines.filter(l => l.idx.has(b)), both = onA.filter(l => l.idx.has(b));
  if (both.length) return both.map(l => [[l, a, b]]);
  const inter = (x, y) => x.stations.filter(s => y.idx.has(s.id)).map(s => s.id), out = [];
  for (const x of onA) for (const y of onB) for (const s of inter(x, y)) out.push([[x, a, s], [y, s, b]]);
  if (out.length) return out;
  for (const x of onA) for (const m of metro.lines) for (const y of onB) if (m !== x && m !== y) for (const s of inter(x, m)) for (const u of inter(m, y)) if (s !== u) out.push([[x, a, s], [m, s, u], [y, u, b]]);
  return out;
}
function nextTrain(l, from, to, ready) {
  const i = l.idx.get(from), k = l.idx.get(to), n = l.stations.length; if (i == null || k == null || i === k) return null;
  const dir = k > i ? 0 : 1, off = l.off[dir], a = dir ? n - 1 - i : i, b = dir ? n - 1 - k : k; let dep = Infinity;
  for (const [f, z, start] of runs(l, dir, -1, 1)) { if (f > a || z < b) continue; const t = start + off[a] - off[f]; if (t >= ready && t < dep) dep = t; }
  if (dep === Infinity) return null;
  return { line: l.name, from: { ...l.stations[i] }, to: { ...l.stations[k] }, towards: (dir ? l.stations[0] : l.stations[n - 1]).name, dep, arr: dep + off[b] - off[a], stops: b - a, shape: between2(l, i, k) };
}
/** The earliest arrival for someone on the platform at `ready` (seconds of today): {legs, arrive} or null. */
export function scheduleMetro(a, b, ready) {
  let best = null;
  for (const path of metroPaths(a, b)) {
    let t = ready, legs = [];
    for (const [k, [l, from, to]] of path.entries()) {
      const x = nextTrain(l, from, to, t + (k ? METRO_TRANSFER : 0));
      if (!x) { legs = null; break; }
      legs.push(x); t = x.arr;
    }
    if (legs && (!best || t < best.arrive)) best = { legs, arrive: t };
  }
  return best;
}
/** Rough seconds whatever the time, to choose which stations are worth a bus ride. Infinity if not linked. */
export function staticMetro(a, b) {
  let best = Infinity;
  for (const p of metroPaths(a, b)) best = Math.min(best, 300 + (p.length - 1) * METRO_TRANSFER + p.reduce((t, [l, x, y]) => t + Math.abs(l.off[0][l.idx.get(y)] - l.off[0][l.idx.get(x)]), 0));
  return best;
}
export function metroFare(a, b) {
  if (!M) return null;
  const i = M.fareIdx.get(a), j = M.fareIdx.get(b), c = i == null || j == null ? '.' : M.fares.m[i * M.fares.stations.length + j];
  return c == null || c === '.' ? null : M.fares.prices[+c] ?? null;
}
/** Tells you when to leave for a train: at = its departure in seconds of today, walk = seconds to the station. */
export function remind({ label, at, walk = 0 }) {
  const ms = (at - STATION_ENTRY - walk - istNow()) * 1000;
  if (ms <= 0) return 'late';
  setTimeout(() => alertUser('Time to leave', `${label}, train at ${hhmm(at)}`), ms);
  return 'ok';
}
/** A line on the latest day's metro trips against the usual for that weekday, or null. Kept for 3 hours. */
let rideP = null;
export const ridership = () => rideP ??= (async () => {
  const c = read('bmtc.metroRide', null); if (c && T() - c.t < 3 * 3600e3) return c.s;
  const r = await fetch('https://raw.githubusercontent.com/thecont1/namma-metro-ridership-tracker/main/NammaMetro_Ridership_Dataset.csv'); if (!r.ok) throw r.status;
  const data = (await r.text()).trim().split('\n').slice(1).map(l => l.split(',')).map(x => {
    const [d, m, y] = x[0].split('-').map(Number), dt = new Date(Date.UTC(y, m - 1, d));
    return { dt, dow: dt.getUTCDay(), total: [1, 6, 7, 8, 9].reduce((s, i) => s + (+x[i] || 0), 0) };
  }).filter(x => x.total > 0 && !isNaN(x.dow));
  const last = data.at(-1), peers = data.filter(x => x.dow === last.dow && x !== last).map(x => x.total).sort((a, b) => a - b), med = peers.length ? peers[peers.length >> 1] : last.total;
  const pct = Math.round((last.total / med - 1) * 100), wd = ['Sunday', 'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday'][last.dow];
  const s = `${(last.total / 1e5).toFixed(1).replace(/\.0$/, '')} lakh metro trips on ${last.dt.toLocaleDateString('en-GB', { day: 'numeric', month: 'short', timeZone: 'UTC' })}, ${Math.abs(pct) < 4 ? `about a typical ${wd}` : `${Math.abs(pct)}% ${pct > 0 ? 'above' : 'below'} a typical ${wd}`}`;
  write('bmtc.metroRide', { t: T(), s }); return s;
})().catch(() => { rideP = null; return null; });

// --- timetables: BMTC's published schedule, not live. Times are minutes since midnight ---
const DAY = 1440, svcDay = m => mod(m - 180, DAY), minNow = () => Math.floor(istNow() / 60); // the day runs from 03:00, so late trips come last
const sortTimes = a => [...new Set(a.map(t => mod(t, DAY)))].sort((x, y) => svcDay(x) - svcDay(y));
export function upcoming(sorted, n = 3) {
  const now = svcDay(minNow()), i = sorted.findIndex(t => svcDay(t) >= now), k = i < 0 ? 0 : i;
  return [...sorted.slice(k), ...sorted.slice(0, k)].slice(0, n);
}
const family = memo(async no => await getJ(`/api/timetable?q=${enc(no)}`)), service = memo(async k => await getJ(`/api/timetable?key=${enc(k)}`));
const svc = s => ({ key: s.key, name: s.name, from: s.from, to: s.to, trips: s.trips, first: mod(s.first, DAY), last: mod(s.last, DAY) });
/** The route's published times at the stop, or null if BMTC lists none. `key` picks one of `variants` instead. */
export async function timetableFor(r, stop = null, key = null) {
  if (inJaipur()) return null;
  const j = await family(r.no), fam = (j.services || []).filter(s => routeNo(s.name).toUpperCase() === r.no.toUpperCase());
  const at = p => ({ lat: p[0], lon: p[1] }), a = r.stops[0], b = r.stops.at(-1), exact = fam.filter(s => s.name.toUpperCase() === r.no.toUpperCase());
  const s = fam.find(x => x.key === key) || (exact.length ? exact : fam).map(x => ({ x, d: dist(at(x.fromLL), a) + dist(at(x.toLL), b) })).sort((x, y) => x.d - y.d)[0]?.x;
  if (!s) return null;
  const day = await service(s.key); let i = 0, m = 1500;
  if (stop) day.stops.forEach((x, k) => { const d = dist(stop, { lat: x[1], lon: x[2] }); if (d < m) { m = d; i = k; } });
  const times = sortTimes(day.trips.map(t => t[i]).filter(t => t != null)); if (!times.length) return null;
  const now = minNow(), close = times.filter(t => Math.min(mod(t - now, DAY), mod(now - t, DAY)) <= 60), gaps = close.slice(1).map((t, k) => svcDay(t) - svcDay(close[k])).sort((x, y) => x - y);
  const other = fam.find(x => x.name === s.name && x.dir !== s.dir);
  return { key: s.key, name: s.name, from: s.from, to: s.to, times, next: upcoming(times), every: gaps.length ? gaps[gaps.length >> 1] : null, stopName: day.stops[i][0], other: other ? svc(other) : null,
    variants: fam.filter(x => x.key !== s.key).map(svc).sort((x, y) => y.trips - x.trips), version: j.version || '' };
}
/** Every direct bus between two places through the day, and journeys with one change. */
export async function between(a, b) {
  const j = await getJ(`/api/timetable?flat=${a.lat}&flon=${a.lon}&tlat=${b.lat}&tlon=${b.lon}`), by = new Map();
  for (const d of j.direct || []) { const k = routeNo(d.route) + '|' + d.board.name; (by.get(k) || by.set(k, []).get(k)).push(d); }
  const direct = [...by.values()].map(l => {
    const d = l.reduce((x, y) => y.times.length > x.times.length ? y : x), times = sortTimes(l.flatMap(x => x.times.map(t => t[0]))), rides = l.flatMap(x => x.times.map(t => t[1])).sort((x, y) => x - y);
    return { no: routeNo(d.route), tag: tagOf(d.route), board: d.board, alight: d.alight, walkTo: d.walkTo, walkFrom: d.walkFrom, ride: rides[rides.length >> 1] ?? 0, times, next: upcoming(times, 4), count: times.length };
  }).filter(d => d.count).sort((x, y) => mod(x.next[0] - minNow(), DAY) - mod(y.next[0] - minNow(), DAY));
  const ch = j.change || [], leave = upcoming(sortTimes(ch.map(c => c.leave)), 3), all = sortTimes(direct.flatMap(d => d.times));
  return { direct, change: leave.map(t => ch.find(c => mod(c.leave, DAY) === t)).map(c => ({ ...c, tag1: tagOf(c.r1), tag2: tagOf(c.r2) })), changes: ch.length, count: direct.reduce((n, d) => n + d.count, 0), first: all[0] ?? null, last: all.at(-1) ?? null, version: j.version || '' };
}
/** Trips starting between 23:00 and 04:00: [{kind, buses: [{no, tag, from, to, times, first, last, count}]}]. */
export async function night() {
  const j = await getJ('/api/timetable?night=1');
  return ['airport', 'city', 'depot'].map(kind => ({ kind, buses: (j.routes || []).filter(r => r.kind === kind && r.times?.length).map(r => ({ no: routeNo(r.route), tag: tagOf(r.route), from: r.from, to: r.to, times: r.times, first: r.times[0], last: r.times.at(-1), count: r.times.length })) })).filter(g => g.buses.length);
}

// --- Jaipur (JCSTL): polled. Positions carry no time of their own, so they count from when they were fetched ---
const POLL_MS = 20e3, STOP_MS = 30e3, STOP_IDLE_MS = 60e3;
const jp = { buses: new Map(), members: new Map(), stops: new Map(), routes: null, t: null, error: false };
const jaipurRoutes = () => jp.routes ??= getJ('/api/jcstl?action=routes').then(l => l.map(r => {
  const [from, to = ''] = r.route_name.split(/\s+to\s+/i).map(s => s.trim());
  return { id: String(r.route_id), name: r.route_name, no: String(r.route_orgno), from, to, tag: /^(AC|E-?AC)/i.test(r.route_orgno) ? 'ac' : 'ordinary' };
})).catch(e => { jp.routes = null; throw e; });
const jaipurDetail = memo(async id => {
  const [list, stops] = await Promise.all([jaipurRoutes(), jaipurStops(id)]), m = list.find(r => r.id === String(id));
  const s = stops.map(x => ({ id: x.stop_code, name: x.stop_name, lat: +x.latitude, lon: +x.longitude }));
  return { id: String(id), name: m?.name || String(id), no: m?.no || String(id), from: m?.from || s[0]?.name, to: m?.to || s.at(-1)?.name, tags: [], tag: m?.tag || 'ordinary', stops: s, idx: new Map(s.map((x, i) => [x.id, i])), shape: s.map(x => [x.lat, x.lon]) };
});
const jaipurRoute = id => jaipurDetail(String(id));
// every stop of a route lists the same buses: the ones running this direction
async function jaipurStops(id) {
  const l = await getJ(`/api/jcstl?action=route&id=${enc(id)}`); if (!Array.isArray(l)) throw new Error('This route did not load');
  jp.members.set(String(id), { t: T(), used: T(), keys: new Map((l[0]?.upcomingbuses || []).map(b => [b.vehicel_no, { heading: +b.heading, halted: /halt/i.test(b.veh_msg || '') }])) });
  return l;
}
let polling = null;
function jaipurTick() {
  clearTimeout(jp.t); if (!inJaipur() || document.hidden) return;
  jp.t = setTimeout(jaipurTick, POLL_MS);
  return polling ??= jaipurPoll().finally(() => { polling = null; });
}
async function jaipurPoll() {
  try {
    const [l, names] = await Promise.all([getJ('/api/jcstl?action=live'), jaipurRoutes().catch(() => [])]), ts = T(), by = new Map();
    for (const v of l) {
      const lat = +v.curlat, lon = +v.curlong, p = { lat: +v.prevlat, lon: +v.prevlong }; if (!lat || !lon) continue;
      const moved = p.lat && dist(p, { lat, lon }) > 8, r = names.filter(x => x.no === v.rno);
      by.set(v.vehno, { key: v.vehno, vNo: v.vehno, routeId: r[0]?.id || '', no: v.rno || '', lat, lon, bearing: moved ? mod(Math.atan2((lon - p.lon) * Math.cos(lat * Math.PI / 180), lat - p.lat) * 180 / Math.PI, 360) : null, halted: !moved, nextStop: null, ts });
    }
    jp.buses = by; jp.error = false; live.lastMessage = ts; setConn(true);
    for (const [id, m] of jp.members) if (ts - m.used < STOP_IDLE_MS && ts - m.t > STOP_MS) jaipurStops(id).then(liveSoon, () => {});
    liveSoon();
  } catch { if (!jp.error) { jp.error = true; setConn(false); } }
}
function jaipurBusesOf(ids) {
  const out = new Map();
  for (const id of ids.map(String)) {
    const m = jp.members.get(id); if (!m) continue; m.used = T();
    for (const [k, x] of m.keys) { const b = jp.buses.get(k); if (b) out.set(k, { ...b, routeId: id, bearing: b.bearing ?? (isFinite(x.heading) ? x.heading : null), halted: x.halted }); }
  }
  return out;
}
/** Live buses within r metres, nearest first: [{no, tag, bus, metres, routes}], routes = both directions it may be on. */
export async function jaipurBuses(at, r = 1000) {
  const names = await jaipurRoutes().catch(() => []);
  if (!jp.buses.size) await jaipurTick();
  return [...jp.buses.values()].map(bus => {
    const all = names.filter(x => x.no === bus.no), known = all.filter(x => jp.members.get(x.id)?.keys.has(bus.key));
    return { no: bus.no, tag: all[0]?.tag || 'ordinary', bus, metres: dist(at, bus), routes: known.length ? known : all };
  }).filter(b => b.metres <= r && b.no && fresh(b.bus.ts) !== 'gone').sort((a, b) => a.metres - b.metres);
}
/** Buses due at a stop: [{no, to, id, tag, key, eta}]. Asked for again every 30 s while something reads it. */
export async function jaipurStop(stopId) {
  const l = await getJ(`/api/jcstl?action=stop&code=${enc(stopId)}`), ts = T();
  for (const k of etaData.keys()) if (k.startsWith(stopId + '|')) etaData.delete(k);
  return (Array.isArray(l) ? l : []).filter(b => b.vehicle_no && isFinite(parseInt(b.etano))).map(b => {
    const id = String(b.route_no), sec = parseInt(b.etano) * 60, k = stopId + '|' + id;
    if (!etaData.has(k)) etaData.set(k, new Map()); etaData.get(k).set(b.vehicle_no, { sec, ts });
    return { no: String(b.route_org_no || b.route_no), to: b.destination_stop_name || b.destination || '', id, tag: /^AC/i.test(b.bus_type || '') ? 'ac' : 'ordinary', key: b.vehicle_no, eta: sec };
  }).sort((a, b) => a.eta - b.eta);
}
function watchStop(id) { // keeps a stop's arrivals coming while arrivalsAt is being asked for it
  const s = jp.stops.get(id) || jp.stops.set(id, { t: 0 }).get(id);
  if (T() - s.t < STOP_MS) return;
  s.t = T(); jaipurStop(id).then(liveSoon, () => {});
}

// --- traffic signals ---
const sig = { db: null, ids: [], live: new Map(), t: null, last: 0 }, SIG_CAP = 40, SIG_MS = 15e3;
const sigDb = () => sig.db ??= getJ('/signals.json').then(d => d.junctions).catch(() => { sig.db = null; return []; });
async function sigFetch() {
  if (!sig.ids.length || document.hidden || T() - sig.last < 4000) return;
  sig.last = T();
  try { for (const s of (await getJ(`/api/signals?ids=${sig.ids.map(j => enc(j.id)).join(',')}`)).signals || []) sig.live.set(s.id, s); liveSoon(); } catch {}
}
export const signals = {
  /** Watches the junctions in {s, w, n, e}, or within maxM of any of a list of [lat, lon] points. Null stops. */
  async near(area, maxM = 200) {
    if (!area || inJaipur() || !saved.signals) { sig.ids = []; clearInterval(sig.t); sig.t = null; return; }
    const db = await sigDb(), pts = Array.isArray(area) && area.length ? area.filter((_, i) => i % Math.max(1, Math.floor(area.length / 80)) === 0 || i === area.length - 1).map(ll) : null;
    const mid = pts ? pts[pts.length >> 1] : { lat: (area.s + area.n) / 2, lon: (area.w + area.e) / 2 };
    const ids = (Array.isArray(area) && !pts ? [] : db.filter(j => pts ? pts.some(p => dist(p, j) <= maxM) : j.lat >= area.s && j.lat <= area.n && j.lon >= area.w && j.lon <= area.e)).map(j => ({ j, d: dist(mid, j) })).sort((a, b) => a.d - b.d).slice(0, SIG_CAP).map(x => x.j);
    const isNew = ids.some(j => !sig.ids.includes(j));
    sig.ids = ids;
    if (!ids.length) { clearInterval(sig.t); sig.t = null; return; }
    sig.t ??= setInterval(sigFetch, SIG_MS);
    if (isNew) sigFetch();
  },
  list() {
    return sig.ids.flatMap(j => {
      const s = sig.live.get(j.id), phase = s?.phase === 'yellow' ? 'amber' : s?.phase; if (!['green', 'red', 'amber'].includes(phase)) return [];
      const dur = { green: s.greenTime, red: s.redTime, amber: s.amberTime }[phase], left = s.startTime && dur > 0 ? Math.round(dur - (T() / 1000 - s.startTime)) : 0;
      return [{ id: j.id, lat: j.lat, lon: j.lon, phase, left: left > 0 ? left : null }];
    });
  },
};

// --- start: carry on with what was being tracked before a reload ---
for (const t of read('bmtc.app.tracked', [])) if (t?.id && t.stop && Array.isArray(t.ids) && T() - t.startedAt < MAX_TRACK_MS && tracked.length < MAX_TRACKED) begin(t);
if (tracked.length) setTimeout(trackSync, 0);
jaipurTick();
