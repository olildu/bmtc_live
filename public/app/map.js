// The one map behind every screen. Screens describe what it should show with scene(); the map works out the difference.
import { vehCanvas } from './art.js';
import * as E from './engine.js';

const STYLE = 'https://tiles.openfreemap.org/styles/dark', BLR = [77.5946, 12.9716];
const ART = 4, ART_PT = 1.15, GLIDE_MS = 900, FRAME_MS = 66, MOVED_M = 500, HIT = 8;
const TAGS = ['ordinary', 'ac', 'airport', 'feeder'], LINES = { Purple: '#9b5de5', Green: '#23843d', Yellow: '#8f7000', Pink: '#c2477f' };
const SIG = { green: '#1f9d4d', red: '#d63c3c', amber: '#c98a12' };
const ATTRIBUTION = 'Metro timetable: BMRCL via <a href="https://github.com/Vonter/bmrcl-gtfs" target="_blank" rel="noopener">Vonter/bmrcl-gtfs</a> (ODbL)';

// The dark style is close to black, too dark to read outdoors, so its colours are lifted.
const lift = (v, k, add, max) => Math.max(0, Math.min(max, Math.round(v * k + add)));
const lighten = s => s
  .replace(/rgb\(\s*(\d+)\s*,\s*(\d+)\s*,\s*(\d+)\s*\)/g, (_, ...m) => `rgb(${m.slice(0, 3).map(x => lift(+x, 2, 6, 255)).join(',')})`)
  .replace(/hsl\((\d+),(\d+)%,(\d+)%\)/g, (_, h, sat, l) => `hsl(${h},${sat}%,${lift(+l, 1.9, 4, 100)}%)`)
  .replaceAll('#181818', '#343434').replaceAll('#2a2a2a', '#545454');
let styleP = null;
const loadStyle = () => styleP ??= fetch(STYLE).then(r => r.ok ? r.text() : Promise.reject(new Error(r.status))).then(t => JSON.parse(lighten(t))).catch(() => { styleP = null; return STYLE; });

const fc = features => ({ type: 'FeatureCollection', features });
const point = (id, p, props = {}) => ({ type: 'Feature', properties: { id, ...props }, geometry: { type: 'Point', coordinates: [p.lon, p.lat] } });
const line = (pts, props) => ({ type: 'Feature', properties: props, geometry: { type: 'LineString', coordinates: pts.map(p => [p[1], p[0]]) } });
const still = () => matchMedia('(prefers-reduced-motion: reduce)').matches;
const headingOf = b => ['n', 'e', 's', 'w'][Math.floor(((((b % 360) + 360) % 360) + 45) / 90) % 4];
const headingFrom = (dLat, dLon) => Math.abs(dLon) >= Math.abs(dLat) ? (dLon >= 0 ? 'e' : 'w') : dLat > 0 ? 'n' : 's';
// layer paint needs real colours, so CSS variables in a scene are looked up
const colour = c => { const v = /^var\((--[\w-]+)\)$/.exec(c || ''); return v ? getComputedStyle(document.documentElement).getPropertyValue(v[1]).trim() || '#3d63e0' : c; };

function pill(color, w = 40, h = 18, r = 5) { // drawn at 3x, stretched to its text
  const c = document.createElement('canvas'), x = c.getContext('2d'); c.width = w * 3; c.height = h * 3;
  x.fillStyle = color; x.beginPath(); x.roundRect(0, 0, w * 3, h * 3, r * 3); x.fill();
  return x.getImageData(0, 0, c.width, c.height);
}

export function createMap(el, on = {}) {
  const gl = window.maplibregl;
  const map = new gl.Map({
    container: el, center: BLR, zoom: 12, minZoom: 8, maxZoom: 18, attributionControl: false, dragRotate: false, pitchWithRotate: false, touchPitch: false, fadeDuration: 120,
    style: { version: 8, sources: {}, layers: [{ id: 'bg', type: 'background', paint: { 'background-color': '#1c1c1c' } }] },
  });
  map.touchZoomRotate.disableRotation(); map.keyboard.disableRotation?.();
  map.addControl(new gl.AttributionControl({ compact: true, customAttribution: ATTRIBUTION }), 'top-left');

  let s = { key: '' }, pad = { top: 210, bottom: 300, left: 44, right: 44 }, ready = false, fitKey = null, base = null, moved = false, fitting = false;
  let raf = 0, glideFrom = 0, lastFrame = 0;
  const sigs = {}, movers = new Map();

  // the credits start folded behind their (i) button, so they don't cover the controls
  const fold = () => { const a = el.querySelector('.maplibregl-ctrl-attrib'); a?.classList.remove('maplibregl-compact-show'); a?.removeAttribute('open'); };
  map.once('load', fold); map.once('idle', fold);

  // ---- style, sources and layers ----
  map.once('load', async () => {
    map.setStyle(await loadStyle(), { diff: false });
    map.once('style.load', addLayers);
  });
  function addLayers() {
    for (const [kind, pals] of [['bus', TAGS], ['metro', Object.keys(LINES)]]) for (const pal of pals) for (const d of ['e', 'w', 's', 'n']) {
      const c = vehCanvas(kind, pal, d, ART), id = `${kind}-${pal}-${d}`;
      if (!map.hasImage(id)) map.addImage(id, c.getContext('2d').getImageData(0, 0, c.width, c.height), { pixelRatio: ART / ART_PT });
    }
    const fit = { pixelRatio: 3, stretchX: [[18, 102]], stretchY: [[18, 36]], content: [15, 6, 105, 48] };
    map.addImage('pill', pill('rgba(14,14,14,.9)'), fit); map.addImage('pill-on', pill('#ededed'), fit);
    for (const k in SIG) map.addImage('sig-' + k, pill(SIG[k], 40, 18, 9), { ...fit, stretchX: [[28, 92]], stretchY: [[26, 28]] });
    for (const id of ['metro', 'lines', 'stops', 'stations', 'signals', 'trains', 'pins', 'buses']) map.addSource(id, { type: 'geojson', data: fc([]) });
    const z = (...a) => ['interpolate', ['linear'], ['zoom'], ...a], get = k => ['get', k], round = { 'line-cap': 'round', 'line-join': 'round' };
    map.addLayer({ id: 'l-metro', type: 'line', source: 'metro', layout: round, paint: { 'line-color': get('color'), 'line-width': z(10, 2.5, 14, 5), 'line-opacity': get('o') } });
    map.addLayer({ id: 'l-lines', type: 'line', source: 'lines', filter: ['!', get('dash')], layout: round, paint: { 'line-color': get('color'), 'line-width': get('w'), 'line-opacity': get('o') } });
    map.addLayer({ id: 'l-dash', type: 'line', source: 'lines', filter: get('dash'), layout: round, paint: { 'line-color': get('color'), 'line-width': 4, 'line-opacity': get('o'), 'line-dasharray': [.1, 2] } });
    map.addLayer({ id: 'l-stops', type: 'circle', source: 'stops', paint: { 'circle-radius': z(11, 2, 14, 4.5), 'circle-color': '#0e0e0e', 'circle-stroke-color': '#d8d8d8', 'circle-stroke-width': 2 } });
    map.addLayer({ id: 'l-stations', type: 'circle', source: 'stations', paint: { 'circle-radius': z(11, 2.5, 14, 5), 'circle-color': '#0e0e0e', 'circle-stroke-color': get('color'), 'circle-stroke-width': 2.5 } });
    map.addLayer({ id: 'l-station-names', type: 'symbol', source: 'stations', minzoom: 13, layout: { 'text-field': get('name'), 'text-font': ['Noto Sans Regular'], 'text-size': 11.5, 'text-anchor': 'left', 'text-offset': [.8, 0], 'text-max-width': 20, 'text-optional': true },
      paint: { 'text-color': '#cfcfcf', 'text-halo-color': '#0e0e0e', 'text-halo-width': 1.4 } });
    // signals hide each other when they would overlap; a phase without a known countdown is a plain dot
    map.addLayer({ id: 'l-signal-dots', type: 'circle', source: 'signals', minzoom: 14, filter: ['==', get('left'), ''], paint: { 'circle-radius': 6, 'circle-color': get('color'), 'circle-stroke-color': '#0e0e0e', 'circle-stroke-width': 2 } });
    map.addLayer({ id: 'l-signals', type: 'symbol', source: 'signals', minzoom: 14, filter: ['!=', get('left'), ''],
      layout: { 'icon-image': get('icon'), 'icon-text-fit': 'both', 'text-field': get('left'), 'text-font': ['Noto Sans Bold'], 'text-size': 11, 'text-padding': 8, 'icon-padding': 8 }, paint: { 'text-color': '#ffffff' } });
    const vehicle = { 'icon-image': get('icon'), 'icon-size': z(9.5, .5, 13, 1), 'icon-allow-overlap': true, 'icon-ignore-placement': true, 'symbol-sort-key': get('z') };
    const tag = { 'icon-image': get('pill'), 'icon-text-fit': 'both', 'text-field': get('label'), 'text-font': ['Noto Sans Bold'], 'text-size': 11.5, 'text-offset': [0, -1.75], 'symbol-sort-key': get('z'), //
      'text-allow-overlap': true, 'icon-allow-overlap': true, 'icon-ignore-placement': true, 'text-ignore-placement': true };
    const labelled = ['!=', get('label'), ''], o = { 'icon-opacity': get('o') }, ink = { 'text-color': get('ink'), 'text-opacity': get('o'), 'icon-opacity': get('o') };
    map.addLayer({ id: 'l-trains', type: 'symbol', source: 'trains', layout: vehicle, paint: o });
    map.addLayer({ id: 'l-train-tags', type: 'symbol', source: 'trains', filter: labelled, layout: tag, paint: ink });
    map.addLayer({ id: 'l-me-halo', type: 'circle', source: 'pins', filter: ['==', get('id'), 'me'], paint: { 'circle-radius': 25, 'circle-color': '#7c9bff', 'circle-opacity': .2 } });
    map.addLayer({ id: 'l-pins', type: 'circle', source: 'pins', paint: { 'circle-radius': get('r'), 'circle-color': get('in'), 'circle-stroke-color': get('out'), 'circle-stroke-width': get('w') } });
    map.addLayer({ id: 'l-buses', type: 'symbol', source: 'buses', layout: vehicle, paint: o });
    map.addLayer({ id: 'l-bus-tags', type: 'symbol', source: 'buses', filter: labelled, layout: tag, paint: ink });
    ready = true; apply();
  }

  // ---- drawing: a source is written only when its content changed ----
  function put(id, sig, features) {
    if (sigs[id] === sig) return;
    sigs[id] = sig; map.getSource(id).setData(fc(features()));
  }
  const at = p => p ? `${p.lat.toFixed(6)},${p.lon.toFixed(6)}` : '';
  function apply() {
    if (!ready) return;
    const lines = (s.lines || []).filter(l => l.pts?.length > 1);
    put('lines', lines.map(l => `${l.pts.length}:${l.pts[0]}:${l.pts[l.pts.length >> 1]}:${l.pts.at(-1)}:${l.color}:${l.w}:${l.o}:${!!l.dash}`).join('|'),
      () => lines.map(l => line(l.pts, { color: colour(l.color), w: l.w ?? 5, o: l.o ?? 1, dash: !!l.dash })));
    put('stops', (s.stops || []).map(p => p.id).join(), () => (s.stops || []).map(p => point(p.id, p)));
    put('pins', [s.pin, s.end, s.start, s.me].map(at).join('|'), () => [
      s.pin && point('pin', s.pin, { r: 6.5, in: '#ffffff', out: '#4ade80', w: 5 }),
      s.start && point('start', s.start, { r: 6, in: '#ffffff', out: '#7c9bff', w: 4.5 }),
      s.end && point('end', s.end, { r: 7, in: '#4ade80', out: '#ffffff', w: 3 }),
      s.me && point('me', s.me, { r: 7, in: '#7c9bff', out: '#ffffff', w: 3 }),
    ].filter(Boolean));
    put('signals', (s.signals || []).map(g => `${g.id}${g.phase}${g.left}`).join(), () => (s.signals || []).filter(g => SIG[g.phase]).map(g => point(g.id, g, { icon: 'sig-' + g.phase, color: SIG[g.phase], left: g.left == null ? '' : String(g.left) })));
    drawMetro(); drawTrains(); moveBuses();
    if (s.fit?.length && s.key !== fitKey) { fitKey = s.key; refit(); }
  }
  const metroOn = () => s.metro && E.has('metro') && E.metro?.lines?.length;
  const shows = name => !s.metroLines || s.metroLines.includes(name);
  function drawMetro() {
    const only = metroOn() && s.stationIds, ls = metroOn() && !only ? E.metro.lines.filter(l => shows(l.name)) : [], names = ls.map(l => l.name);
    put('metro', names.join() + s.metroO, () => ls.map(l => line(l.shape, { color: LINES[l.name] || '#9b5de5', o: s.metroO ?? .85 })));
    put('stations', names.join() + '|' + (only || ''), () => !names.length && !only ? [] : E.stations().filter(st => only ? only.includes(st.id) : st.lines.some(n => names.includes(n)))
      .map(st => point(st.id, st, { name: st.name, color: st.lines.length > 1 ? '#ffffff' : LINES[st.lines[0]] })));
  }
  function drawTrains() {
    if (!ready) return;
    const ts = metroOn() && !s.stationIds ? E.trains().filter(t => shows(t.line)) : [];
    put('trains', ts.map(t => `${t.id}${t.lat.toFixed(5)}${t.lon.toFixed(5)}${t.dir}${t.id === s.trainId}`).join(), () => ts.map(t => {
      const sel = t.id === s.trainId;
      return point(t.id, t, { icon: `metro-${t.line}-${t.dir}`, label: sel ? `${t.line} Line` : '', o: 1, z: sel ? 1 : 0, pill: 'pill-on', ink: '#111111' });
    }));
  }
  setInterval(() => { if (ready && !document.hidden && metroOn()) { drawMetro(); drawTrains(); } }, 1000);

  // Positions arrive every 10 to 20 s, so each bus glides to its new one instead of jumping.
  function moveBuses() {
    const list = s.buses || [], keys = new Set(list.map(b => b.key));
    for (const k of movers.keys()) if (!keys.has(k)) movers.delete(k);
    let go = false;
    for (const b of list) {
      const m = movers.get(b.key);
      if (!m) { movers.set(b.key, { lat: b.lat, lon: b.lon, toLat: b.lat, toLon: b.lon, dir: b.bearing == null ? 'e' : headingOf(b.bearing) }); continue; }
      if (m.toLat === b.lat && m.toLon === b.lon) continue;
      const d = E.dist({ lat: m.toLat, lon: m.toLon }, b);
      if (b.bearing != null) m.dir = headingOf(b.bearing); else if (d > 8) m.dir = headingFrom(b.lat - m.toLat, b.lon - m.toLon);
      if (d > 2000) { m.lat = b.lat; m.lon = b.lon; }
      go = true; m.toLat = b.lat; m.toLon = b.lon;
    }
    if (go) {
      for (const m of movers.values()) { m.fromLat = m.lat; m.fromLon = m.lon; }
      glideFrom = performance.now(); lastFrame = 0;
      if (still() || document.hidden) { glideFrom = -1e9; step(performance.now()); } else if (!raf) raf = requestAnimationFrame(step);
    } else if (!raf) drawBuses();
  }
  function step(t) {
    raf = 0;
    const k = Math.min(1, Math.max(0, (t - glideFrom) / GLIDE_MS)), e = 1 - (1 - k) ** 3;
    if (k < 1 && t - lastFrame < FRAME_MS) { raf = requestAnimationFrame(step); return; }
    lastFrame = t;
    for (const m of movers.values()) {
      if (m.lat === m.toLat && m.lon === m.toLon) continue;
      m.lat = k >= 1 ? m.toLat : m.fromLat + (m.toLat - m.fromLat) * e;
      m.lon = k >= 1 ? m.toLon : m.fromLon + (m.toLon - m.fromLon) * e;
    }
    drawBuses();
    if (k < 1) raf = requestAnimationFrame(step);
  }
  function drawBuses() {
    const list = (s.buses || []).map(b => ({ b, m: movers.get(b.key) })).filter(x => x.m);
    put('buses', list.map(({ b, m }) => `${b.key}${m.lat.toFixed(6)}${m.lon.toFixed(6)}${m.dir}${b.tag}${b.label || ''}${!!b.faded}${!!b.selected}`).join(), () => list.map(({ b, m }) =>
      point(b.key, m, { icon: `bus-${TAGS.includes(b.tag) ? b.tag : 'ordinary'}-${m.dir}`, label: b.label || '', o: b.faded ? .4 : 1, z: b.selected ? 2 : b.label ? 1 : 0, pill: b.selected ? 'pill-on' : 'pill', ink: b.selected ? '#111111' : '#ffffff' })));
  }

  // ---- camera ----
  function box() { // the part of the map nothing covers, with room left for at least a small view
    const w = el.clientWidth, h = el.clientHeight, shrink = (a, b, size, min) => { const k = Math.min(1, Math.max(0, size - min) / Math.max(1, a + b)); return [a * k, b * k]; };
    const [top, bottom] = shrink(pad.top, pad.bottom, h, 90), [left, right] = shrink(pad.left, pad.right, w, 120);
    return { w, h, top, bottom, left, right };
  }
  function centre() {
    const b = box(), p = map.unproject([b.left + (b.w - b.left - b.right) / 2, b.top + (b.h - b.top - b.bottom) / 2]);
    return { lat: p.lat, lon: p.lng };
  }
  function setMoved(v) { const was = moved; moved = !!v; if (v || was) on.onMoved?.(v); }
  function settle() { fitting = false; base = centre(); setMoved(null); }
  function refit() {
    const pts = (s.fit || []).filter(p => p && isFinite(p.lat) && isFinite(p.lon));
    if (!ready || !pts.length || !el.clientWidth) return;
    let [so, n] = [Math.min(...pts.map(p => p.lat)), Math.max(...pts.map(p => p.lat))], [w, e] = [Math.min(...pts.map(p => p.lon)), Math.max(...pts.map(p => p.lon))];
    const min = .0065; // about 700 m, so one point doesn't zoom in to a doorstep
    if (n - so < min) [so, n] = [(so + n - min) / 2, (so + n + min) / 2];
    if (e - w < min) [w, e] = [(w + e - min) / 2, (w + e + min) / 2];
    const { top, bottom, left, right } = box();
    move(() => map.fitBounds([[w, so], [e, n]], { padding: { top, bottom, left, right }, duration: still() ? 0 : 650, maxZoom: 17 }));
  }
  function move(go) {
    fitting = true; go();
    if (map.isMoving()) map.once('moveend', settle); else settle();
  }
  map.on('moveend', e => {
    if (!fitting && ready) {
      const c = centre();
      if (!base) base = c;
      if (e.originalEvent || moved || E.dist(base, c) > MOVED_M) setMoved(E.dist(base, c) > MOVED_M ? c : null);
    }
    on.onIdle?.(bounds());
  });
  function bounds() { const b = map.getBounds(); return { s: b.getSouth(), w: b.getWest(), n: b.getNorth(), e: b.getEast() }; }

  // ---- taps: the most specific thing near the finger wins ----
  const HITS = [['l-buses', 'onBus'], ['l-bus-tags', 'onBus'], ['l-trains', 'onTrain'], ['l-signals', null], ['l-stations', 'onStation'], ['l-station-names', 'onStation'], ['l-stops', 'onStop']];
  function hit(p, r) {
    if (!ready) return null;
    const found = map.queryRenderedFeatures([[p.x - r, p.y - r], [p.x + r, p.y + r]], { layers: HITS.map(h => h[0]) });
    for (const [layer, fn] of HITS) {
      let best = null, d = Infinity;
      for (const f of found) if (f.layer.id === layer) { const q = map.project(f.geometry.coordinates), x = Math.hypot(q.x - p.x, q.y - p.y); if (x < d) { d = x; best = f; } }
      if (best) return { fn, id: best.properties.id };
    }
    return null;
  }
  let held = false;
  map.on('click', e => { if (held) { held = false; return; } const h = hit(e.point, 2) || hit(e.point, HIT * 2); if (h?.fn) on[h.fn]?.(h.id); });
  if (matchMedia('(hover: hover)').matches) map.on('mousemove', e => { map.getCanvas().style.cursor = !map.isMoving() && hit(e.point, HIT / 2)?.fn ? 'pointer' : ''; });
  let press = 0, touchedAt = 0;
  const release = () => { clearTimeout(press); press = 0; };
  map.on('touchstart', e => {
    release(); held = false; touchedAt = Date.now();
    if (e.points.length === 1) press = setTimeout(() => { press = 0; held = true; on.onLongPress?.({ lat: e.lngLat.lat, lon: e.lngLat.lng }); }, 550);
  });
  for (const ev of ['touchend', 'touchcancel', 'dragstart', 'zoomstart']) map.on(ev, release);
  map.on('contextmenu', e => { if (Date.now() - touchedAt > 2000) on.onLongPress?.({ lat: e.lngLat.lat, lon: e.lngLat.lng }); });

  return {
    scene(next) { s = next || { key: '' }; apply(); },
    refit,
    flyTo(p, z = Math.max(map.getZoom(), 15)) { const { top, bottom, left, right } = box(); move(() => map.easeTo({ center: [p.lon, p.lat], zoom: z, offset: [(left - right) / 2, (top - bottom) / 2], duration: still() ? 0 : 650 })); },
    zoom(d) { const c = centre(); map.easeTo({ zoom: map.getZoom() + d, around: [c.lon, c.lat], duration: still() ? 0 : 250 }); },
    padding(p) { pad = { ...pad, ...p }; },
    resize() { map.resize(); },
    bounds, center: centre,
    get zoomLevel() { return map.getZoom(); },
    gl: map,
  };
}
