// The app's screens: four tabs and the views opened over them, on one shared map. On a phone it is the iPhone app's
// layout (a sheet over the map); from 900 px it is a rail, a side panel and the map. Every screen is a function that
// returns HTML; morph() applies only what changed, so animations, scrolling and presses survive live updates.
import { ic, veh, street, loader, rideButton, ride, burst } from './art.js';
import * as E from './engine.js';
import { planner } from './trip.js';
import { createMap } from './map.js';

const $ = id => document.getElementById(id);
const esc = s => String(s ?? '').replace(/[&<>"']/g, c => `&#${c.charCodeAt()};`);
const wideQ = matchMedia('(min-width:900px)'), stillQ = matchMedia('(prefers-reduced-motion:reduce)');
const wide = () => wideQ.matches;
const { saved, me } = E;
const jaipur = () => E.city.get() === 'jaipur';
const CENTRE = { bengaluru: { lat: 12.9716, lon: 77.5946 }, jaipur: { lat: 26.9036, lon: 75.8142 } };
const CITY = { bengaluru: 'Bengaluru', jaipur: 'Jaipur' };
const metroC = l => `var(--${l.toLowerCase()})`;

// ---------- applying HTML ----------
function morph(el, html) {
  if (el._h === html) return;
  el._h = html;
  const t = document.createElement('template');
  t.innerHTML = html;
  kids(el, t.content);
}
const keyOf = n => n.dataset?.k;
const same = (a, b) => a.nodeType === b.nodeType && a.nodeName === b.nodeName && !keyOf(a) && a.dataset?.ride === b.dataset?.ride;
function kids(a, b) {
  const keyed = new Map();
  for (const c of a.children) if (keyOf(c)) keyed.set(keyOf(c), c);
  let cur = a.firstChild;
  for (const n of [...b.childNodes]) {
    const k = keyOf(n), m = k ? keyed.get(k) : cur && same(cur, n) ? cur : null;
    if (!m) { a.insertBefore(n, cur); continue; }
    if (k) keyed.delete(k);
    if (m === cur) cur = cur.nextSibling; else a.insertBefore(m, cur);
    patch(m, n);
  }
  while (cur) { const next = cur.nextSibling; if (!cur.dataset?.riding) cur.remove(); cur = next; }
}
function patch(a, b) {
  if (a.nodeType !== 1) { if (a.nodeValue !== b.nodeValue) a.nodeValue = b.nodeValue; return; }
  if (a.dataset.riding || a.isEqualNode(b)) return;
  const rolls = b.classList.contains('roll') && a.textContent !== b.textContent;
  for (const { name, value } of b.attributes) if (a.getAttribute(name) !== value && !(name === 'value' && a === document.activeElement)) a.setAttribute(name, value);
  for (const { name } of [...a.attributes]) if (!b.hasAttribute(name)) a.removeAttribute(name);
  if (a.nodeName !== 'CANVAS') kids(a, b);
  if (rolls) { void a.offsetWidth; a.classList.add('go'); }
}

// ---------- small pieces ----------
const A = (act, v, cls, html, x = '') => `<button class="${cls}" data-a="${act}" data-v="${esc(v)}" ${x}>${html}</button>`;
const seen = new Map();
/** Rows slide in the first time they are shown, not each time their tab is opened: [class, style]. */
const ent = (id, k = 0) => {
  if (!seen.has(id)) seen.set(id, Date.now());
  return Date.now() - seen.get(id) < 900 ? ['enter', `--k:${Math.min(k, 8)}`] : ['', ''];
};
const bd = (no, tag, sm) => `<span class="bd ${sm ? 'sm' : ''}" style="--c:var(--${tag})">${esc(no)}</span>`;
const bdM = (l, sm) => `<span class="bd ${sm ? 'sm' : ''}" style="--c:${metroC(l)}">${l}</span>`;
const num = (s, c = 'lv', unit = true, cls = '') => {
  if (s == null) return '<span class="m">No bus</span>';
  if (s < 45) return `<span class="n ${c} ${cls}">Now</span>`;
  const m = E.minsOf(s), h = m >= 100;
  return `<span class="n ${c} ${cls}"><span class="roll">${h ? Math.round(s / 3600) : m}</span>${unit ? `<small>${h ? 'h' : 'min'}</small>` : ''}</span>`;
};
const tripMins = (s, cls = '') => `<span class="n ${cls}"><span class="roll">${E.minsOf(s)}</span><small>min</small></span>`;
const seg = (items, on, act) => {
  const i = items.findIndex(([k]) => k === on);
  return `<div class="sg" style="--n:${items.length};--i:${Math.max(0, i)}">${items.map(([k, t]) => A(act, k, k === on ? 'on' : '', t, `aria-pressed="${k === on}"`)).join('')}</div>`;
};
const emp = (t, b, btn = '') => `<div class="emp"><div class="tt">${t}</div><div class="s">${b}</div>${btn}</div>`;
const dot = (live = true) => `<i class="dot ${live ? '' : 'w'}"></i>`;
const loading = (n = 4, tag) => loader(tag) + '<div class="sk"></div>'.repeat(n);
const row = ({ a, v = '', lead, title, sub = '', subC = 'm', right = '', k, i = 0, cls = '', tag = a ? 'button' : 'div' }) => {
  const [ec, es] = k ? ent(k, i) : ['', ''];
  return `<${tag} class="row ${cls} ${ec}" style="${es}" ${a ? `data-a="${a}" data-v="${esc(v)}"` : ''} ${k ? `data-k="${esc(k)}"` : ''}>${lead}<div class="g"><div class="ti el">${title}</div>${sub ? `<div class="el ${subC}">${sub}</div>` : ''}</div>${right ? `<div class="r">${right}</div>` : ''}</${tag}>`;
};
const back = html => `<div class="pill bar">${A('back', '', 'ib', ic('back'), 'aria-label="Back"')}${html}</div>`;
const barT = t => `<span class="el g" style="color:var(--ink)">${t}</span>`;
const chip = (act, v, t, on = false, x = '') => A(act, v, `ch ${on ? 'on' : ''}`, t, `aria-pressed="${!!on}" ${x}`);
const placeIcon = p => ic(((t) => /metro/.test(t) ? 'metro' : /park|lake/.test(t) ? 'tree' : /mall/.test(t) ? 'bag' : /bus st/.test(t) ? 'stop' : 'near')(`${p.name} ${p.detail}`.toLowerCase()));
const clock = s => E.hhmm(s);
const leaveText = s => s < 45 ? 'Leave now' : `Leave in ${E.minsOf(s)} min`;
const go = ic('go', 's');

let toastT;
function toast(t, ms = 2800) {
  const e = $('toast');
  e.textContent = t; e.className = 'on';
  clearTimeout(toastT); toastT = setTimeout(() => e.className = '', ms);
}

// ---------- where you are in the app ----------
const TABS = [['near', 'Nearby'], ['plan', 'Plan'], ['routes', 'Routes'], ['track', 'Tracking']];
let tab = 'near', stack = [], pages = [], modal = null, onb = 0, detent = 'mid', movedTo = null, q = '', H = innerHeight;
let map = null;
const cur = () => stack.at(-1), page = () => pages.at(-1);
const depth = () => stack.length + pages.length;

// The browser's own Back button steps through the same screens.
let hd = 0, skipPop = false;
const urlOf = () => { const c = cur(); return location.pathname + (c?.v === 'route' ? `#route=${c.id}${jaipur() ? '&city=jaipur' : ''}` : ''); };
function syncHistory() {
  const d = depth();
  if (d > hd) while (hd < d) history.pushState({ d: ++hd }, '', urlOf());
  else if (d < hd) { skipPop = true; const by = d - hd; hd = d; history.go(by); }
}
addEventListener('popstate', e => {
  if (skipPop) { skipPop = false; return; }
  const d = e.state?.d || 0;
  if (modal) modal = null;
  while (depth() > d) pages.length ? pages.pop() : stack.pop();
  hd = d; detent = 'mid';
  if (depth() < d) { skipPop = true; hd = depth(); history.go(hd - d); }
  render();
});
function push(v) { pages = []; stack.push(v); detent = 'mid'; $('sbody').scrollTop = 0; open(v); }
function open(v) { if (v.v === 'route') loadRoute(v); if (v.v === 'stop') loadStop(v); }

// ---------- nearby ----------
let asked = false;
const locate = () => { asked = true; E.startLocation(); };
const near = { at: null, anchor: null, groups: null, rows: [], loading: false, error: '', seq: 0, radius: 1000, loadedAt: null, shapes: new Map() };
async function loadNearby(anchor = near.anchor, quiet = false) {
  near.anchor = anchor;
  const far = me.pos && E.dist(me.pos, CENTRE[E.city.get()]) > 60e3;
  if (!anchor && far) near.anchor = anchor = CENTRE[E.city.get()];
  const at = anchor || me.pos;
  if (!at) { near.loading = asked && !me.denied; near.groups = null; near.rows = []; return render(); }
  const n = ++near.seq;
  if (!quiet) { near.loading = true; near.error = ''; render(); }
  try {
    const g = await E.nearby(at);
    if (n !== near.seq) return;
    Object.assign(near, { groups: g, at, loadedAt: at, loading: false, error: '', since: quiet ? near.since : Date.now() });
    const refs = new Set();
    for (const x of g) for (const id of x.ids) refs.add('routes:' + id).add(`etas:${x.stop.id}:${id}`);
    E.want('near', refs);
  } catch (e) {
    if (n !== near.seq || quiet) return;
    Object.assign(near, { loading: false, error: 'Check your connection and try again.', groups: null });
  }
  render();
}
E.on('loc', () => {
  if (near.anchor && E.dist(me.pos, CENTRE[E.city.get()]) < 60e3 && near.anchor === CENTRE[E.city.get()] && !near.byHand) near.anchor = null;
  if (!near.anchor && (!near.loadedAt || E.dist(near.loadedAt, me.pos) > 400)) loadNearby(null, !!near.groups);
  else if (!near.anchor) near.at = me.pos;
  if (planner.state.to && !planner.state.from) plan({});
  if ((me.denied || me.failed) && !near.groups) near.loading = false;
  soon();
});
/** The road line of a route shown on the map, loaded once. */
function shapeOf(id) {
  if (!id) return null;
  if (!near.shapes.has(id)) { near.shapes.set(id, null); E.route(id).then(r => { near.shapes.set(id, r.shape); soon(); }).catch(() => {}); }
  return near.shapes.get(id);
}
const sBus = (b, no, tag, x = {}) => ({ key: b.key, lat: b.lat, lon: b.lon, bearing: b.bearing, tag, label: no, faded: E.fresh(b.ts) !== 'live', selected: false, ...x });

const rowKey = r => `${r.no}|${r.to}|${r.stop.id}`;
function nearRow(r, i) {
  const a = r.catchable || r.arrivals[0], ok = !!r.catchable, then = a && r.arrivals[r.arrivals.indexOf(a) + 1];
  const leave = a ? Math.round((a.eta - r.walk) / 60) : 0, from = r.walk > 360 ? `, from ${esc(r.stop.name)}` : '';
  return row({
    a: 'near', v: rowKey(r), k: 'n' + rowKey(r), i, lead: bd(r.no, r.tag), title: esc(r.to),
    sub: !a ? 'No live bus right now' : !ok ? `Too close to catch, ${E.minsOf(r.walk)} min walk` : leave <= 0 ? 'Leave now' + from : `Leave in ${leave} min${from}`,
    subC: ok && leave <= 1 ? 'wn m' : 'm',
    right: num(a?.eta, ok ? 'lv' : 'm') + (then ? `<div class="m">then ${E.minsOf(then.eta)}</div>` : ''),
  });
}
let jbT = 0, jbKey = '';
function refreshJaipur(at) {
  const k = `${at.lat},${at.lon},${near.anchor ? 6000 : near.radius}`;
  if (k === jbKey && Date.now() - jbT < 4000) return;
  if (k !== jbKey) near.loading = !near.jb;
  jbT = Date.now(); jbKey = k;
  E.jaipurBuses(at, near.anchor ? 6000 : near.radius).then(l => { near.jb = l; near.loading = false; soon(); }, () => { near.loading = false; });
}
const openNear = (r, a) => push({ v: 'route', id: a?.routeId || r.arrivals[0]?.routeId || r.ids[0], key: a?.key, stopId: r.stop.id, no: r.no, to: r.to, tag: r.tag });
const cityChip = () => chip('cityPick', '', `${CITY[E.city.get()]}<svg class="ic s" viewBox="0 0 24 24" aria-hidden="true"><path d="M6 9.500 12 15.500 18 9.500"/></svg>`);

function nearbyView() {
  const at = near.anchor || near.at || me.pos, jp = jaipur(), off = !at && (me.denied || me.failed || !asked);
  let rows = [], live = [], buses = [], stops = [], trains = '', quiet = 0;
  if (jp && at) {
    refreshJaipur(at);
    live = (near.jb || []).map(x => ({ ...x.bus, no: x.no, tag: x.tag, d: x.metres, to: x.routes.length === 1 ? x.routes[0].to : '', name: x.routes[0] ? `${x.routes[0].from} – ${x.routes[0].to}` : '', rid: x.routes[0]?.id }));
    buses = live.slice(0, 60).map(b => sBus(b, b.no, b.tag));
  } else if (near.groups && at) {
    rows = E.rowsFor(near.groups, at).filter(r => r.walk <= near.radius * 1.3 / 80 * 60);
    live = rows.filter(r => r.arrivals.length); quiet = rows.length - live.length;
    const shown = new Set();
    for (const r of live) for (const a of r.arrivals.slice(0, 2)) if (a.bus && !shown.has(a.key)) { shown.add(a.key); buses.push(sBus(a.bus, r.no, r.tag)); }
    stops = [...new Map(rows.map(r => [r.stop.id, r.stop])).values()];
  }
  near.rows = rows; near.stops = stops;
  const metro = !jp && saved.metroMap !== false && E.metro.ready;
  if (metro && at) trains = E.stationsNear(at, 2600, 2).flatMap(s => E.departures(s.id, 4).map(d => {
    const w = E.walkSecs(at, s), t = d.at.find(x => x - E.istNow() >= w);
    return t == null ? '' : row({ a: 'stn', v: s.id, k: `t${s.id}${d.line}${d.to}`, i: 3, lead: bdM(d.line), title: esc(d.to), sub: `${esc(s.name)} metro, ${E.minsOf(w)} min walk`, right: num(t - E.istNow(), '') + '<div class="m">scheduled</div>' });
  })).filter(Boolean).slice(0, 3).join('');
  const first = jp ? [] : live.slice(0, 2), name = stops.length ? stops.slice().sort((a, b) => E.dist(at, a) - E.dist(at, b))[0] : null;
  const km = near.radius < 1000 ? near.radius + ' m' : near.radius / 1000 + ' km';
  const closest = rows.length ? Math.min(...rows.map(r => r.walk)) : 0;
  return {
    scene: {
      key: `near${at?.lat},${at?.lon},${near.radius}${!live.length}`, metro: !!metro, stops, buses,
      fit: at ? [at, ...(jp ? live.slice(0, 2) : first.map(r => r.arrivals[0].bus).filter(Boolean)).filter(b => E.dist(b, at) < 1500)] : [CENTRE[E.city.get()]],
      lines: first.map(r => ({ pts: shapeOf(r.arrivals[0].routeId) || [], color: HEX[r.tag], o: .85 })).filter(l => l.pts.length > 1),
    },
    top: A(jp ? 'rsearch' : 'search', 'to', 'pill', ic('find', 's') + (jp ? 'Search a route' : 'Where to?')) +
      `<div class="chips">${near.anchor && jp ? '' : [[500, '500 m'], [1000, '1 km'], [2000, '2 km']].map(([v, t]) => chip('rad', v, t, near.radius === v)).join('')}${jp ? '' : chip('metroMap', '', 'Metro', !!metro)}${cityChip()}</div>`,
    float: (movedTo ? A('area', '', 'ch area', ic('find', 's') + 'Search this area') : '') + A('loc', '', 'loc', ic('loc'), 'aria-label="My location"'),
    head: off || near.error ? '' : `<div class="f sp"><div class="g"><div class="tt el">${esc(jp ? (near.anchor ? 'Buses in this area' : 'Near you') : name ? (near.anchor ? 'Around ' : '') + name.name : near.loading ? 'Finding buses near you' : 'Near you')}</div><div class="m el">${dot((jp || E.live.connected || !near.groups))}${!E.live.connected && near.groups && !jp ? 'Reconnecting to live buses' : near.anchor ? 'Live in the area you picked' : rows.length ? `Live, ${E.minsOf(closest)} min walk` : 'Live'}</div></div>${near.anchor && (!me.pos || E.dist(me.pos, near.anchor) > 60e3) ? '' : near.anchor ? A('loc', '', 'ch', 'Back to me') : name ? A('stop', name.id, 'ch', 'All at this stop') : ''}</div>`,
    body: off ? emp('Location is off', 'Turn it on to see the buses near you, or use the map to pick an area.', A('locon', '', 'bt', 'Allow location') + A('area', '', 'bt q', 'Use the map instead'))
      : near.error ? emp('Could not load buses', near.error, A('retryNear', '', 'bt', 'Try again'))
      : !live.length && (near.loading || (!jp && Date.now() - near.since < 5000)) ? loading(4)
      : jp ? (live.length ? live.slice(0, 50).map((b, i) => row({ a: 'jbus', v: b.key, k: 'j' + b.key, i, lead: bd(b.no, b.tag), title: esc(b.to || b.name || 'Route ' + b.no), sub: `${dot()}${esc(b.vNo)}`, right: `<span class="m">${b.d < 950 ? Math.round(b.d / 10) * 10 + ' m' : (b.d / 1000).toFixed(1) + ' km'}</span>` })).join('') : emp('No buses nearby', `Nothing is running within ${near.anchor ? 'this area' : km} right now.`, near.radius < 2000 && !near.anchor ? A('rad', 2000, 'bt', 'Look within 2 km') : ''))
      : (live.length ? live.slice(0, 3).map(nearRow).join('') + trains + live.slice(3).map((r, i) => nearRow(r, i + 6)).join('')
        : emp('No buses nearby', `Nothing is running within ${km} right now.`, near.radius < 2000 ? A('rad', 2000, 'bt', 'Look within 2 km') : '') + trains) +
        (quiet ? `<div class="m" style="padding:12px 0">${quiet} more route${quiet > 1 ? 's' : ''} here with no live bus right now.</div>` : ''),
  };
}

// ---------- a stop ----------
async function loadStop(c) {
  c.loading = true; c.error = ''; c.groups = null; render();
  try {
    const g = await E.nearby(c.stop, 300);
    c.groups = g.filter(x => x.stop.name === c.stop.name);
  } catch { c.error = 'Check your connection and try again.'; }
  c.loading = false; render();
}
function stopView(c) {
  const s = c.stop, rows = c.groups ? E.rowsFor(c.groups, me.pos || s) : [];
  const all = rows.flatMap(r => r.arrivals.slice(0, 3).map(a => ({ r, a }))).sort((x, y) => x.a.eta - y.a.eta);
  const on = [...new Map(all.filter(e => e.a.bus).map(e => [e.a.key, e])).values()].slice(0, 8);
  c.rows = rows;
  const meta = [me.pos && E.dist(me.pos, s) < 60e3 ? `${E.minsOf(E.walkSecs(me.pos, s))} min walk` : '', rows.length ? `${rows.length} route${rows.length > 1 ? 's stop' : ' stops'} here` : ''].filter(Boolean).join(', ') || 'Live';
  return {
    refs: (c.groups || []).flatMap(g => g.ids.flatMap(id => ['routes:' + id, `etas:${s.id}:${id}`, `etas:${g.stop.id}:${id}`])),
    scene: { key: `stop${s.id}${!on.length}`, fit: [s, ...(me.pos && E.dist(me.pos, s) < 4000 ? [me.pos] : []), ...on.slice(0, 2).map(e => e.a.bus)], pin: s, buses: on.map(e => sBus(e.a.bus, e.r.no, e.r.tag)) },
    top: back(barT(esc(s.name))),
    head: `<div class="tt">${esc(s.name)}</div><div class="m">${dot()}${meta}</div>`,
    body: c.loading && !all.length ? loading(4) : c.error ? emp('Could not load this stop', c.error, A('retryStop', '', 'bt', 'Try again'))
      : !all.length ? emp('Nothing coming', 'No live bus is heading to this stop right now.')
      : all.map(({ r, a }, i) => row({ a: 'stopRow', v: rowKey(r) + '~' + a.key, k: 's' + s.id + r.no + a.key, i, lead: bd(r.no, r.tag), title: esc(r.to), sub: esc(a.bus?.vNo || ''), right: num(a.eta) })).join(''),
  };
}

// ---------- a route ----------
async function loadRoute(c) {
  c.error = ''; c.opened ??= Date.now(); render();
  try {
    const r = c.r = await E.route(c.id);
    c.ids = [c.id];
    c.stop = r.stops.find(s => s.id === c.stopId) || (me.pos && nearestOn(r, me.pos, 3000)) || null;
    render();
    E.routeIds(r).then(ids => { c.ids = ids; soon(); }).catch(() => {});
    E.backOf(r).then(b => { c.back = b; soon(); }).catch(() => {});
  } catch { c.error = 'Check your connection and try again.'; render(); }
}
function nearestOn(r, p, within) {
  let best = null, m = within;
  for (const s of r.stops.slice(0, -1)) { const d = E.dist(p, s); if (d < m) { m = d; best = s; } }
  return best;
}
const ageOf = b => Math.max(0, Math.round((Date.now() - b.ts) / 1000));
/** The part of a line between two points, by nearest vertices. */
function slice(pts, a, b) {
  const at = p => { let k = 0, m = 1e12; pts.forEach((q, i) => { const d = (q[0] - p.lat) ** 2 + (q[1] - p.lon) ** 2; if (d < m) { m = d; k = i; } }); return k; };
  const i = at(a), j = at(b);
  return j > i ? [[a.lat, a.lon], ...pts.slice(i + 1, j), [b.lat, b.lon]] : [];
}
function railStop({ a, v, name, note = '', mine, passed, color, vehicle = '', right = '', k }) {
  return `<button data-a="${a}" data-v="${esc(v)}" ${k ? `data-k="${esc(k)}"` : ''} class="${mine ? 'me' : ''} ${vehicle ? 'hb' : ''} ${passed ? 'ps' : ''} ${note ? 'nt' : ''}" style="--k:${color}"><span class="g"><span class="el" style="display:block">${esc(name)}</span>${note ? `<span class="m el" style="display:block;font-weight:400">${note}</span>` : ''}</span>${vehicle}${right}</button>`;
}
/** Buses that went quiet are only counted when no other waits: they may have left. */
function waitNote(w, at = '') {
  const here = w.filter(x => !x.quiet), l = here.length ? here : w, b = l[0].bus;
  if (at) return `${l.length} bus${l.length > 1 ? 'es' : ''} ${here.length ? 'waiting' : 'last seen'} at ${esc(at)}`;
  return l.length > 1 ? `${l.length} buses ${here.length ? 'waiting' : 'last seen'} here` : esc(b.vNo) + (here.length ? ' waiting here' : `, last seen here ${E.minsOf(ageOf(b))} min ago`);
}
function routeView(c) {
  const r = c.r, no = r?.no || c.no, tag = r?.tag || c.tag || 'ordinary', fav = favList().includes(no);
  const top = back(`${no ? bd(no, tag, 1) : ''}${barT(esc(r?.to || c.to))}${r ? A('rev', '', 'ib spin', ic('swap'), `aria-label="Other direction" style="--turn:${c.turn || 0}"`) + A('fav', no, 'ib', ic('star', fav ? 'full' : ''), `aria-label="${fav ? 'Remove' : 'Save'} route ${esc(no)}" aria-pressed="${fav}" style="color:${fav ? '#f0c93a' : 'inherit'}"`) : ''}`);
  if (!r) return { scene: {}, top, head: '', body: c.error ? emp('Could not load this route', c.error, A('retryRoute', '', 'bt', 'Try again')) : loading(5, tag) };

  const stop = c.stop, si = stop ? r.idx.get(stop.id) : -1, on = E.busesOnRoute(r, c.ids), buses = on.map(x => x.bus), nexts = new Map(on.map(x => [x.bus, x.next])), next = b => nexts.get(b) ?? 0;
  const arr = stop ? E.arrivalsAt(stop.id, c.ids).filter(a => !a.bus || (r.idx.get(a.bus.nextStop) ?? 0) <= si) : [];
  c.arr = arr;
  const f = c.key ? buses.find(b => b.key === c.key) : null, mine = f && arr.find(a => a.key === c.key);
  const ni = f ? next(f) : 0, passed = !!f && si >= 0 && ni > si, stale = !!f && E.fresh(f.ts) !== 'live', lost = !!c.key && !f;
  const refs = c.ids.flatMap(id => ['routes:' + id, ...(stop ? [`etas:${stop.id}:${id}`] : [])]);
  if (c.back) refs.push(...c.back.ids.filter(id => !c.ids.includes(id)).map(id => 'routes:' + id));
  if (f) for (const s of r.stops.slice(ni, ni + 10)) refs.push(`etas:${s.id}:${f.routeId}`);
  const shape = r.shape.length > 1 ? r.shape : r.stops.map(s => [s.lat, s.lon]);
  const tracked = E.tracked.find(t => t.no === no && t.stop.id === stop?.id && (!f || t.key === f.key));
  const title = f ? passed ? 'This bus has left your stop' : stale ? 'This bus went silent' : !mine ? `Following ${esc(f.vNo)}` : mine.eta < 45 ? `At ${esc(stop.name)} now` : `${E.minsOf(mine.eta)} min to ${esc(stop.name)}`
    : lost ? (Date.now() - c.opened < 6000 ? 'Finding your bus' : 'This bus is out of contact')
    : !stop ? `${buses.length || 'No'} live bus${buses.length === 1 ? '' : 'es'} on this route` : arr.length ? `${arr.length} bus${arr.length > 1 ? 'es' : ''} coming to ${esc(stop.name)}` : `No live bus to ${esc(stop.name)}`;
  const age = f ? ageOf(f) : 0, from = c.all ? 0 : Math.max(0, f ? ni - 1 : si < 0 ? 0 : si - 9);
  const at = {}, wait = c.wait = f ? [] : E.waitingAtStart(r, c.ids, c.back);
  for (const b of [...buses].reverse()) if (!f || b === f) at[next(b)] = b;
  const silent = buses.filter(b => E.fresh(b.ts) !== 'live').length, col = `var(--${tag})`;
  const leg = f && stop && !passed ? slice(shape, f, stop) : [];
  const rail = (silent && !f ? `<div class="m" style="padding-bottom:8px">${silent} bus${silent > 1 ? 'es' : ''} went silent and ${silent > 1 ? 'are' : 'is'} shown faded.</div>` : '') +
    (from && wait.length ? `<div class="m" style="padding-bottom:4px">${waitNote(wait, r.stops[0].name)}</div>` : '') +
    (from ? A('all', '', 'm more', `Show ${from} earlier stop${from > 1 ? 's' : ''}`) : '') +
    `<div class="rl">${r.stops.map((s, i) => {
      if (i < from) return '';
      const b = at[i], isMe = i === si, gone = !!f && i < ni, e = f ? (stale ? null : E.etaOf(s.id, f.routeId, f.key)) : isMe ? arr[0]?.eta : null, old = b && E.fresh(b.ts) !== 'live';
      const w = i ? [] : wait;
      return railStop({ a: 'setstop', v: s.id, k: 'r' + i, name: s.name, mine: isMe, passed: gone, color: gone || (si >= 0 && i > si) ? '#3a3a3a' : col,
        note: [isMe ? 'Your stop' : b && !f ? esc(b.vNo) + (old ? `, last seen ${E.minsOf(ageOf(b))} min ago` : '') : '', w.length ? waitNote(w) : ''].filter(Boolean).join(', '),
        vehicle: b || w.length ? veh('bus', tag, 's', 1.25, `opacity:${(b ? old : w.every(x => x.quiet)) ? .4 : 1}`) : '',
        right: gone ? '<span class="m">passed</span>' : e == null || e < 0 ? '' : num(e, isMe ? 'lv' : '', false, 'sm') });
    }).join('')}</div>`;
  const canTrack = stop && arr.length && E.has('track');
  return {
    refs,
    scene: { key: `rt${r.id}${stop?.id}${c.key || ''}${!f && !buses.length}`, stops: r.stops, pin: stop,
      fit: [...(stop ? [stop] : r.stops), ...(f ? [f] : arr.slice(0, 2).map(a => a.bus).filter(Boolean))],
      lines: [{ pts: shape, color: HEX[tag], o: f ? .3 : .75 }, ...(leg.length > 1 ? [{ pts: leg, color: HEX[tag], w: 6 }] : [])],
      buses: [...buses.map(b => sBus(b, b.key === c.key ? no : '', tag, { selected: b.key === c.key, faded: E.fresh(b.ts) !== 'live' || (!!f && b !== f) })), ...wait.map(w => sBus(w.bus, '', tag))] },
    top,
    head: c.tt ? `<div class="tt">${esc(no)} timetable</div><div class="m">Scheduled, not live</div><div class="hr">${A('tt', '', 'ch', veh('bus', tag, 's', .9) + 'Back to live buses')}</div>`
      : `<div class="tt">${title}</div><div class="m el">${f ? `${dot(!stale)}${esc(f.vNo)}, ${stale ? `last seen ${E.minsOf(age)} min ago` : f.halted ? 'stopped' : age < 5 ? 'updated now' : `updated ${age} sec ago`}` : `From ${esc(r.from)}. Tap a stop to change yours.`}</div>
      <div class="f hr"><div class="chips g">${chip('pickbus', '', 'All', !c.key)}${arr.slice(0, 6).map(a => chip('pickbus', a.key, a.eta < 45 ? 'Now' : E.minsOf(a.eta) + ' min', a.key === c.key)).join('')}</div>${E.has('timetable') ? A('tt', 1, 'ch ttb', ic('clock', 's') + 'Timetable') : ''}</div>`,
    body: c.tt ? ttBody(c) : rail,
    cta: c.tt || !E.has('track') ? '' : tracked ? A('tab', 'track', 'bt q', 'Tracking this bus')
      : rideButton(!stop ? 'Pick your stop to track' : !f || passed || stale ? 'Track the next bus' : `Track to ${stop.name.length > 19 ? 'your stop' : stop.name}`, { act: 'track', tag, disabled: !canTrack }),
  };
}

// ---------- timetable ----------
const mm = m => clock((((m % 1440) + 1440) % 1440) * 60);
async function loadTT(c, key) {
  c.ttd = 'loading'; render();
  c.ttd = await E.timetableFor(c.r, c.stop, key).catch(() => null);
  render();
}
function ttBody(c) {
  const t = c.ttd;
  if (t === 'loading') return loading(4, c.r.tag);
  if (!t?.times?.length) return emp('No published times', 'BMTC lists no times for this route at your stop.');
  const by = {}, nx = t.next[0];
  const day = m => ((m % 1440) - 180 + 1440) % 1440, now = day(Math.floor(E.istNow() / 60));
  for (const m of t.times) (by[Math.floor((m % 1440) / 60)] ??= []).push(m % 1440);
  const hours = Object.keys(by).map(Number).sort((a, b) => day(a * 60) - day(b * 60));
  const fact = (k, v, cl = '') => `<div><div class="m">${k}</div><b class="n sm ${cl}">${v}</b></div>`;
  return `<div class="facts f sp">${fact('First', mm(t.times[0]))}${fact('Last', mm(t.times.at(-1)))}${fact('Next three', t.next.length ? t.next.slice(0, 3).map(mm).join(' ') : 'Tomorrow', 'lv')}</div>
    <div class="m" style="padding-bottom:12px">Times at ${esc(t.stopName)}${t.every ? `. About every ${t.every} min around now.` : ''}</div>
    <div class="grid">${hours.map(h => `<b>${String(h).padStart(2, '0')}</b><span>${by[h].map(m => `<i class="${m === nx % 1440 ? 'nx' : day(m) < now ? 'past' : ''}">${String(m % 60).padStart(2, '0')}</i>`).join('')}</span>`).join('')}</div>
    ${t.variants?.length ? `<div class="sec">Other ${esc(c.r.no)} services</div>${t.variants.slice(0, 12).map(v => row({ a: 'ttkey', v: v.key, lead: bd(E.routeNo(v.name), c.r.tag), title: esc(v.to), sub: `From ${esc(v.from)}`, right: `<span class="m">${v.trips} a day</span>` })).join('')}` : ''}
    <div class="m" style="padding:14px 0">Some routes list fewer trips than actually run.</div>`;
}

// ---------- metro ----------
function stationView(c) {
  if (!E.metro.ready) return { scene: { metro: true }, top: back(barT('Metro')), head: '', body: loading(4, 'ordinary') };
  const s = E.stations().find(x => x.id === c.id), d = E.departures(c.id, 3), walk = me.pos && E.dist(me.pos, s) < 60e3 ? E.walkSecs(me.pos, s) : null, now = E.istNow();
  const next = d.flatMap(x => E.departures(c.id, 12).filter(y => y.line === x.line && y.to === x.to).flatMap(y => y.at)).filter(t => t - now >= (walk || 0) + 240).sort((a, b) => a - b)[0];
  c.next = next; c.walk = walk || 0; c.s = s;
  E.ridership().then(t => { if (t !== ride0) { ride0 = t; soon(); } }).catch(() => {});
  return {
    scene: { key: 'stn' + c.id, fit: [s, ...(me.pos && E.dist(me.pos, s) < 6000 ? [me.pos] : [])], metro: true, metroO: .95 },
    top: back(barT(esc(s.name) + ' metro')),
    head: `<div class="tt">${esc(s.name)}</div><div class="m">${walk == null ? '' : E.minsOf(walk) + ' min walk. '}Times are scheduled, not live.</div>`,
    body: d.map(x => row({ lead: bdM(x.line), title: esc(x.to), sub: x.at.length ? x.at.map(clock).join(', ') : 'No more trains today', right: x.at.length ? num(x.at[0] - now, '') : '' })).join('') +
      `<div class="btns">${A('remind', '', 'bt q', ic('bell', 's') + 'Remind me for the next train', next ? '' : 'disabled')}${A('planHere', '', 'bt', 'Plan a trip here')}</div>${ride0 ? `<div class="m" style="text-align:center">${esc(ride0)}</div>` : ''}`,
  };
}
let ride0 = null;
function trainView(c) {
  const t = E.metro.ready && E.train(c.id);
  if (!t) return { scene: { key: 'train0', metro: true }, top: back(barT('Metro')), head: '', body: E.metro.ready ? emp('This train has finished', 'It reached the end of the line.', A('back', '', 'bt', 'Back')) : loading(4) };
  const st = new Map(E.stations().map(s => [s.id, s])), now = E.istNow();
  const mine = me.pos && t.stops.map(s => s.id).sort((a, b) => E.dist(me.pos, st.get(a)) - E.dist(me.pos, st.get(b)))[0], from = Math.max(0, t.next - 1);
  return {
    scene: { key: 'train' + c.id, fit: [{ lat: t.lat, lon: t.lon }, ...(me.pos && E.dist(me.pos, t) < 15e3 ? [me.pos] : [])], metro: true, metroLines: [t.line], trainId: c.id },
    top: back(bdM(t.line, 1) + barT(esc(t.to))),
    head: `<div class="tt">Next stop ${esc(t.stops[t.next].name)}</div><div class="m">Placed by the timetable, not live</div>`,
    body: `<div class="rl">${t.stops.map((s, i) => i < from ? '' : railStop({ a: 'stn', v: s.id, k: 'm' + s.id, name: s.name, note: s.id === mine ? 'Nearest to you' : '', mine: s.id === mine, passed: i < t.next, color: i < t.next ? '#3a3a3a' : metroC(t.line),
      vehicle: i === t.next ? veh('metro', t.line, 's', 1) : '', right: i < t.next || s.at < now - 60 ? '' : `<span class="n sm ${s.id === mine ? 'lv' : ''}">${clock(s.at)}</span>` })).join('')}</div>`,
  };
}

// ---------- plan a trip ----------
const ME = () => me.pos && { ...me.pos, name: 'My location', me: true };
const ps = planner.state;
const HEX = { ordinary: '#3d63e0', feeder: '#c2741a', ac: '#0f8577', airport: '#c93c30', Purple: '#9b5de5', Green: '#23843d', Yellow: '#8f7000', Pink: '#c2477f' };
function plan(patch) {
  if ('to' in patch && patch.to && !('from' in patch) && (!ps.from || ps.from.me)) patch.from = ME() || null;
  if (!('to' in patch) && !('from' in patch) && !ps.from) patch.from = ME() || null;
  planner.set(patch);
  soon();
}
function setTo(p) { remember(p); plan({ to: p }); goTab('plan'); }
function remember(p) { if (!p.me) E.save({ recents: [p, ...saved.recents.filter(r => r.name !== p.name)].slice(0, 8) }); }
const segC = g => HEX[g.t === 'metro' ? g.line : g.tag], segN = g => g.t === 'metro' ? g.line : g.no;
const pts2 = w => w.points?.length > 1 ? w.points : [[w.from.lat, w.from.lon], [w.to.lat, w.to.lon]];
function tripScene(o, key) {
  const from = ps.from, to = ps.to;
  if (!o) return { key, fit: [from, to].filter(Boolean), end: to, start: from && !from.me ? from : null };
  const lines = o.segs.flatMap(g => { const l = { pts: g.points?.length > 1 ? g.points : [[(g.board || g.from).lat, (g.board || g.from).lon], [(g.alight || g.to).lat, (g.alight || g.to).lon]], color: segC(g), w: g.t === 'metro' ? 8 : 6 }; return g.t === 'metro' ? [l, { ...l, color: '#ffffff', w: 2 }] : [l]; }); // a white core marks rails
  const first = o.segs[0], metro = o.segs.filter(g => g.t === 'metro');
  return {
    key: key + o.key, end: to, start: from && !from.me ? from : null, pin: first.board || first.from,
    fit: [from, o.partial ? null : to, ...o.segs.flatMap(g => [g.board || g.from, g.alight || g.to])].filter(Boolean),
    lines: [...lines, ...o.walks.filter(w => w && E.dist(w.from, w.to) > 25).map(w => ({ pts: pts2(w), color: w.hail ? HAIL : '#b9c6ff', w: 4, dash: 1 }))],
    metro: !!metro.length, stationIds: metro.flatMap(g => [g.from.id, g.to.id]),
    buses: o.segs.filter(liveOf).map(g => sBus(liveOf(g), g.no, g.tag)),
  };
}
const HAIL = '#f0c93a', HAILS = { bike: 'Bike', auto: 'Auto' };
const hailText = h => `${h.km.toFixed(1)} km, about ${E.minsOf(h.ride)} min and ${E.minsOf(h.wait)} min for the rider to come`;
const hailFare = h => `about ₹${h.fare} (₹${h.low} to ₹${h.high})`;
// Rapido's booking page and Uber's site take both places from the link. Neither tells a website its price.
function hailLinks(h, from, to) {
  const at = p => `${p.lat.toFixed(4)},${p.lon.toFixed(4)}`, u = p => encodeURIComponent(JSON.stringify({ latitude: p.lat, longitude: p.lon, addressLine1: p.name }));
  const link = (href, name, q) => `<a class="bt ${q}" href="${esc(href)}" target="_blank" rel="noopener noreferrer">${name}</a>`;
  return `<div class="m">${hailFare(h)[0].toUpperCase() + hailFare(h).slice(1)}. The app sets the price.</div><div class="btns hl">${link(`https://m.rapido.bike/unup-home/seo/${at(from)}/${at(to)}?version=v3`, 'Rapido', '')}${link(`https://m.uber.com/looking?pickup=${u(from)}&drop%5B0%5D=${u(to)}`, 'Uber', 'q')}</div>`;
}
let showWhole = false;
const wholeRow = h => h ? row({ a: 'whole', lead: ic('bike'), title: `${HAILS[h.kind]} all the way`, sub: `${h.km.toFixed(1)} km, ${hailFare(h)}`, right: tripMins(h.secs, 'md') }) + (showWhole ? hailLinks(h, ps.from, ps.to) : '') : '';
const wBar = w => w.hail ? `<i style="flex:${Math.max(4, w.secs / 60)};--c:${HAIL};color:#111;min-width:44px">${HAILS[w.hail.kind]}</i>` : `<i class="w" style="flex:${Math.max(1, w.secs / 60)}">${w.secs > 240 ? E.minsOf(w.secs) : ''}</i>`;
const liveOf = g => g.t === 'bus' && (g.live || g.missed?.bus);
const missedText = g => `${esc(g.missed.bus.vNo)} is live, but gets to ${esc(g.board.name)} at ${clock(g.missed.at)}, ${E.minsOf(g.missed.by)} min before you`;
const SERVICE = { ac: 'AC', airport: 'AC, airport', feeder: 'Metro feeder', ordinary: '' };
function tripFacts(o) {
  const l = [o.fare != null ? `${o.about ? 'about ' : ''}₹${o.fare}` : '', `${E.minsOf(o.walk)} min walk`, ...o.walks.filter(w => w?.hail).map(w => `${w.hail.km.toFixed(1)} km by ${w.hail.kind}`), o.segs.length > 1 ? `${o.segs.length - 1} change${o.segs.length > 2 ? 's' : ''}` : '', ...new Set(o.segs.map(g => g.t === 'bus' ? SERVICE[g.tag] : 'metro scheduled').filter(Boolean))];
  return l.filter(Boolean).join(' · ');
}
function tripCard(o, i) {
  const ok = !o.noBus && o.arrive != null && !o.partial, best = i === 0, [ec, es] = ent('o' + o.key, i);
  const when = o.missed ? `Just missed ${esc(o.missed.vNo || 'the bus')}` : o.late ? 'Gets there too late' : ps.when.mode !== 'now' ? `Leave at ${clock(E.istNow() + o.leaveIn)}` : leaveText(o.leaveIn ?? 0);
  return `<button class="trip ${ec}" style="${es}" data-k="${esc(o.key)}" data-a="trip" data-v="${esc(o.key)}"><div class="f sp"><div class="g"><div class="${best && ok ? 'tt' : 'ti'} el">${o.partial ? `Ends ${(o.remainingM / 1000).toFixed(1)} km short` : ok ? 'Arrive ' + clock(o.arrive) : `${esc(segN(o.segs[0]))}, no bus right now`}</div>
    <div class="${!ok ? 'm' : o.missed || o.late || o.leaveIn < 90 ? 'wn' : best ? 'lv' : 'm'}" style="font-size:15px;font-weight:500">${o.partial ? esc((o.segs.at(-1).alight || o.segs.at(-1).to).name) : ok || o.missed ? when : o.settled ? (o.segs[0].missed ? missedText(o.segs[0]) : 'Nothing live you can catch') : 'Looking for live buses'}</div></div>
    <div class="r">${ok ? tripMins(o.secs, best ? '' : 'md') : ''}</div></div>
    <div class="legs unroll">${wBar(o.walks[0])}${o.segs.map((g, k) => `${k ? `<i class="w" style="flex:${Math.max(1, o.walks[k].secs / 60)}"></i>` : ''}<i style="flex:${Math.max(4, ((g.arr ?? 900) - (g.dep ?? 0)) / 60)};--c:${segC(g)};min-width:${segN(g).length * 8 + 10}px">${esc(segN(g))}</i>`).join('')}${o.walks.at(-1) ? wBar(o.walks.at(-1)) : ''}</div>
    <div class="m el">${tripFacts(o)}</div></button>`;
}
let showIdle = false;
function planView() {
  const { from, to, when } = ps, all = to ? planner.options() : [];
  const od = `<div class="od"><div>${A('search', 'from', 'fld', `<i></i><span class="el" ${from || me.pos ? '' : 'style="color:var(--mut)"'}>${esc(from?.name || (me.pos ? 'My location' : 'Starting from?'))}</span>`)}${A('search', 'to', 'fld', `<i></i><span class="el" style="color:${to ? '' : 'var(--mut)'}">${to ? esc(to.name) : 'Where to?'}</span>`)}</div>${A('flip', '', 'ib spin', ic('swap'), `aria-label="Swap start and destination" style="--turn:${flips}" ${to ? '' : 'disabled'}`)}</div>`;
  if (!to) {
    const pl = (k, n) => row({ a: saved[k] ? 'goHome' : 'search', v: k, lead: ic(k), title: n, sub: saved[k] ? esc(saved[k].name) : 'Tap to set', right: go });
    return { scene: { key: 'plan0', fit: me.pos ? [me.pos] : [CENTRE.bengaluru] }, top: od, head: '<div class="tt">Where are you going?</div>',
      body: pl('home', 'Home') + pl('work', 'Work') + saved.recents.slice(0, 6).map(placeRow('recent')).join('') + (saved.recents.length ? '' : `<div class="btns">${A('search', 'to', 'bt', 'Search for a place')}</div>`) };
  }
  const full = all.filter(o => !o.partial), part = all.filter(o => o.partial), ok = full.filter(o => !o.noBus || o.missed), idle = full.filter(o => o.noBus && !o.missed);
  const settled = all.every(o => o.settled), shown = settled && ok.length ? ok : full;
  const w = when.mode === 'now' ? 'Leave now' : `${when.mode === 'by' ? 'Arrive by' : 'Leave'} ${clock(when.ms)}`;
  return {
    scene: tripScene(shown[0], 'plan' + from?.lat + to.lat), top: od,
    head: `<div class="chips">${chip('when', '', ic('clock', 's') + w, when.mode !== 'now')}${chip('wm', '', 'Metro', saved.metro)}${chip('two', '', '2 buses', saved.twoBus)}${chip('wmax', '', `Walk up to ${saved.walkMax} min`)}</div>${seg([['fast', 'Fastest'], ['walk', 'Less walking'], ['cheap', 'Cheapest']], ps.sort, 'sort')}`,
    body: !from ? emp('Where are you starting from?', 'Turn on location, or choose a place.', A('search', 'from', 'bt', 'Choose a start') + A('locon', '', 'bt q', 'Use my location'))
      : ps.status === 'loading' ? loading(3) : ps.status === 'error' ? emp('Could not plan this trip', 'Check your connection and try again.', A('replan', '', 'bt', 'Try again'))
      : !all.length ? emp('No way found', [!saved.metro && 'turning metro on', !saved.twoBus && 'allowing two buses', saved.walkMax < 25 && 'walking further'].filter(Boolean).length ? `Try ${[!saved.metro && 'turning metro on', !saved.twoBus && 'allowing two buses', saved.walkMax < 25 && 'walking further'].filter(Boolean).join(' or ')}.` : 'No bus or metro links these places.', saved.twoBus ? '' : A('two', '', 'bt', 'Include trips with two buses'))
      : `<div class="m sum">${dot()}${shown.length ? `${shown.length} way${shown.length === 1 ? '' : 's'} to get there` : `Nothing goes all the way${saved.twoBus ? '' : ' without two buses'}`}${ok[0]?.arrive != null ? `, best arrives ${clock(ok[0].arrive)}` : ''}${ps.night ? '. Few buses run at this hour.' : ''}</div>` + (shown.length || saved.twoBus ? '' : `<div class="btns">${A('two', '', 'bt', 'Include trips with two buses')}</div>`) + (planner.twoOnly ? '<div class="m">Nothing simpler can be caught right now, so these take two buses.</div>' : '') + shown.slice(0, 14).map(tripCard).join('') + wholeRow(planner.whole()) +
        (settled && ok.length && idle.length ? A('idle', '', 'm more', showIdle ? 'Hide trips with no bus right now' : `Show ${idle.length} more with no bus right now`) + (showIdle ? idle.slice(0, 12).map((o, i) => tripCard(o, i + 1)).join('') : '') : '') +
        (part.length ? `<div class="sec">Gets you closer</div>${part.slice(0, 5).map((o, i) => tripCard(o, i + 1)).join('')}` : ''),
  };
}
let flips = 0;
const dirs = p => `<a class="dir" href="https://www.google.com/maps/dir/?api=1&destination=${p.lat},${p.lon}&travelmode=walking" target="_blank" rel="noopener">${ic('loc', 's')}Directions</a>`;
function tripView(c) {
  const o = planner.get(c.key), top = back(barT(`To ${esc(ps.to?.name || '')}`));
  if (!o) return { scene: tripScene(null, 'trip'), top, head: '', body: emp('This trip is no longer available', 'The times have changed.', A('back', '', 'bt', 'See other trips')) };
  const ok = !o.noBus && o.arrive != null && !o.partial, now = E.istNow(), t0 = now + Math.max(0, o.leaveIn || 0);
  const step = (icon, color, t, b, at, x = '') => `<div class="step" ${color ? `style="--c:${color}"` : ''}>${ic(icon)}<div><div class="ti">${t}</div><div class="m">${b}</div>${x}</div><div class="m">${at ?? ''}</div></div>`;
  const S = o.segs, walkStep = (w, i) => {
    const last = i === S.length, n = last ? ps.to : S[i].board || S[i].from, a = i && !last && S[i].t === 'metro' && S[i - 1].t === 'metro';
    if (a) return step('walk', '', `Change at ${esc(n.name)}`, 'About 4 min');
    if (w.hail) return step('bike', HAIL, `${HAILS[w.hail.kind]} to ${esc(n.name)}${!last && S[i].t === 'metro' ? ' metro' : ''}`, `${hailText(w.hail)}.${last ? ` Book it when you are about ${E.minsOf(w.hail.wait)} min from ${esc((S.at(-1).alight || S.at(-1).to).name)}.` : ''}`,
      !i ? clock(t0) : ok ? '~' + clock(o.arrive - w.secs) : '', hailLinks(w.hail, w.from.name ? w.from : { ...w.from, name: ps.from.name }, n));
    if (o.partial && last) return step('flag', '', `Get off at ${esc((S.at(-1).alight || S.at(-1).to).name)}`, `${(o.remainingM / 1000).toFixed(1)} km from ${esc(ps.to.name)}. An auto can cover the rest.`, '', dirs(ps.to));
    if (i && !last && S[i].t === 'bus' && S[i - 1].t === 'bus' && S[i - 1].alight.id === S[i].board.id) return step('walk', '', `Change at ${esc(n.name)}`, 'Same stop');
    return step('walk', '', `Walk to ${esc(n.name)}${!last && S[i].t === 'metro' ? ' metro' : ''}`, `${E.minsOf(w.secs)} min`, !i ? clock(t0) : last && ok ? clock(o.arrive - w.secs) : '', dirs(n));
  };
  const rideStep = g => g.t === 'metro' ? step('metro', metroC(g.line), `${g.line} Line to ${esc(g.towards)}`, `${g.stops} stop${g.stops === 1 ? '' : 's'}, get off at ${esc(g.to.name)}. Scheduled.`, g.dep != null ? clock(g.dep) : '')
    : step('track', `var(--${g.tag})`, `${esc(g.no)} to ${esc(g.to || g.alight.name)}`, `${g.live ? `${dot()}${esc(g.live.vNo)}. ` : ''}${g.stops ? `${g.stops} stop${g.stops === 1 ? '' : 's'}, get` : 'Get'} off at ${esc(g.alight.name)}.${g.live ? '' : g.missed ? ` ${missedText(g)}.${g.dep != null ? g.tt ? ` The timetable has the next one at ${clock(g.dep)}.` : ` The one after is not live yet, so ${clock(g.dep)} is a guess.` : ''}` : g.tt ? ' From the timetable, not live yet.' : g.est ? ' No live bus yet, estimated.' : g.dep != null ? ' Scheduled.' : ' No live bus right now.'}`, g.dep != null ? (g.est && !g.tt ? '~' : '') + clock(g.dep) : '');
  const bus = S.find(g => g.t === 'bus' && g.live) || S.find(liveOf) || S.find(g => g.t === 'bus'), firstM = S[0].t === 'metro' && S[0].dep != null;
  c.bus = bus; c.m = firstM && { at: S[0].dep, walk: o.walks[0].secs, name: S[0].from.name };
  return {
    scene: tripScene(o, 'trip'), top,
    head: `<div class="f sp" style="align-items:flex-start"><div class="g"><div class="tt">${o.partial ? 'Gets you closer' : ok ? 'Arrive ' + clock(o.arrive) : 'No bus right now'}</div>${ok ? `<div class="${o.leaveIn < 90 ? 'wn' : 'lv'}" style="font-weight:500">${ps.when.mode === 'now' ? leaveText(o.leaveIn ?? 0) : `Leave at ${clock(now + o.leaveIn)}`}</div>` : ''}</div><div class="r">${ok ? tripMins(o.secs) : ''}</div></div><div class="m">${tripFacts(o)}</div>`,
    body: o.walks.map((w, i) => walkStep(w, i) + (S[i] ? rideStep(S[i]) : '')).join('') + (o.partial ? '' : step('flag', '', esc(ps.to.name), 'You are there', ok ? clock(o.arrive) : '')),
    cta: bus && liveOf(bus) ? rideButton(`Track ${bus.no}`, { act: 'trackTrip', tag: bus.tag }) + (firstM ? A('remindTrip', '', 'bt q', ic('bell', 's') + 'Remind me to leave') : '')
      : firstM ? rideButton('Remind me to leave', { act: 'remindTrip', tag: S[0].line, kind: 'metro' })
      : rideButton(o.settled || ps.when.mode !== 'now' ? 'No live bus to track yet' : 'Looking for the bus', { act: 'trackTrip', tag: bus?.tag || 'ordinary', disabled: true }),
  };
}

// ---------- routes and tracking tabs ----------
const favs = new Map(), favKey = () => jaipur() ? 'routesJaipur' : 'routes', favList = () => saved[favKey()] || [];
function favRows() {
  return favList().map(no => {
    if (!favs.has(no)) { favs.set(no, null); E.searchRoutes(no).then(l => { favs.set(no, l.filter(r => r.no === no || r.name === no).slice(0, 2)); soon(); }).catch(() => favs.delete(no)); }
    const l = favs.get(no);
    if (!l?.length) return row({ lead: bd(no, E.tagOf(no, [])), title: l ? 'Not found' : 'Loading' });
    return l.map(r => {
      const b = [...E.busesOf([r.id]).values()].filter(x => E.fresh(x.ts) === 'live').length;
      return row({ a: 'route', v: r.id, lead: bd(r.no, r.tag), title: esc(r.to), sub: `From ${esc(r.from)}`, right: `<span class="m">${jaipur() ? go : b ? `${dot()}${b} live` : 'No bus'}</span>` });
    }).join('');
  }).join('');
}
const large = t => `<div class="f sp" style="margin-bottom:14px"><h1 class="lt">${t}</h1>${A('page', 'settings', 'ib', ic('gear'), 'aria-label="Settings"')}</div>`;
function routesView() {
  const nearRows = near.groups && near.at ? E.rowsFor(near.groups, near.at).filter(r => r.arrivals.length && r.walk <= 975 && !favList().includes(r.no)).slice(0, wide() ? 10 : 5) : [];
  near.rows = nearRows;
  return {
    refs: favList().flatMap(no => (favs.get(no) || []).map(r => 'routes:' + r.id)),
    scene: { ...nearbyScene(), key: 'routes' },
    full: large('Routes') + A('page', 'rsearch', 'field', ic('find', 's') + `<span class="m" style="font-size:17px">${jaipur() ? 'Route number or place' : 'Route number, like 500-D'}</span>`) +
      `<div class="sec">Saved</div>${favRows() || '<div class="m" style="padding:10px 0">Tap the star on a route to save it.</div>'}` +
      (jaipur() ? '' : `<div class="sec">Near you</div>${nearRows.map(nearRow).join('') || `<div class="m" style="padding:10px 0">${near.loading ? 'Finding routes near you' : 'No live buses near you.'}</div>`}
      <div class="sec">Timetables</div>${row({ a: 'page', v: 'ttab', lead: ic('clock'), title: 'Between two places', sub: 'Every bus between them, all day', right: go })}${row({ a: 'page', v: 'nightp', lead: ic('moon'), title: 'Night buses', sub: 'Leaving between 23:00 and 04:00', right: go })}`),
  };
}
const nearbyScene = () => { const { rows, stops } = near, s = nearbyView().scene; near.rows = rows; near.stops = stops; return s; };
function trackedCard(t) {
  const s = t.state, gone = s.status === 'gone', none = s.status === 'none', look = s.status === 'looking' || s.eta == null, old = s.stale, st = t.stop;
  const walk = me.pos ? E.walkSecs(me.pos, st) : null, lv = look || none || gone || old || walk == null || walk > 2700 ? null : Math.round((s.eta - walk) / 60);
  const line = gone ? `Left ${esc(st.name)}` : none ? `No live bus to ${esc(st.name)} right now` : look ? 'Looking for the bus' : old ? `Not live, last seen ${E.minsOf(s.age)} min ago`
    : s.eta < 45 ? `At ${esc(st.name)}` : [s.away != null ? (s.away < 1 ? 'Next stop is yours' : `${s.away} stop${s.away > 1 ? 's' : ''} away`) : '', esc(s.vNo || '')].filter(Boolean).join(', ');
  return `<div class="card ${t.folding ? 'fold' : ''}" data-k="${esc(t.id)}">${A('openT', t.id, 'scb', street({ id: t.id, street: t.street, tag: none ? '' : t.tag, eta: gone ? 0 : s.eta ?? 900 }), `aria-label="Open ${esc(t.no)} on the map"`)}<div class="cb"><div class="f">${bd(t.no, t.tag)}<div class="g"><div class="ti el">${esc(t.to)}</div><div class="m el">${dot(!old && !none && !gone)}${line}</div></div>${gone ? '<span class="m">Gone</span>' : none || look ? '' : num(s.eta, old ? 'm' : 'lv')}</div>
    <div class="f" style="margin-top:12px"><span class="g ${lv != null && lv < 1 ? 'wn' : 'lv'}" style="font-weight:600;line-height:1.2">${lv == null ? '' : lv < 1 ? 'Leave now' : `Leave in ${lv} min`}</span>${A('alert', t.id, 'bt q sm', `${ic('bell', 's')}${t.alertMins} min`, `aria-label="Alert ${t.alertMins} min before"`)}${A('untrack', t.id, 'bt q sm', 'Stop')}</div></div></div>`;
}
function trackingView() {
  const l = E.tracked.slice().reverse();
  const bus = t => E.busesOf(t.ids).get(t.key);
  return {
    scene: l.length ? { key: 'track' + l.map(t => t.id + !!bus(t)).join(), fit: l.flatMap(t => [t.stop, bus(t)]).filter(Boolean), stops: l.map(t => t.stop), pin: l[0].stop,
      lines: l.map(t => ({ pts: shapeOf(t.ids[0]) || [], color: HEX[t.tag], o: .55 })).filter(x => x.pts.length > 1), buses: l.map(t => bus(t) && sBus(bus(t), t.no, t.tag)).filter(Boolean) } : { ...nearbyScene(), key: 'track0' },
    full: large('Tracking') + (l.length ? l.map(trackedCard).join('') + `<div class="m" style="text-align:center;padding:2px 20px">${l.length} of 5. Keep this page open to get the alerts.</div>`
      : `<div class="card" data-k="none">${street({ id: 'none', h: 80, clouds: 14 })}<div class="cb" style="display:grid;gap:8px"><div class="tt">No buses tracked yet</div><div class="s">Pick a bus and tap Track. It drives into this street as it gets closer, and you get an alert before it arrives.</div><div style="margin-top:8px">${rideButton('Find a bus near me', { act: 'findBus' })}</div></div></div>`),
  };
}

// ---------- pages over a tab ----------
let tto = { from: null, to: null, data: null, seq: 0 }, nights = null, found = { places: [], routes: [], busy: false, error: '' }, foundT, foundSeq = 0;
const head = (t, below = '') => `<div class="f">${A('back', '', 'ib', ic('back'), 'aria-label="Back"')}${t}</div>${below}`;
const PICK = { to: 'Where to?', from: 'Starting from?', home: 'Where is home?', work: 'Where is work?', ttTo: 'To where?', ttFrom: 'From where?' };
const field = (hint, caps) => `<label class="field g">${ic('find', 's')}<input id="q" type="search" placeholder="${hint}" aria-label="${hint}" autocomplete="off" autocorrect="off" spellcheck="false" enterkeyhint="search" autocapitalize="${caps ? 'characters' : 'words'}"></label>`;
const placeRow = kind => (p, i) => row({ a: 'place', v: `${kind}:${i}`, lead: kind === 'recent' ? ic('clock') : placeIcon(p), title: esc(p.name), sub: esc(p.detail || ''), right: me.pos && E.dist(me.pos, p) < 100e3 ? `<span class="m">${(E.dist(me.pos, p) / 1000).toFixed(1)} km</span>` : '' });
const routeRow = r => row({ a: 'route', v: r.id, lead: bd(r.no, r.tag), title: esc(r.to), sub: `From ${esc(r.from)}`, right: go });
const routeLike = s => /^(\d|v-|vv|kia|mf|g-|kbs)/i.test(s);
function search() {
  clearTimeout(foundT);
  const s = q.trim(), n = ++foundSeq, pg = page();
  found = { ...found, busy: !!s, error: '' };
  if (!s) { found = { places: [], routes: [], busy: false, error: '' }; return render(); }
  render();
  foundT = setTimeout(async () => {
    const wantR = pg.p === 'rsearch' || (pg.pick === 'to' && routeLike(s));
    const [p, r] = await Promise.allSettled([pg.p === 'search' ? E.places(s) : [], wantR ? E.searchRoutes(s) : []]);
    if (n !== foundSeq) return;
    found = { places: p.value || [], routes: r.value || [], busy: false, error: (pg.p === 'search' ? p : r).status === 'rejected' ? 'Check your connection and try again.' : '' };
    render();
  }, 280);
}
const PG = {
  search(pg) {
    const s = q.trim(), start = pg.pick === 'from' || pg.pick === 'ttFrom';
    const r = pg.pick === 'to' ? found.routes.slice(0, 5) : [];
    return [head(field(PICK[pg.pick])), !s
      ? (start ? row({ a: 'place', v: 'me', lead: `<span style="color:var(--acc)">${ic('loc')}</span>`, title: 'My location' }) : '') +
        ['home', 'work'].filter(k => saved[k] && k !== pg.pick).map(k => row({ a: 'place', v: k, lead: ic(k), title: k === 'home' ? 'Home' : 'Work', sub: esc(saved[k].name) })).join('') +
        (saved.recents.map(placeRow('recent')).join('') || (start ? '' : emp('Search for a place', 'An area, a landmark, a metro station or a bus stop.' + (pg.pick === 'to' ? ' Route numbers work too.' : ''))))
      : (r.length ? `<div class="sec">Routes</div>${r.map(routeRow).join('')}<div class="sec">Places</div>` : '') +
        (found.places.length ? found.places.map(placeRow('found')).join('') : found.busy ? loading(3) : found.error ? emp('Search is not working', found.error) : emp('No places found', r.length ? 'Try a landmark or an area name.' : 'Check the spelling, or try a nearby landmark.'))];
  },
  rsearch() {
    const jp = jaipur();
    return [head(field(jp ? 'Route number or place' : 'Route number', 1)), !q.trim() ? emp(jp ? 'Search a Jaipur route' : 'Search a route number', jp ? 'See every live bus on it and its stops.' : 'See every live bus on it, its stops and its timetable.')
      : found.routes.length ? found.routes.map(routeRow).join('') : found.busy ? loading(3) : found.error ? emp('Search is not working', found.error) : emp(`No route ${esc(q.trim())}`, 'Check the number. Letters matter: 500-D and 500-DC are different routes.')];
  },
  ttab() {
    const f = tto.from || ME(), d = tto.data;
    const od = `<div class="od"><div>${A('search', 'ttFrom', 'fld', `<i></i><span class="el">${esc(f?.name || 'From where?')}</span>`)}${A('search', 'ttTo', 'fld', `<i></i><span class="el" style="color:${tto.to ? '' : 'var(--mut)'}">${tto.to ? esc(tto.to.name) : 'To where?'}</span>`)}</div></div>`;
    const dir = (x, i) => row({ a: 'ttroute', v: x.no, k: 'd' + x.no + x.board.name, i, lead: bd(x.no, x.tag), title: x.next.slice(0, 3).map(mm).join('  ') || 'No more today', sub: `From ${esc(x.board.name)}, ${x.walkTo} min walk`, right: `<span class="m">${x.ride} min</span>` });
    const chg = x => `<div class="trow"><div class="f sp"><div class="ti">${mm(x.leave)} to ${mm(x.arrive)}</div><span class="m">${x.arrive - x.leave} min</span></div><div class="f">${bd(x.r1, x.tag1)}${go}${bd(x.r2, x.tag2)}</div><div class="m">From ${esc(x.board.name)}. Change at ${esc(x.change)}, next bus ${mm(x.depX)}. Get off at ${esc(x.alight.name)}.</div></div>`;
    return [head('<div class="tt">Between two places</div>', od), !f || !tto.to ? emp(tto.to ? 'Pick a start' : 'Pick a destination', 'You will see every bus between them through the day.')
      : d === 'loading' ? loading(4) : d === 'error' || !d ? emp('Could not load times', 'Check your connection and try again.', A('ttgo', '', 'bt', 'Try again'))
      : (d.direct.length ? `<div class="m" style="padding:6px 0 4px">${d.count} direct buses a day, ${mm(d.first)} to ${mm(d.last)}. Scheduled, not live.</div>` + d.direct.slice(0, 30).map(dir).join('') : emp('No direct bus', d.change.length ? 'These journeys need one change.' : 'No bus links these places in the timetable.')) +
        (d.change.length ? `<div class="sec">With one change, ${d.changes} a day</div>${d.change.map(chg).join('')}` : '')];
  },
  nightp() {
    if (!nights) { nights = 'loading'; E.night().then(g => { nights = g; render(); }, () => { nights = 'error'; render(); }); }
    return [head('<div class="tt">Night buses</div>', `<div class="m">Scheduled between 23:00 and 04:00. Late city buses are listed but often don't run.</div>`),
      nights === 'loading' ? loading(5, 'airport') : nights === 'error' ? emp('Could not load night buses', 'Check your connection and try again.', A('nightRetry', '', 'bt', 'Try again'))
      : nights.map(g => `<div class="sec">${{ airport: 'Airport, all night', city: 'City', depot: 'Depot runs' }[g.kind]}</div>${g.buses.map(b => row({ a: 'ttroute', v: b.no, lead: bd(b.no, b.tag), title: esc(b.to), sub: `From ${esc(b.from)}`, right: `<span class="n sm">${mm(b.first)}</span>${b.count > 1 ? `<div class="m">to ${mm(b.last)}</div>` : ''}` })).join('')}`).join('')];
  },
  settings() {
    const sw = (k, icon, n, b) => `<div class="row">${ic(icon)}<div class="g"><div class="ti">${n}</div><div class="m">${b}</div></div>${A('toggle', k, 'tg ' + (saved[k] ? 'on' : ''), '', `role="switch" aria-checked="${!!saved[k]}" aria-label="${n}"`)}</div>`;
    const pl = (k, n) => `<div class="row">${ic(k)}<button class="g" data-a="search" data-v="${k}"><div class="ti">${n}</div><div class="m el">${saved[k] ? esc(saved[k].name) : 'Not set'}</div></button>${saved[k] ? A('clear', k, 'ch', 'Clear') : ''}</div>`;
    return [head('<div class="tt">Settings</div>'), `<div class="sec">City</div><div class="pad">${seg([['bengaluru', 'Bengaluru'], ['jaipur', 'Jaipur']], E.city.get(), 'city')}</div>${jaipur() ? '<div class="m">Jaipur has live buses and routes. Trips, metro, timetables and tracking are for Bengaluru.</div>' : ''}
      <div class="sec">Alerts</div><div class="pad">${seg([[2, '2 min'], [5, '5 min'], [10, '10 min']], saved.alertMins, 'alertMins')}</div><div class="m">How early to alert you for a newly tracked bus. Keep the page open for alerts.</div>
      <div class="sec">Planning</div>${sw('metro', 'metro', 'Include metro', 'Scheduled trains in trip results')}${sw('twoBus', 'swap', 'Include two buses', 'Trips where you change buses')}
      <div class="m" style="padding:10px 0 8px">Longest walk to the first stop</div>${seg([[10, '10 min'], [15, '15 min'], [25, '25 min']], saved.walkMax, 'walkMax')}
      <div class="m" style="padding:14px 0 8px">Bike or auto for part of a trip</div>${seg([['off', 'Off'], ['bike', 'Bike'], ['auto', 'Auto']], saved.hail, 'hail')}<div class="m" style="padding-top:8px">Adds one trip with a bike or auto part to your options. Prices are estimates.</div>
      <div class="m" style="padding:14px 0 8px">Trip planner</div>${seg([['own', 'BMTC timetable'], ['chalo', 'Chalo']], saved.planner, 'planner')}<div class="m" style="padding-top:8px">${saved.planner === 'chalo' ? "Uses Chalo's planner." : 'Our own, from public timetables. Chalo is tried when it finds nothing.'}</div>
      <div class="sec">Map</div>${sw('signals', 'clock', 'Traffic signals', 'Countdowns at junctions when you zoom in')}
      <div class="sec">Saved places</div>${pl('home', 'Home')}${pl('work', 'Work')}
      <div class="sec">About</div><div class="m" style="line-height:1.5">Live buses come from an unofficial feed and can stop without notice. Metro times are scheduled. Metro timetable: BMRCL via Vonter/bmrcl-gtfs (ODbL). BMTC timetable: Vonter/bmtc-gtfs (ODbL). Map © OpenFreeMap © OpenStreetMap contributors. Geist font: SIL Open Font License.</div>
      <a class="m old" href="/?classic${jaipur() ? '#city=jaipur' : ''}">Open the old website</a>`];
  },
};
async function loadAB() {
  const f = tto.from || ME(), n = ++tto.seq;
  if (!f || !tto.to) return;
  tto.data = 'loading'; render();
  const d = await E.between(f, tto.to).catch(() => 'error');
  if (n === tto.seq) { tto.data = d; render(); }
}

// ---------- small dialogs ----------
const MODAL = {
  when() {
    const w = ps.when, now = Date.now(), quick = [0, 15, 30, 60, 120, 180], at = w.mode === 'now' ? now + 30 * 60e3 : w.ms;
    const local = new Date(at - new Date().getTimezoneOffset() * 60e3).toISOString().slice(0, 16);
    return `<div class="tt">When?</div><div class="chips wrap">${quick.map(m => chip('whenq', m, m ? clock(now + m * 60e3) : 'Now', m ? w.mode === 'at' && Math.abs(w.ms - now - m * 60e3) < 90e3 : w.mode === 'now')).join('')}</div>
      ${seg([['at', 'Leave at'], ['by', 'Arrive by']], modal.by ? 'by' : 'at', 'whenm')}<label class="field"><input id="when" type="datetime-local" value="${local}" aria-label="Time"></label>
      <div class="m">Live buses only help for the next half hour. Later trips use scheduled times.</div>${A('whenset', '', 'bt', 'Done')}`;
  },
  alert() {
    const t = E.tracked.find(x => x.id === modal.id);
    return t ? `<div class="tt">Alert me before ${esc(t.no)} arrives</div>${seg([[2, '2 min'], [5, '5 min'], [10, '10 min']], t.alertMins, 'aset')}${A('mclose', '', 'bt', 'Done')}` : '';
  },
  city: () => `<div class="tt">Which city?</div>${seg([['bengaluru', 'Bengaluru'], ['jaipur', 'Jaipur']], E.city.get(), 'city')}<div class="m">Jaipur has live buses and routes. Trips, metro, timetables and tracking are for Bengaluru.</div>${A('mclose', '', 'bt', 'Done')}`,
  point: () => `<div class="tt">This spot on the map</div>${A('pointTo', '', 'bt', 'Go here')}${A('pointFrom', '', 'bt q', 'Start from here')}${A('pointNear', '', 'bt q', 'See buses here')}`,
};

// ---------- drawing the screen ----------
const tabsShown = () => TABS.filter(([k]) => !jaipur() || (k !== 'plan' && k !== 'track'));
const VIEW = { route: routeView, stop: stopView, stn: stationView, train: trainView, trip: tripView };
const ROOT = { near: nearbyView, plan: planView, routes: routesView, track: trackingView };
let sheetDrag = null, sceneTop = '';
function snaps() {
  const low = document.body.classList.contains('has-cta') ? $('cta').offsetHeight : $('tabs').offsetHeight, area = H - low;
  return { peek: area * .83, mid: area * .52, full: area * .12 };
}
const sheetTop = () => snaps()[detent];
function render() {
  if (!map) return;
  const c = cur(), v = (c ? VIEW[c.v] : ROOT[tab])(c || {}), pg = page(), pv = pg && PG[pg.p](pg), b = document.body.classList;
  b.toggle('is-full', !!v.full); b.toggle('is-page', !!pg); b.toggle('has-cta', !!v.cta && !pg); b.toggle('still', stillQ.matches);
  morph($('full'), v.full || ''); morph($('top'), v.full ? '' : v.top || '');
  morph($('mapui'), `${v.float || A('loc', '', 'loc', ic('loc'), 'aria-label="My location"')}<div class="zoom">${A('zoom', 1, 'ib', '+', 'aria-label="Zoom in"')}${A('zoom', -1, 'ib', '−', 'aria-label="Zoom out"')}</div>`);
  if (!v.full) { morph($('shead'), v.head || ''); morph($('sbody'), v.body || ''); morph($('cta'), v.cta || ''); }
  const key = pg ? pg.p + (pg.pick || '') : '';
  if (pv) {
    if ($('page')._k !== key) { $('page').innerHTML = `<div class="hd" id="phd"></div><div class="scr" id="scr"></div>`; $('page')._k = key; morph($('phd'), pv[0]); const i = $('q'); if (i) { i.value = q; i.focus({ preventScroll: true }); } }
    morph($('phd'), pv[0]); morph($('scr'), pv[1]);
  } else if ($('page')._k) { $('page').innerHTML = ''; $('page')._k = ''; }
  const ts = tabsShown(), i = Math.max(0, ts.findIndex(([k]) => k === tab)), n = E.tracked.filter(t => t.state.status !== 'gone').length;
  if (i !== busAt) { busDir = i < busAt ? -1 : 1; busAt = i; }
  morph($('tabs'), `<div id="tabbus">${veh('bus', 'ordinary', wide() ? 's' : busDir < 0 ? 'w' : 'e', 1.05)}</div>` + ts.map(([k, t]) => A('tab', k, tab === k ? 'on' : '', `${ic(k)}<span>${t}</span>${k === 'track' && n ? `<em>${n}</em>` : ''}`, `aria-current="${tab === k ? 'page' : 'false'}"`)).join(''));
  $('tabs').style.setProperty('--i', i); $('tabs').style.setProperty('--tabs', ts.length);
  morph($('modal'), modal ? MODAL[modal.m]() : ''); $('dim').className = modal && $('modal').firstChild ? 'on' : '';
  if (!$('modal').firstChild) modal = null;
  morph($('onb'), onbView());
  if (!sheetDrag) $('sheet').style.top = wide() ? '' : sheetTop() + 'px';

  E.want('view', new Set(v.refs || []));
  if (wide() || (!v.full && !pg)) {
    pad();
    map.scene({ me: me.pos, signals: saved.signals && E.has('signals') ? E.signals.list() : [], ...v.scene });
    lastScene = v.scene;
  }
  const t = E.tracked.filter(x => x.state.eta != null && x.state.status !== 'gone' && !x.state.stale).sort((a, b) => a.state.eta - b.state.eta)[0];
  document.title = t ? `${t.state.eta < 45 ? 'Now' : E.minsOf(t.state.eta) + ' min'}, ${t.no} | BMTC Live` : 'BMTC Live';
}
let busAt = 0, busDir = 1, lastScene = {}, padKey = '';
function pad() {
  const top = $('top').offsetHeight + $('top').offsetTop, m = wide() ? { top: 60, bottom: 60, left: 60, right: 80 } : { top: Math.max(120, top + 16), bottom: H - snaps().mid + 30, left: 44, right: 44 };
  const k = JSON.stringify(m);
  if (k !== padKey) { padKey = k; map.padding(m); }
}
let soonT = null;
/** Live updates arrive in bursts, so they share one redraw. */
function soon() { if (!soonT) soonT = setTimeout(() => { soonT = null; if (!sheetDrag) render(); }, 120); }
function watchSignals() {
  if (!saved.signals || !E.has('signals') || document.hidden) return;
  const c = cur();
  if (c?.v === 'route' && c.r) E.signals.near(c.r.shape.length ? c.r.shape : c.r.stops.map(s => [s.lat, s.lon]), 200);
  else if (c?.v === 'trip' && planner.get(c.key)) E.signals.near(planner.get(c.key).segs.filter(g => g.t === 'bus').flatMap(g => g.points || []), 200);
  else { const b = map.bounds(); if (b && b.n - b.s < .09) E.signals.near(b); else E.signals.near([], 0); }
}

function onbView() {
  if (!onb) return '';
  const [t, b, btn, sc] = onb === 1 ? ['See your bus move', 'Live BMTC buses on the map, and how long until they reach your stop.', 'Continue', { tag: 'ordinary', eta: 300, street: 'vidhanaSoudha' }]
    : ['Find buses near you', 'Your location shows the buses around you and when to leave. It stays on this device, apart from asking which stops are near.', 'Allow location', { tag: 'feeder', eta: 120, street: 'palace' }];
  return `<div class="onb" data-k="o${onb}">${street({ id: 'onb' + onb, h: 150, clouds: 60, ...sc })}<div class="tx"><div class="lt enter">${t}</div><div class="s enter" style="--k:2">${b}</div></div><div class="bb">${rideButton(btn, { act: 'onb', tag: sc.tag })}${onb === 2 ? A('onbskip', '', 'bt q', 'Not now') : ''}</div></div>`;
}

// ---------- what buttons do ----------
function goTab(k) {
  if (jaipur() && (k === 'plan' || k === 'track')) k = 'near';
  if (tab === k && !stack.length && !pages.length) { detent = 'mid'; map.refit(); $('full').scrollTo({ top: 0, behavior: 'smooth' }); }
  else { tab = k; stack = []; pages = []; detent = 'mid'; $('sbody').scrollTop = 0; $('full').scrollTop = 0; }
}
const askNotify = () => { try { if (window.Notification?.permission === 'default') Notification.requestPermission(); } catch {} };
const pickOf = v => { const [k, i] = v.split(':'); return k === 'me' ? ME() : k === 'home' || k === 'work' ? saved[k] : k === 'recent' ? saved.recents[i] : found.places[i]; };
function startTrack(x) {
  askNotify();
  const err = E.track(x);
  return () => { if (err) toast(err); else { goTab('track'); toast(`Tracking ${x.no}. Keep this page open for the alert.`); } act(); };
}
function remindFor(name, at, walk) {
  askNotify();
  return E.remind({ label: name, at, walk }) === 'late' ? 'It is already time to leave for this train' : `We'll tell you when to leave for the ${clock(at)} train. Keep this page open.`;
}
let point = null;
const ACT = {
  tab: k => goTab(k), back() { if (pages.length) pages.pop(); else { stack.pop(); detent = 'mid'; } q = ''; },
  search(k) { q = ''; found = { places: [], routes: [], busy: false, error: '' }; pages.push({ p: 'search', pick: k }); },
  rsearch() { ACT.page('rsearch'); }, page(p) { q = ''; found = { places: [], routes: [], busy: false, error: '' }; pages.push({ p }); },
  place(v) {
    const p = pickOf(v), pick = page()?.pick || 'to';
    if (!p) { if (v === 'me') { locate(); toast('Finding your location'); } return; }
    pages.pop(); q = '';
    if (pick === 'home' || pick === 'work') { E.save({ [pick]: { name: p.name, detail: p.detail, lat: p.lat, lon: p.lon } }); return toast('Saved'); }
    if (pick === 'ttTo' || pick === 'ttFrom') { tto[pick === 'ttTo' ? 'to' : 'from'] = p; remember(p); return void loadAB(); }
    if (pick === 'from') { remember(p); plan({ from: p }); goTab('plan'); } else setTo(p);
  },
  goHome(k) { setTo(saved[k]); }, clear(k) { E.save({ [k]: null }); },
  flip() { flips++; const f = ps.from || ME(); plan({ from: ps.to, to: f }); },
  sort(k) { E.save({ sort: k }); plan({ sort: k }); }, wm() { E.save({ metro: !saved.metro }); }, two() { E.save({ twoBus: !saved.twoBus }); }, wmax() { E.save({ walkMax: { 10: 15, 15: 25, 25: 10 }[saved.walkMax] || 15 }); },
  replan() { planner.plan(); }, idle() { showIdle = !showIdle; },
  when() { modal = { m: 'when', by: ps.when.mode === 'by' }; }, whenm(k) { modal.by = k === 'by'; }, whenq(m) { modal = null; plan({ when: +m ? { mode: 'at', ms: Date.now() + m * 60e3 } : { mode: 'now' } }); },
  whenset() { const ms = new Date($('when').value).getTime(), touched = $('when')._touched || modal.by || ps.when.mode !== 'now'; const by = modal.by; modal = null; if (touched && ms) plan({ when: ms < Date.now() + 60e3 && !by ? { mode: 'now' } : { mode: by ? 'by' : 'at', ms } }); },
  mclose() { modal = null; },
  trip(k) { push({ v: 'trip', key: k }); },
  near(k) { const r = near.rows.find(x => rowKey(x) === k); if (r) openNear(r, r.catchable || r.arrivals[0]); },
  stopRow(v) { const [k, key] = v.split('~'), r = cur().rows.find(x => rowKey(x) === k); if (r) openNear(r, r.arrivals.find(a => a.key === key)); },
  jbus(k) { const b = (near.jb || []).find(x => x.bus.key === k); if (b?.routes[0]) push({ v: 'route', id: b.routes[0].id, key: k, no: b.no, to: b.routes[0].to, tag: b.tag }); else toast('This bus is not on a listed route'); },
  stop(id) { const s = (near.stops || []).find(x => x.id === id); if (s) push({ v: 'stop', stop: s }); },
  stn(id) { push({ v: 'stn', id }); }, route(id) { push({ v: 'route', id }); },
  async ttroute(no) { const l = await E.searchRoutes(no).catch(() => []), r = l.find(x => x.no === no); if (!r) { toast(`Route ${no} has no live page`); return; } push({ v: 'route', id: r.id, no: r.no, to: r.to, tag: r.tag }); act(); },
  rad(v) { near.radius = +v; }, metroMap() { E.save({ metroMap: saved.metroMap === false }); },
  area() { const c = map.center(); movedTo = null; near.byHand = true; loadNearby({ lat: c.lat, lon: c.lon }); },
  loc() {
    if (!me.pos) { locate(); return toast(me.denied ? 'Allow location in your browser settings' : 'Finding your location'); }
    if (!stack.length && tab === 'near' && near.anchor) { near.byHand = false; loadNearby(null); } else if (!stack.length && tab === 'near' && !wide()) map.refit(); else map.flyTo(me.pos, 15);
    movedTo = null;
  },
  locon() { locate(); near.loading = true; }, retryNear() { loadNearby(); }, retryStop() { loadStop(cur()); }, retryRoute() { loadRoute(cur()); },
  zoom(d) { map.zoom(+d); },
  pickbus(k) { cur().key = k; cur().opened = 0; cur().all = 0; }, all() { cur().all = 1; },
  setstop(id) { const c = cur(), s = c.r?.stops.find(x => x.id === id); if (s) { c.stop = s; if (c.tt) loadTT(c); } },
  async rev() {
    const c = cur(); c.turn = (c.turn || 0) + .5; render();
    const r = await E.reverseOf(c.r).catch(() => null);
    if (cur() !== c) return;
    if (!r) return toast(`No return route listed for ${c.r.no}`);
    const n = { v: 'route', id: r.id, no: r.no, to: r.to, tag: r.tag, turn: c.turn };
    stack[stack.length - 1] = n; open(n); history.replaceState({ d: depth() }, '', urlOf()); render();
  },
  fav(no, el) { const on = favList().includes(no); E.save({ [favKey()]: on ? favList().filter(x => x !== no) : [...favList(), no] }); if (!on) burst(el); toast(on ? `${no} removed` : `${no} saved`); },
  tt(v) { const c = cur(); c.tt = v === '1'; $('sbody').scrollTop = 0; if (c.tt && !c.ttd) loadTT(c); }, ttkey(k) { loadTT(cur(), k); $('sbody').scrollTop = 0; },
  remind() { const c = cur(); toast(remindFor(c.s.name, c.next, c.walk), 4000); }, remindTrip() { const m = cur().m; toast(remindFor(m.name, m.at, m.walk), 4000); },
  planHere() { const s = cur().s; setTo({ name: s.name + ' metro', detail: 'Namma Metro', lat: s.lat, lon: s.lon }); },
  alert(id) { modal = { m: 'alert', id }; }, aset(m) { E.setAlert(modal.id, +m); }, alertMins(m) { E.save({ alertMins: +m }); }, walkMax(m) { E.save({ walkMax: +m }); },
  hail(k) { E.save({ hail: k }); planner.hailChanged(); }, planner(k) { if (k === saved.planner) return; E.save({ planner: k }); planner.plan(); },
  whole() { showWhole = !showWhole; },
  toggle(k) { E.save({ [k]: !saved[k] }); },
  openT(id) { const t = E.tracked.find(x => x.id === id); if (t) push({ v: 'route', id: t.ids[0], key: t.key, stopId: t.stop.id, no: t.no, to: t.to, tag: t.tag }); },
  async untrack(id, el) {
    const t = E.tracked.find(x => x.id === id), cv = el.closest('.card')?.querySelector('canvas'); if (!t || t.leaving) return;
    t.leaving = true; toast(`Stopped tracking ${t.no}`);
    if (!stillQ.matches) { if (cv) cv.dataset.gone = '1'; t.gone = true; await new Promise(r => setTimeout(r, 620)); t.folding = true; render(); await new Promise(r => setTimeout(r, 330)); }
    E.untrack(id); render();
  },
  ttgo() { loadAB(); }, nightRetry() { nights = null; },
  cityPick() { modal = { m: 'city' }; }, city(c) { E.city.set(c); },
  pointTo() { modal = null; setTo(point); }, pointFrom() { modal = null; plan({ from: point }); goTab('plan'); }, pointNear() { modal = null; goTab('near'); near.byHand = true; loadNearby(point); },
  onbskip() { onbDone(); loadNearby(); },
};
// buttons a bus drives through: each returns what to do once it has left
const RIDE = {
  track() { const c = cur(), f = c.key && c.arr.find(a => a.key === c.key), a = f || c.arr.find(x => x.key !== c.key) || c.arr[0]; return startTrack({ no: c.r.no, to: c.r.to, ids: c.ids, stop: c.stop, key: a?.key, tag: c.r.tag }); },
  trackTrip() { const g = cur().bus; return startTrack({ no: g.no, to: g.to || g.alight.name, ids: g.ids, stop: g.board, key: liveOf(g)?.key, tag: g.tag }); },
  remindTrip() { const m = cur().m, t = remindFor(m.name, m.at, m.walk); return () => toast(t, 4000); },
  findBus: () => () => { goTab('near'); act(); },
  onb() { if (onb === 1) return () => { onb = 2; render(); }; locate(); near.loading = true; return () => { onbDone(); render(); }; },
};
function onbDone() { onb = 0; E.save({ onboarded: true }); }
function act() { syncHistory(); render(); }

document.addEventListener('click', e => {
  if (dragged) { dragged = false; e.preventDefault(); return; }
  const r = e.target.closest('.ride');
  if (r) { if (!r.disabled) ride(r, RIDE[r.dataset.ride]).catch(() => toast('That did not work. Try again.')).finally(() => { for (const id of ['cta', 'full', 'onb', 'sbody']) $(id)._h = null; render(); }); return; }
  const b = e.target.closest('[data-a]');
  if (!b || b.disabled) return;
  ACT[b.dataset.a]?.(b.dataset.v, b);
  act();
});
document.addEventListener('input', e => { if (e.target.id === 'q') { q = e.target.value; search(); } if (e.target.id === 'when') e.target._touched = true; });
document.addEventListener('keydown', e => {
  if (e.key === 'Escape') { if (modal) modal = null; else if (depth()) ACT.back(); else return; act(); }
  if (e.key === 'Enter' && e.target.id === 'q') { const f = $('scr').querySelector('[data-a="place"],[data-a="route"]'); if (f && !found.busy) f.click(); else e.target.blur(); }
  if (e.key === '/' && !/INPUT/.test(document.activeElement?.nodeName) && !onb) { e.preventDefault(); ACT[jaipur() ? 'rsearch' : 'search']('to'); act(); }
});
$('dim').onclick = () => { modal = null; render(); };

// ---------- dragging the sheet (phone) ----------
let dragged = false;
function dragTo(y) { const s = snaps(); $('sheet').style.top = Math.max(s.full, Math.min(s.peek, y)) + 'px'; }
function dragEnd(v) {
  const y = parseFloat($('sheet').style.top) + v * 120, s = snaps();
  detent = Object.keys(s).sort((a, b) => Math.abs(s[a] - y) - Math.abs(s[b] - y))[0];
  $('sheet').classList.remove('drag'); sheetDrag = null; setTimeout(() => dragged = false, 40); render();
}
for (const id of ['grab', 'shead']) $(id).addEventListener('pointerdown', e => { if (!wide() && e.isPrimary) sheetDrag = { y: e.clientY, t: $('sheet').offsetTop, last: e.clientY, at: e.timeStamp, v: 0, on: false, id: e.pointerId, x: e.clientX }; });
addEventListener('pointermove', e => {
  const d = sheetDrag;
  if (!d || d.touch || e.pointerId !== d.id) return;
  if (!d.on) {
    if (Math.abs(e.clientX - d.x) > 8 && Math.abs(e.clientX - d.x) > Math.abs(e.clientY - d.y)) { sheetDrag = null; return; }
    if (Math.abs(e.clientY - d.y) < 6) return;
    d.on = dragged = true; $('sheet').classList.add('drag');
  }
  d.v = (e.clientY - d.last) / Math.max(1, e.timeStamp - d.at); d.last = e.clientY; d.at = e.timeStamp;
  dragTo(d.t + e.clientY - d.y);
});
const dragUp = () => { const d = sheetDrag; if (!d || d.touch) return; if (d.on) dragEnd(d.v); else sheetDrag = null; };
addEventListener('pointerup', dragUp); addEventListener('pointercancel', dragUp);
$('grab').onclick = () => { if (!dragged) { detent = detent === 'full' ? 'mid' : detent === 'mid' ? 'full' : 'mid'; render(); } };
// pulling the list itself moves the sheet first, then scrolls
let tch = null;
$('sbody').addEventListener('touchstart', e => { tch = wide() || e.touches.length > 1 ? null : { y: e.touches[0].clientY, x: e.touches[0].clientX, t: $('sheet').offsetTop, top: $('sbody').scrollTop, last: e.touches[0].clientY, at: e.timeStamp, v: 0 }; }, { passive: true });
$('sbody').addEventListener('touchmove', e => {
  if (!tch) return;
  const y = e.touches[0].clientY, dy = y - tch.y;
  if (!tch.mode) {
    if (Math.hypot(dy, e.touches[0].clientX - tch.x) < 6) return;
    tch.mode = (dy < 0 && detent !== 'full') || (dy > 0 && tch.top <= 0) ? 'sheet' : 'list';
    if (tch.mode === 'sheet') { sheetDrag = { touch: true }; dragged = true; $('sheet').classList.add('drag'); }
  }
  if (tch.mode !== 'sheet') return;
  if (e.cancelable) e.preventDefault();
  tch.v = (y - tch.last) / Math.max(1, e.timeStamp - tch.at); tch.last = y; tch.at = e.timeStamp;
  dragTo(tch.t + dy);
}, { passive: false });
const tchEnd = () => { if (tch?.mode === 'sheet') dragEnd(tch.v); tch = null; };
$('sbody').addEventListener('touchend', tchEnd); $('sbody').addEventListener('touchcancel', tchEnd);

// ---------- start ----------
map = createMap($('map'), {
  onBus(k) {
    if (cur()?.wait?.some(w => w.bus.key === k)) return; // not started, so nothing to follow yet
    const c = cur();
    if (c?.v === 'route') { c.key = c.key === k ? '' : k; c.opened = 0; return act(); }
    if (c?.v === 'trip') return;
    if (c?.v === 'stop') { const r = c.rows.find(x => x.arrivals.some(a => a.key === k)); if (r) openNear(r, r.arrivals.find(a => a.key === k)); return act(); }
    const t = tab === 'track' && E.tracked.find(x => x.key === k);
    if (t) ACT.openT(t.id);
    else if (jaipur()) ACT.jbus(k);
    else { const r = near.rows.find(x => x.arrivals.some(a => a.key === k)); if (r) openNear(r, r.arrivals.find(a => a.key === k)); }
    act();
  },
  onStop(id) { if (cur()?.v === 'route') ACT.setstop(id); else ACT.stop(id); act(); },
  onStation(id) { if (cur()?.id !== id) { ACT.stn(id); act(); } },
  onTrain(id) { if (cur()?.v === 'train') cur().id = id; else push({ v: 'train', id }); act(); },
  onMoved(c) { const m = !stack.length && tab === 'near' ? c : null; if (!!m !== !!movedTo) { movedTo = m; soon(); } else movedTo = m; },
  onLongPress(p) { if (jaipur()) return; point = { name: 'Point on the map', detail: `${p.lat.toFixed(4)}, ${p.lon.toFixed(4)}`, lat: p.lat, lon: p.lon }; modal = { m: 'point' }; render(); },
  onIdle() { watchSignals(); },
});
for (const ev of ['live', 'saved', 'tracked', 'trip', 'conn']) E.on(ev, soon);
E.on('alert', a => toast(`${a.title}. ${a.text}`, 9000));
E.on('city', () => {
  Object.assign(near, { groups: null, rows: [], stops: [], jb: null, anchor: null, byHand: false, at: null, loadedAt: null, error: '' });
  modal = null; stack = []; pages = []; favs.clear(); E.want('near', new Set());
  if (jaipur()) { planner.stop(); if (tab !== 'near' && tab !== 'routes') tab = 'near'; }
  loadNearby(null); act();
});
const size = () => { H = $('app').clientHeight; padKey = ''; map.resize(); render(); };
addEventListener('resize', size); wideQ.addEventListener('change', size);
setInterval(() => { if (!document.hidden) soon(); }, 1000);
setInterval(watchSignals, 5000);
document.addEventListener('visibilitychange', () => { if (!document.hidden) soon(); });

H = $('app').clientHeight;
ps.sort = saved.sort || 'fast';
const link = location.hash.match(/route=([\w-]+)/)?.[1];
history.replaceState({ d: 0 }, '', location.pathname + location.search);
onb = saved.onboarded || link ? 0 : 1;
if (!onb) locate();
E.loadMetro().then(soon, () => {});
if (link) push({ v: 'route', id: link });
loadNearby();
act();
