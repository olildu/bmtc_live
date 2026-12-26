// Drawn for this app: icons on a 24 x 24 grid with 45 degree cut corners, vehicles one pixel per point.
// Ported from mobile/lib/presentation/kit/ (art, sprites, street, motion).

// [tinted body, line, solid detail]
const ICONS = {
  near: ['M8 2.500h8L20 6.500V13l-8 8.500L4 13V6.500Z', '', 'M10 7.500h4v4h-4z'],
  plan: ['M3 3h5v5H3z', 'M8 5.500h9.500L20 8v1.500L17.500 12h-11L4 14.500V16l2.500 2.500H16', 'M16 16h5v5h-5z'],
  routes: ['M3 4h4v4H3zM3 10h4v4H3zM3 16h4v4H3z', 'M5 8v2.500M5 14v2.500M11 6h10M11 12h6M11 18h10', ''],
  track: ['M6.500 3h11L20 5.500V18H4V5.500Z', 'M4 12h16M12 6v6M6.500 18v3M17.500 18v3', 'M6.500 14.500h2.500v1.500H6.500zM15 14.500h2.500v1.500H15z'],
  metro: ['M8 2.500h8l3.500 3.500v9.500L17 18H7l-2.500-2.500V6Z', 'M4.500 11.500h15M9 18l-3 4M15 18l3 4', 'M7 13.500h2.500V15H7zM14.500 13.500H17V15h-2.500zM10 5h4v1.500h-4z'],
  stop: ['M5 3h14v9H5z', 'M12 12v9M8 21h8', 'M8 6h8v1.500H8zM8 8.500h5V10H8z'],
  find: ['M8 3.500h5.500l3.500 3.500v5.500L13.500 16H8l-3.500-3.500V7Z', 'M15.500 14.500 21 20', ''],
  bell: ['M9.500 4h5L18 7.500V13l2 3v1.500H4V16l2-3V7.500Z', 'M12 4V2', 'M10 19.500h4V21h-4z'],
  back: ['', 'M15 4.500 7.500 12l7.500 7.500', ''],
  go: ['', 'M9 4.500 16.500 12 9 19.500', ''],
  star: ['M12 3.200l2.700 5.600 6.100.8-4.500 4.200 1.100 6.100L12 17l-5.400 2.900 1.100-6.100-4.500-4.200 6.100-.8Z', '', ''],
  swap: ['', 'M8 20V4.500M3.500 9 8 4.500 12.500 9M16 4v15.500M11.500 15l4.500 4.500 4.500-4.500', ''],
  loc: ['M20.500 3.500 3.500 10.500l7 3 3 7Z', '', ''],
  bike: ['M4.500 14h2.500l1.500 1.500v2.500L7 19.500H4.500L3 18v-2.500ZM17 14h2.500l1.500 1.500v2.500l-1.500 1.500H17L15.500 18v-2.500Z', 'M5.700 16.700 8.500 11h6.500l3.300 5.700M12.500 7H15l3 7', 'M5.500 9.500h6V11h-6z'],
  walk: ['', 'M12.500 8 11 14.500M12.500 8 8.500 10v3.500M12.500 8l3 3.500H18M11 14.500 8 21.500M11 14.500l3.500 2.500.5 4.500', 'M11.500 2.500h3v3h-3z'],
  clock: ['M8.200 3h7.600L21 8.200v7.600L15.800 21H8.200L3 15.800V8.200Z', 'M12 7.500V12h4', ''],
  gear: ['M12 4.500h6v6h-6zM6 13.500h6v6H6z', 'M3 7.500h9M18 7.500h3M3 16.500h3M12 16.500h9', ''],
  moon: ['M13.500 3 8 4.500 4 9v6l4.500 5H15l5-4.500-6-.5-3.500-4v-5Z', '', 'M17 5h2v2h-2z'],
  home: ['M4 10.500 12 3.500l8 7V20.500H4Z', 'M10 20.500V14h4v6.500', ''],
  work: ['M3 8h18v12H3z', 'M9 8V4.500h6V8M3 13h7M14 13h7', 'M10.500 12h3v2.500h-3z'],
  flag: ['M6 4h13l-3 4.500 3 4.500H6Z', 'M6 2.500V21.500', ''],
  off: ['M8 2.500h8L20 6.500V13l-8 8.500L4 13V6.500Z', 'M2.500 4.500 20 22', ''],
  tree: ['M9 2.500h6L19.500 7v5L16 15.500H8L4.500 12V7Z', 'M12 8.500V21.500M12 13l3-2.500M8.500 21.500h7', ''],
  bag: ['M5 8h14l1 12.500H4Z', 'M9 11V5.500l2-2h2l2 2V11', ''],
};

// e faces right (w mirrors it), s comes towards you, n goes away
const VEHICLES = {
  bus: {
    e: [
      '.BBBBBBBBBBBBBBBBBBBBBBBB.',
      'BBBBBBBBBBBBBBBBBBBBYYYYBB',
      'BWWWBWWWBWWWBWWWBWWWBWWWBB',
      'BWWWBWWWBWWWBWWWBWWWBWWWWB',
      'BWWWBWWWBWWWBWWWBWWWBWWWWB',
      'BBBBBBBBBBBBBBBBBBBBBBBBBB',
      'SSSSSSSSSSSSSSSSSSSSSSSSSS',
      'BBBBBBBBBBBBBBBBBBBBBBBBBB',
      'RBBBBBbBBBBBBBBBBBBBbBBBBL',
      'bbOOOObbbbbbbbbbbbbOOOObbb',
      '..KMMK.............KMMK...',
      '...KK...............KK....',
    ],
    s: [
      '..BBBBBBBBBB..',
      '.BBBBBBBBBBBB.',
      '.BYYYYYYYYYYB.',
      '.BYYYYYYYYYYB.',
      '.BBBBBBBBBBBB.',
      '.BWWWWWWWWWWB.',
      'bBWWWWWWWWWWBb',
      'bBWWWWWWWWWWBb',
      '.BWWWWWWWWWWB.',
      '.BBBBBBBBBBBB.',
      '.SSSSSSSSSSSS.',
      '.BLLBOOOOBLLB.',
      '.BBBBBBBBBBBB.',
      '.bbbbbbbbbbbb.',
      '..KKK....KKK..',
      '..KKK....KKK..',
    ],
    n: [
      '..BBBBBBBBBB..',
      '.BBBBBBBBBBBB.',
      '.BBBBBBBBBBBB.',
      '.BBWWWWWWWWBB.',
      '.BBWWWWWWWWBB.',
      '.BBWWWWWWWWBB.',
      '.BBBBBBBBBBBB.',
      '.SSSSSSSSSSSS.',
      '.BBbbbbbbbbBB.',
      '.BBbbbbbbbbBB.',
      '.BRRBYYYYBRRB.',
      '.BRRBYYYYBRRB.',
      '.BBBBBBBBBBBB.',
      '.bbbbbbbbbbbb.',
      '..KKK....KKK..',
      '..KKK....KKK..',
    ],
  },
  metro: {
    e: [
      '.SSSSSSSSSSSSSSS...SSSSSSSSSSSSSSS.',
      'BBBBBBBBBBBBBBBBB.BBBBBBBBBBBBBBBBB',
      'BWWBWWWBWWWBWWWBB.BWWBWWWBWWWBWWWBW',
      'BWWBWWWBWWWBWWWBB.BWWBWWWBWWWBWWWBW',
      'BWWBWWWBWWWBWWWBB.BWWBWWWBWWWBWWWBW',
      'BBBBBBBBBBBBBBBBB.BBBBBBBBBBBBBBBBB',
      'bbbbbbbbbbbbbbbbbObbbbbbbbbbbbbbbbb',
      'BBBBBBBBBBBBBBBBBOBBBBBBBBBBBBBBBBL',
      'bbbbbbbbbbbbbbbbb.bbbbbbbbbbbbbbbbb',
      '..KKK.......KKK.....KKK.......KKK..',
    ],
    s: [
      '..SSSSSSSS..',
      '.BBBBBBBBBB.',
      '.BBbbbbbbBB.',
      '.BBbbbbbbBB.',
      '.BBBBBBBBBB.',
      '.BBbbbbbbBB.',
      '.BBbbbbbbBB.',
      '.BBBBBBBBBB.',
      '...OOOOOO...',
      '..SSSSSSSS..',
      '.BBBBBBBBBB.',
      '.BBbbbbbbBB.',
      '.BBBBBBBBBB.',
      'BBBBBBBBBBBB',
      'BWWWWWWWWWWB',
      'BWWWWWWWWWWB',
      'BWWWWWWWWWWB',
      'BBBBBBBBBBBB',
      'BLLBBBBBBLLB',
      'bbbbbbbbbbbb',
      '.KK......KK.',
    ],
    n: [
      '..SSSSSSSS..',
      '.BBBBBBBBBB.',
      '.BBbbbbbbBB.',
      '.BBbbbbbbBB.',
      '.BBBBBBBBBB.',
      '.BBbbbbbbBB.',
      '.BBbbbbbbBB.',
      '.BBBBBBBBBB.',
      '...OOOOOO...',
      '..SSSSSSSS..',
      '.BBBBBBBBBB.',
      '.BBbbbbbbBB.',
      '.BBBBBBBBBB.',
      'BBBBBBBBBBBB',
      'BBBWWWWWWBBB',
      'BBBWWWWWWBBB',
      'BBBBBBBBBBBB',
      'BBBBYYYYBBBB',
      'BRRBBBBBBRRB',
      'bbbbbbbbbbbb',
      '.KK......KK.',
    ],
  },
};

// the big bus of the street scene, drawn facing right and shown mirrored
const STREET_BUS = [
  '............................',
  '..BBBBBBBBBBBBBBBBBBBBBBBB..',
  '.BBYYYYBBBBBBBBBBBBBBBBBBBB.',
  '.BWWWBWWWBWWWBWWWBWWWBWWWBB.',
  '.BWWWBWWWBWWWBWWWBWWWBWWWBBL',
  '.BWWWBWWWBWWWBWWWBWWWBWWWBBL',
  '.BBBBBBBBBBBBBBBBBBBBBBBBBB.',
  '.SSSSSSSSSSSSSSSSSSSSSSSSSS.',
  '.BBBBBBBBBBBBBBBBBBBBBBBBBB.',
  '.BBBBBbBBBBBBBBBBBBBBbBBBBBL',
  '..OOOBBBBBBBBBBBBBBBBOOO....',
  '..KKKK............KKKK......',
  '..KMMK............KMMK......',
];

const esc = s => String(s ?? '').replace(/[&<>"']/g, c => `&#${c.charCodeAt()};`);
const motionQuery = matchMedia('(prefers-reduced-motion: reduce)');
const still = () => motionQuery.matches || document.body.classList.contains('still');

// ---- icons ----
export const ic = (name, cls = '') => {
  const [t, l, s] = ICONS[name] || ICONS.near;
  return `<svg class="ic ${cls}" viewBox="0 0 24 24" aria-hidden="true">${t && `<path class="it1" d="${t}"/>`}${l && `<path d="${l}"/>`}${s && `<path class="is1" d="${s}"/>`}</svg>`;
};

// ---- liveries: keyed by service tag or metro line ----
const BASE = { B: '#3d63e0', b: '#2a48b0', Y: '#f0c93a', W: '#ffe9a3', S: '#c9d6ff', K: '#050505', M: '#8a8a8a', L: '#fffbe0', O: '#2c2c2c', R: '#ff5a5a' };
const metroPal = (B, b) => ({ ...BASE, B, b, S: '#e9ecf5', W: '#fff3c4' });
const PAL = {
  ordinary: BASE,
  feeder: { ...BASE, B: '#d98324', b: '#a35d12', Y: '#fff0c9', S: '#ffe2bd' },
  ac: { ...BASE, B: '#159a8a', b: '#0c6b60', S: '#c5f3ec' },
  airport: { ...BASE, B: '#e0503f', b: '#9c2f24', S: '#ffd5cc' },
  Purple: metroPal('#a56bf0', '#6c3aa8'),
  Green: metroPal('#35b055', '#1c6b31'),
  Yellow: metroPal('#e8c52b', '#9a7e0c'),
  Pink: metroPal('#ec6aa8', '#a53a70'),
};

// horizontal runs of one colour: calls put(x, y, width, letter)
function runs(rows, put) {
  rows.forEach((r, y) => {
    for (let x = 0; x < r.length;) {
      const c = r[x];
      let n = 1;
      while (r[x + n] === c) n++;
      if (c !== '.') put(x, y, n, c);
      x += n;
    }
  });
}
// the shape with a 1 px dark edge around it, as rows 2 px wider and taller
function outlined(rows) {
  const at = (x, y) => (rows[y]?.[x] ?? '.') !== '.', out = [];
  for (let y = -1; y <= rows.length; y++) {
    let s = '';
    for (let x = -1; x <= rows[0].length; x++) s += at(x, y) ? rows[y][x] : at(x + 1, y) || at(x - 1, y) || at(x, y + 1) || at(x, y - 1) ? '#' : '.';
    out.push(s);
  }
  return out;
}
const shapes = {};
const shape = (kind, dir) => shapes[kind + dir] ??= outlined(VEHICLES[kind][dir === 'w' ? 'e' : dir]);
const ink = (pal, c) => c === '#' ? '#0b0b0b' : (PAL[pal] || BASE)[c];

const bodies = {};
export function veh(kind, pal, dir = 'e', scale = 1.15, css = '') {
  const rows = shape(kind, dir), w = rows[0].length, h = rows.length, key = kind + pal + dir;
  if (!bodies[key]) {
    let s = '';
    runs(rows, (x, y, n, c) => { s += `<rect x="${x}" y="${y}" width="${n}" height="1" fill="${ink(pal, c)}"/>`; });
    bodies[key] = dir === 'w' ? `<g transform="translate(${w} 0) scale(-1 1)">${s}</g>` : s;
  }
  return `<svg class="bus" width="${+(w * scale).toFixed(2)}" height="${+(h * scale).toFixed(2)}" viewBox="0 0 ${w} ${h}" shape-rendering="crispEdges" aria-hidden="true"${css && ` style="${css}"`}>${bodies[key]}</svg>`;
}
export function vehCanvas(kind, pal, dir, px = 4) {
  const rows = shape(kind, dir), w = rows[0].length, cv = document.createElement('canvas');
  cv.width = w * px; cv.height = rows.length * px;
  const c = cv.getContext('2d');
  runs(rows, (x, y, n, k) => { c.fillStyle = ink(pal, k); c.fillRect((dir === 'w' ? w - x - n : x) * px, y * px, n * px, px); });
  return cv;
}

// ---- the five streets, 131 art pixels wide ----
export const STREETS = ['vidhanaSoudha', 'lalbagh', 'palace', 'techPark', 'temple'];
const W = 131;
const r = (c, x, y, w, h, col) => { c.fillStyle = col; c.fillRect(x, y, w, h); };
const CLOUDS = [[12, 0, 16], [16, -2, 8], [88, 7, 20], [93, 5, 9]];
function sky(c, g, clouds, top, band, cloud) {
  r(c, 0, 0, W, g, top); r(c, 0, g - 34, W, 34, band);
  for (const [x, dy, w] of CLOUDS) r(c, x, clouds + dy, w, 2, cloud);
}
// plain blocks with a scatter of lit windows
function blocks(c, g, at, wall, lit) {
  for (const [x, w, q] of at) {
    r(c, x, g - q, w, q, wall);
    for (let i = 2; i < w - 2; i += 3) for (let j = 3; j < q - 3; j += 4) if ((x + i * 7 + j * 3) % 5 < 2) r(c, x + i, g - q + j, 1, 2, lit);
  }
}
const BACK = {
  vidhanaSoudha(c, g, cl) {
    sky(c, g, cl, '#1b2550', '#243063', '#3a4a8a');
    blocks(c, g, [[0, 9, 18], [10, 7, 26], [18, 11, 14], [96, 9, 24], [106, 8, 16], [115, 16, 30]], '#1a2450', '#ffe9a3');
    for (const [x, y, w, h, col] of [[40, 13, 46, 13, '#4a568f'], [43, 17, 40, 4, '#56639f'], [57, 22, 12, 5, '#56639f'], [59, 25, 8, 3, '#6673b0'], [62, 28, 2, 3, '#f0c93a']]) r(c, x, g - y, w, h, col);
    for (let i = 42; i < 85; i += 5) r(c, i, g - 12, 2, 12, '#8290c9');
    r(c, 0, g - 33, W, 2, '#39477f');
    for (let p = 8; p < W; p += 34) r(c, p, g - 31, 2, 31, '#2e3b70');
  },
  // early morning at the Glass House
  lalbagh(c, g, cl) {
    sky(c, g, cl, '#164049', '#1f5a5c', '#3c7f80');
    r(c, 101, g - 36, 8, 10, '#ffdf9e'); r(c, 100, g - 35, 10, 8, '#ffdf9e');
    for (const [x, w, q] of [[0, 34, 8], [4, 24, 12], [10, 12, 15], [98, 33, 7], [106, 25, 11]]) r(c, x, g - q, w, q, '#1a4a44');
    const frame = '#e3f3ec';
    for (const [x, y, w, h] of [[31, 9, 70, 9], [38, 13, 56, 4], [42, 16, 48, 3], [48, 19, 36, 3], [55, 25, 22, 6], [59, 28, 14, 3]]) { r(c, x, g - y, w, h, '#7cc4b4'); r(c, x, g - y, w, 1, frame); }
    r(c, 31, g - 4, 70, 4, '#5ca396');
    for (let x = 31; x <= 101; x += 7) r(c, x, g - 9, 1, 9, frame);
    for (let x = 45; x <= 87; x += 7) r(c, x, g - 16, 1, 7, frame);
    r(c, 65, g - 31, 2, 3, frame); r(c, 62, g - 7, 8, 7, '#1a4a44');
  },
  // Bangalore Palace at sunset
  palace(c, g, cl) {
    sky(c, g, cl, '#3a1e45', '#6b2e52', '#8a4463');
    r(c, 0, g - 20, W, 20, '#96414e'); r(c, 0, g - 9, W, 9, '#bc5f45');
    for (const [x, y, w, h] of [[96, 25, 12, 20], [94, 23, 16, 16], [92, 20, 20, 10]]) r(c, x, g - y, w, h, '#ffb862');
    const wall = '#5b4860', dark = '#473850', lit = '#ffe0a0';
    const tower = (x, w, q, col) => { r(c, x, g - q, w, q, col); for (let i = 0; i < w; i += 2) r(c, x + i, g - q - 1, 1, 1, col); };
    tower(32, 62, 11, wall); tower(34, 9, 23, dark); tower(83, 9, 23, dark); tower(47, 7, 17, dark); tower(71, 7, 17, dark); tower(57, 11, 29, wall);
    for (const [x, y] of [[37, 19], [40, 19], [37, 12], [86, 19], [89, 12], [50, 13], [74, 13], [60, 25], [64, 25], [60, 18], [64, 18]]) r(c, x, g - y, 1, 3, lit);
    for (const x of [45, 50, 73, 78]) r(c, x, g - 7, 2, 3, lit);
    r(c, 60, g - 8, 5, 8, '#2c2035'); r(c, 62, g - 35, 1, 5, dark); r(c, 63, g - 35, 4, 2, '#f0c93a');
  },
  // an Outer Ring Road tech park in the rain
  techPark(c, g, cl) {
    sky(c, g, cl, '#1b2833', '#243642', '#3a4f5c');
    blocks(c, g, [[0, 8, 13], [18, 12, 17], [110, 10, 18], [120, 11, 12]], '#1e2e39', '#6f8b97');
    const glass = (x, w, q, body, pane) => {
      r(c, x, g - q, w, q, body);
      for (let j = 2; j < q - 3; j += 3) for (let i = 1; i < w - 2; i += 3) r(c, x + i, g - q + j, 2, 2, (x * 3 + i * 5 + j * 7) % 11 < 4 ? '#ffe9a3' : pane);
    };
    glass(33, 20, 33, '#2e5666', '#4f8899'); glass(59, 29, 23, '#2a4b5e', '#477b91'); glass(93, 14, 39, '#2f5a66', '#569099');
    r(c, 53, g - 17, 6, 4, '#3e6a7a'); r(c, 53, g - 16, 6, 1, '#ffe9a3'); r(c, 59, g - 25, 29, 2, '#4f8899');
    r(c, 99, g - 44, 1, 5, '#6f8b97'); r(c, 70, g - 6, 8, 6, '#ffe9a3'); r(c, 73, g - 6, 1, 6, '#2a4b5e');
  },
  // a temple street in the evening
  temple(c, g, cl) {
    sky(c, g, cl, '#2a1a46', '#3d2560', '#54387c');
    r(c, 104, g - 39, 6, 8, '#fff1c9'); r(c, 103, g - 38, 8, 6, '#fff1c9');
    for (const [x, w, q] of [[0, 18, 11], [20, 17, 9], [92, 16, 10], [110, 21, 12]]) {
      r(c, x, g - q, w, q, '#4a2f5e'); r(c, x - 1, g - q - 2, w + 2, 2, '#9c4a35'); r(c, x + 1, g - q - 3, w - 2, 1, '#9c4a35');
      for (let i = 3; i < w - 3; i += 5) r(c, x + i, g - q + 3, 2, 3, '#ffd98a');
    }
    r(c, 45, g - 11, 40, 11, '#8a5f45'); r(c, 45, g - 11, 40, 1, '#c99a6b'); r(c, 61, g - 8, 8, 8, '#2a1a46'); r(c, 63, g - 6, 4, 6, '#ffc75a');
    ['#d98324', '#2c9c8a', '#c2477f', '#4e74e0', '#d98324'].forEach((col, i) => {
      const w = 34 - i * 5, x = Math.round(65 - w / 2), y = g - 15 - i * 4;
      r(c, x, y, w, 4, col); r(c, x, y, w, 1, '#f0c93a');
      for (let k = 2; k < w - 1; k += 4) r(c, x + k, y + 2, 1, 1, '#fff1c9');
    });
    r(c, 60, g - 33, 10, 2, '#f0c93a');
    for (const x of [61, 64, 68]) r(c, x, g - 35, 1, 2, '#f0c93a');
  },
};
const LEAF = { lalbagh: ['#2c7a45', '#3f9a58'], palace: ['#3b4a36', '#55613f'], techPark: ['#1c4a3c', '#27604c'] };
const BULBS = ['#ffc75a', '#ff7a7a', '#7ce0b0', '#8fb0ff'], SAG = [0, 1, 2, 3, 2, 1];
// what moves in each street besides the bus; v runs 0..1 every 26 s
function life(c, g, name, v) {
  if (name === 'lalbagh' || name === 'palace') {
    const col = name === 'lalbagh' ? '#d8efe6' : '#2c2035';
    for (const [dx, dy] of [[0, 0], [9, 3], [16, -1]]) {
      const x = Math.round(v * 190 - 40 + dx), y = g - 36 + dy + Math.floor((v * 12 + dx) % 2), up = Math.floor(v * 90 + dx) % 2 ? 1 : -1;
      r(c, x, y, 1, 1, col); r(c, x - 1, y + up, 1, 1, col); r(c, x + 1, y + up, 1, 1, col);
    }
  } else if (name === 'techPark') {
    for (let i = 0; i < 34; i++) { const fall = (v * 40 + i * .37) % 1; r(c, Math.round((i * 29) % 131 - fall * 4), Math.round(fall * (g + 2)), 1, 3, '#6f9bb088'); }
  } else if (name === 'temple') {
    for (let i = 0; i < 19; i++) {
      if (i > 6 && i < 12) continue; // behind the tower
      const sag = SAG[i % 6], on = (i + Math.floor(v * 26)) % 3 !== 0;
      r(c, i * 7, g - 25 + sag, 7, 1, '#1c1230'); r(c, i * 7 + 3, g - 24 + sag, 1, 2, on ? BULBS[i % 4] : '#6a5580');
    }
  }
}
function front(c, h, name, v, person, bus) {
  const g = h - 13;
  if (name === 'vidhanaSoudha' && v < .45) {
    const mx = Math.round(140 - 370 * v / .45);
    for (let k = 0; k < 2; k++) {
      const x = mx + k * 36;
      r(c, x, g - 43, 35, 10, '#9b5de5'); r(c, x, g - 35, 35, 2, '#6c3aa8');
      for (let w = 3; w < 33; w += 5) r(c, x + w, g - 41, 3, 3, '#ffe9a3');
    }
  }
  const [leaf, top] = LEAF[name] || ['#1d5a36', '#27704a'];
  for (const [x, q] of [[28, 9], [86, 10], [124, 9]]) {
    r(c, x, g - 8, 2, 8, '#4a3526'); r(c, Math.round(x - q / 2), g - 17, q + 2, 10, leaf); r(c, Math.round(x - q / 2 + 2), g - 20, q - 2, 4, top);
  }
  life(c, g, name, v);
  r(c, 0, g, W, 2, '#5a6078'); r(c, 0, g + 2, W, 11, '#17181c');
  for (let x = 3; x < W; x += 14) r(c, x, g + 7, 7, 1, '#f0c93a');
  r(c, 11, g - 19, 1, 19, '#c9ced8'); r(c, 6, g - 25, 11, 8, '#4ade80'); r(c, 8, g - 23, 7, 3, '#0e0e0e'); r(c, 8, g - 19, 1, 1, '#0e0e0e'); r(c, 14, g - 19, 1, 1, '#0e0e0e');
  if (person) {
    r(c, 2, g - 11, 4, 4, '#b07a52'); r(c, 2, g - 12, 4, 1, '#1f1f1f'); r(c, 1, g - 7, 6, 5, '#7c9bff'); r(c, 2, g - 2, 1, 2, '#34508a'); r(c, 5, g - 2, 1, 2, '#34508a');
    if (name === 'techPark') { r(c, 4, g - 15, 1, 9, '#c9ced8'); r(c, 0, g - 16, 9, 2, '#e0565b'); r(c, 2, g - 17, 5, 1, '#e0565b'); }
  }
  if (bus) runs(STREET_BUS, (x, y, n, k) => r(c, bus.x + 28 - x - n, g - 5 + bus.bob + y, n, 1, ink(bus.tag, k)));
}

export function street({ id = '', h = 56, street: name = STREETS[0], tag = '', eta = '', clouds = 9, person = 1 } = {}) {
  ensureLoop();
  return `<canvas class="sc" width="${W}" height="${h}" style="aspect-ratio:${W}/${h}" data-id="${esc(id)}" data-street="${name}" data-h="${h}" data-tag="${esc(tag)}" data-eta="${eta ?? ''}" data-clouds="${clouds}" data-person="${person ? 1 : 0}" aria-hidden="true"></canvas>`;
}

const scenes = new WeakMap(), rolledIn = new Set(), backs = new Map();
function backdrop(name, h, clouds) {
  const key = `${name}|${h}|${clouds}`;
  if (!backs.has(key)) {
    const b = document.createElement('canvas'); b.width = W; b.height = h;
    BACK[name](b.getContext('2d'), h - 13, clouds);
    backs.set(key, b);
  }
  return backs.get(key);
}
function drawStreet(cv, now, calm) {
  const d = cv.dataset, h = +d.h || 56, name = BACK[d.street] ? d.street : STREETS[0];
  let s = scenes.get(cv);
  if (!s) scenes.set(cv, s = { eta: null, inAt: -1e9, goneAt: null, tag: '', sig: '' });
  const sig = `${name}|${h}|${d.tag}|${d.eta}|${d.gone}|${d.clouds}|${d.person}`;
  if (calm && s.sig === sig) return;
  const gone = d.gone === '1', to = gone ? 0 : d.eta !== '' && isFinite(d.eta) ? Math.max(0, +d.eta) : s.want;
  if (d.tag && s.tag !== d.tag + d.id) {
    s.tag = d.tag + d.id; s.eta = null;
    if (gone) s.goneAt = -1e9;
    else if (!rolledIn.has(d.id)) { rolledIn.add(d.id); s.inAt = now; }
  }
  if (to != null) { s.want = to; s.eta = s.eta == null || calm ? to : Math.abs(to - s.eta) < 2 ? to : s.eta + (to - s.eta) * .14; }
  if (gone) s.goneAt ??= now; else s.goneAt = null;
  s.sig = sig;
  let bus = null;
  const out = s.goneAt == null ? 0 : calm ? 1 : Math.min(1, (now - s.goneAt) / 620);
  if (d.tag && s.eta != null && out < 1) {
    const into = calm ? 1 : Math.min(1, (now - s.inAt) / 1300);
    const shift = 130 * (1 - into) ** 4 - 175 * out ** 3;
    bus = { tag: d.tag, x: Math.round(14 + Math.min(1, s.eta / 900) * 112 + shift), bob: calm ? 0 : Math.floor(now / 250) % 2 };
  }
  if (cv.height !== h) cv.height = h;
  const c = cv.getContext('2d');
  c.drawImage(backdrop(name, h, +d.clouds || 9), 0, 0);
  front(c, h, name, calm ? .7 : now / 26000 % 1, d.person !== '0', bus);
}
let looping = false, lastFrame = 0;
function ensureLoop() { if (!looping) { looping = true; requestAnimationFrame(frame); } }
function frame(now) {
  requestAnimationFrame(frame);
  if (document.hidden || now - lastFrame < 80) return;
  lastFrame = now;
  const calm = still();
  for (const cv of document.querySelectorAll('canvas.sc')) {
    const b = cv.getBoundingClientRect();
    if (b.bottom > 0 && b.top < innerHeight && b.width) drawStreet(cv, now, calm);
  }
}

// ---- a vehicle driving along a short road while something loads ----
export const loader = (tag = 'ordinary', kind = 'bus') =>
  `<div class="loader" role="status" aria-label="Loading"><i></i><div><span>${veh(kind, tag, 'e', 1.5)}</span></div></div>`;

// ---- the button that turns into a road ----
export const rideButton = (text, { act, tag = 'ordinary', kind = 'bus', disabled = false } = {}) =>
  `<button class="ride" data-ride="${esc(act)}" data-tag="${esc(tag)}" data-kind="${kind}"${disabled ? ' disabled' : ''}><span class="lab">${veh(kind, tag, 'e', 1)}<span class="el">${esc(text)}</span></span></button>`;

// timers instead of frames decide when a step is over, so a hidden tab still gets to the next screen
const run = (ms, step) => new Promise(done => {
  const t0 = performance.now(); let over = false;
  const end = () => { if (!over) { over = true; step(1); done(); } };
  setTimeout(end, ms + 60);
  (function f() { if (over) return; const k = (performance.now() - t0) / ms; if (k >= 1) return end(); step(k); requestAnimationFrame(f); })();
});
export async function ride(btn, action) {
  if (btn.dataset.riding || btn.disabled) return;
  if (still()) { btn.dataset.riding = '1'; try { (await action())?.(); } finally { delete btn.dataset.riding; } return; }
  btn.dataset.riding = '1';
  try { navigator.vibrate?.(12); } catch {}
  const w = btn.clientWidth, lab = btn.querySelector('.lab'), road = document.createElement('div'), kind = btn.dataset.kind || 'bus';
  road.className = 'ride-road';
  road.innerHTML = `<i></i><b>${veh(kind, btn.dataset.tag, 'e', 2.1)}</b>`;
  btn.append(road);
  const bus = road.lastChild, busW = bus.firstChild.getBoundingClientRect().width, start = -busW - 8, mid = w / 2 - busW / 2;
  const enter = k => {
    const e = 1 - (1 - k) ** 3, x = start + (mid - start) * e;
    btn.style.setProperty('--in', e);
    bus.style.transform = `translateX(${x}px)`;
    if (lab) { lab.style.transform = `translateX(${Math.max(0, x + busW - w * .18) * 1.15}px)`; lab.style.opacity = Math.max(0, 1 - k * 1.15); }
  };
  let then = null, failed = null;
  try {
    const work = Promise.resolve().then(action).catch(e => { failed = e; return null; });
    await run(460, enter);
    then = await work;
    await run(360, k => { bus.style.transform = `translateX(${mid + (w / 2 + busW) * k ** 3}px)`; });
    then?.();
  } finally {
    delete btn.dataset.riding;
    road.remove();
    btn.style.removeProperty('--in');
    if (lab) { lab.style.transform = ''; lab.style.opacity = ''; }
  }
  if (failed) throw failed;
}

// ---- a ring of pixels thrown out of a saved star ----
export function burst(el) {
  if (!el || still()) return;
  const b = el.getBoundingClientRect(), box = document.createElement('div');
  box.style.cssText = `position:fixed;left:${b.left + b.width / 2}px;top:${b.top + b.height / 2}px;width:0;height:0;z-index:99;pointer-events:none`;
  for (let i = 0; i < 10; i++) {
    const p = document.createElement('i'), a = i * Math.PI / 5 + .2, d = i % 2 ? .72 : 1;
    const at = (q, s) => `translate(${Math.cos(a) * q * d}px,${Math.sin(a) * q * d}px) scale(${s})`;
    p.style.cssText = `position:absolute;left:-2.25px;top:-2.25px;width:4.5px;height:4.5px;background:${i % 2 ? '#7c9bff' : '#f0c93a'}`;
    p.animate([{ transform: at(9, 1) }, { transform: at(29, 0) }], { duration: 560, easing: 'cubic-bezier(.33,1,.68,1)', fill: 'forwards' });
    box.append(p);
  }
  document.body.append(box);
  el.querySelector('.ic')?.animate([{ transform: 'scale(.5)' }, { transform: 'none' }], { duration: 373, easing: 'cubic-bezier(.34,1.56,.64,1)' });
  setTimeout(() => box.remove(), 600);
}
