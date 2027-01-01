const $ = id => document.getElementById(id), still = matchMedia('(prefers-reduced-motion:reduce)').matches;
const clamp = (v, a = 0, b = 1) => v < a ? a : v > b ? b : v, ramp = (v, a, b) => { v = clamp((v - a) / (b - a)); return v * v * (3 - 2 * v); };
const seen = {};                                  // which parts are on screen
const eye = new IntersectionObserver(es => es.forEach(e => { seen[e.target.id] = e.isIntersecting; }));

// ---- The opening: IMSAI, mist, bench ----------------------------------
const hero = $('top'), stage = hero.querySelector('.stage'), photo = hero.querySelector('.photo'), fog = hero.querySelector('.fog'), shade = hero.querySelector('.shade');
const im = $('imsai'), ix2 = im.getContext('2d'), say1 = hero.querySelector('.say1'), say2 = hero.querySelector('.say2');
const CASE = { x: 385, y: 430, w: 450, h: 234 };  // the case front in the photo
let IW = 0, IH = 0, ix0 = 0, iy0 = 0, plate = null, W = 0, H = 0;
const imz = new Z80(PROGRAMS[0].code, 0x100), lvl = new Float32Array(44), duty = new Float32Array(44);

(function mist() {                                // soft tileable clouds
  const c = document.createElement('canvas'); c.width = 450; c.height = 300;
  const g = c.getContext('2d'); let s = 7; const rnd = () => (s = s * 16807 % 2147483647) / 2147483647;
  for (let i = 0; i < 90; i++) {
    const x = rnd() * 450, y = rnd() * 300, r = 30 + rnd() * 80, a = .05 + rnd() * .1;
    for (const dx of [-450, 0, 450]) for (const dy of [-300, 0, 300]) {
      const q = g.createRadialGradient(x + dx, y + dy, 0, x + dx, y + dy, r);
      q.addColorStop(0, `rgba(214,225,233,${a})`); q.addColorStop(1, 'rgba(214,225,233,0)');
      g.fillStyle = q; g.fillRect(x + dx - r, y + dy - r, 2 * r, 2 * r);
    }
  }
  const u = `url(${c.toDataURL()})`; fog.querySelectorAll('i').forEach(i => { i.style.backgroundImage = u; });
})();

// The IMSAI is drawn in units of a 1435 x 732 picture whose corner is at (90, 80).
const OX = 90, OY = 80, PW = 1435, PH = 732;
const eightX = (a, b) => [...Array(8)].map((_, i) => a + (b - a) * i / 7);
const LAMP = [];
for (const [a, b, y] of [[234, 586, 363], [240, 584, 443], [684, 1021, 443], [247, 586, 522], [685, 1021, 522]]) for (const x of eightX(a, b)) LAMP.push([x, y]);
for (const x of [1225, 1272, 1322, 1372]) LAMP.push([x, 526]);
function drawPlate(k) {
  const c = document.createElement('canvas'); c.width = PW * k; c.height = PH * k;
  const g = c.getContext('2d'); g.scale(k, k); g.translate(-OX, -OY); g.lineJoin = 'round';
  const poly = (f, ...p) => { g.fillStyle = f; g.beginPath(); for (let i = 0; i < p.length; i += 2) g.lineTo(p[i], p[i + 1]); g.closePath(); g.fill(); };
  const lin = (x0, y0, x1, y1, ...cs) => { const q = g.createLinearGradient(x0, y0, x1, y1); cs.forEach((v, i) => q.addColorStop(i / (cs.length - 1), v)); return q; };
  const down = (y0, y1, ...cs) => lin(0, y0, 0, y1, ...cs);
  const dot = (x, y, rx, ry, f) => { g.fillStyle = f; g.beginPath(); g.ellipse(x, y, rx, ry, 0, 0, 7); g.fill(); };
  // On the ground: shadow and feet
  g.save(); g.translate(808, 786); g.scale(1, .035); const sh = g.createRadialGradient(0, 0, 300, 0, 0, 700); sh.addColorStop(0, '#000c'); sh.addColorStop(1, '#0000'); g.fillStyle = sh; g.fillRect(-715, -700, 1430, 1400); g.restore();
  for (const x of [225, 820, 1393]) dot(x, 779, 19, 7, '#0a0a0b');
  // Lid, seen from a little above
  poly(lin(120, 0, 1500, 0, '#0f4c78', '#2f6c96', '#3d7aa3', '#2a6791', '#0f4a74'), 437, 96, 1190, 94, 1482, 288, 1491, 300, 124, 300, 133, 288);
  poly(down(94, 300, '#0b2f4a88', '#0b2f4a00', '#ffffff16'), 437, 96, 1190, 94, 1482, 288, 1491, 300, 124, 300, 133, 288);
  // Sides, then the black inside
  poly(lin(115, 0, 178, 0, '#0f6aa6', '#0a558a', '#073f69'), 115, 316, 152, 300, 180, 786, 155, 803);
  poly(lin(1435, 0, 1502, 0, '#052f50', '#094672', '#0f659f'), 1502, 316, 1466, 300, 1434, 786, 1457, 805);
  poly('#2d8ac4', 115, 316, 120, 312, 160, 801, 155, 803); poly('#2d8ac4', 1502, 316, 1497, 312, 1453, 803, 1457, 805);
  poly('#060709', 150, 302, 1469, 302, 1438, 780, 178, 780);
  // Black acrylic front, with the room reflected in it
  poly(down(303, 598, '#0d0f13', '#060709', '#0b0a0a', '#1d1813'), 163, 303, 1462, 303, 1444, 598, 176, 598);
  poly(down(303, 598, '#aebfd036', '#aebfd01c'), 164, 303, 506, 303, 466, 345, 466, 598, 176, 598);
  poly('#aebfd012', 1290, 303, 1462, 303, 1450, 520, 1390, 430);
  for (const [x, y, w] of [[214, 352, 392], [219, 432, 384], [224, 512, 380], [664, 432, 380], [664, 512, 380], [1204, 514, 190]]) { g.fillStyle = '#ffffff0b'; g.fillRect(x, y, w, 28); }
  // Lettering
  const T = '#eceef0', fam = ' Archivo,Arial,sans-serif';
  const t = (str, x, y, size = 12.5, al = 'center') => { g.fillStyle = T; g.textAlign = al; g.font = '650 ' + size + 'px' + fam; g.fillText(str, x, y); };
  const fit = (str, x0, x1, y, size, wt) => { g.fillStyle = T; g.textAlign = 'left'; g.font = wt + ' ' + size + 'px' + fam; const m = g.measureText(str).width; g.save(); g.translate(x0, y); g.scale((x1 - x0) / m, 1); g.fillText(str, 0, 0); g.restore(); };
  fit('IMSAI', 936, 1153, 372, 86, 700); fit('8080', 1196, 1381, 372, 86, 800);
  g.fillRect(939, 382.5, 296, 3); fit('MICROCOMPUTER  SYSTEM', 1240, 1373, 389, 11.5, 650);
  t('PROGRAMMED', 611, 366, 12.5, 'left'); t('OUTPUT', 611, 381, 12.5, 'left'); t('STATUS', 613, 446, 12.5, 'left'); t('BYTE', 613, 460, 12.5, 'left');
  t('DATA', 1057, 448, 12.5, 'left'); t('BUS', 1057, 463, 12.5, 'left'); t('HEXADECIMAL', 1059, 487, 10.5, 'left'); t('OCTAL', 1059, 503, 10.5, 'left');
  for (const x of [615, 1055]) { t('ADDRESS', x, 526, 11.5, 'left'); t('BUS', x, 541, 12.5, 'left'); }
  const L = eightX(233, 584), M = eightX(685, 1026);
  ['MEMR', 'INP', 'M1', 'OUT', 'HLTA', 'STACK', 'WO', 'INTA'].forEach((v, i) => t(v, L[i], 428)); g.fillRect(L[6] - 8, 414, 16, 1.6);
  for (let i = 0; i < 8; i++) {
    t('' + (7 - i), L[i] - 2, 398, 12); t('' + (7 - i), M[i], 430, 12);
    t('' + (15 - i), L[i] + 5, 557, 11.5); t('' + (7 - i), L[i] + 5, 571, 11.5); t('' + (7 - i), M[i], 559, 12);
    for (const Q of [L, M]) { t('84218421'[i], Q[i] + 2, 485, 11.5); t('21421421'[i], Q[i] + 2, 503, 11.5); }
  }
  g.fillStyle = T; g.fillRect(220, 560, 391, 2);
  for (const [x, w] of [[211, 399], [660, 394]]) { g.fillRect(x, 488, w, 2.4); g.fillRect(x, 478, 4, 22); g.fillRect(x + w - 3, 478, 4, 22); g.fillRect(x + w * .505, 478, 4, 11); g.fillRect(x + w * .25, 489, 4, 11); g.fillRect(x + w * .625, 489, 4, 11); }
  t('ADDRESS–PROGRAMMED  INPUT', 415, 585, 11.5); t('ADDRESS–DATA', 856, 585, 11.5);
  t('INTERRUPTS', 1219, 499, 8.8); t('ENABLED', 1219, 508, 8.8); t('RUN', 1275, 508); t('WAIT', 1325, 508); t('HOLD', 1374, 508);
  [['EXAMINE', 'EXAMINE|NEXT'], ['DEPOSIT', 'DEPOSIT|NEXT'], ['RESET', 'EXT. CLR.'], ['RUN', 'STOP'], ['SINGLE|STEP', 'SINGLE|STEP'], ['PWR ON', 'PWR OFF']].forEach(([u, d], i) => {
    const x = 1123 + i * 48.9; g.fillStyle = T; g.fillRect(x - 23, 569, 46, 2.6);
    const w = (str, y) => { const l = str.split('|'); l.forEach((v, j) => t(v, x, y + (l.length < 2 ? 0 : j ? 4 : -4.5), 9.2)); }; w(u, 561.5); w(d, 585);
  });
  // Dark metal below: posts between the switches, and the wells they sit in
  const metal = down(576, 780, '#45464a', '#38393b', '#323334', '#29292b');
  poly(metal, 163, 578, 215, 580, 215, 598, 612, 598, 612, 578, 658, 578, 658, 598, 1055, 598, 1055, 581, 1104, 581, 1104, 598, 1403, 598, 1403, 588, 1450, 588, 1433, 778, 180, 778);
  poly('#ffffff14', 180, 775, 1433, 775, 1433, 778, 180, 778);
  for (const [a, b] of [[215, 612], [658, 1055], [1104, 1401]]) { poly('#020203', a, 596, b, 596, b, 677, a, 677); g.fillStyle = '#a9a59c'; g.fillRect(a, 593.5, b - a, 2); }
  // Paddles: a short upright face, a bend, and a longer face leaning out at you
  const BLUE = ['#3f86e4', '#0f5fd0', '#0a55c2', '#1a6be0', '#5d9bf0', '#2b76df', '#04245c'], CRIM = ['#d2414b', '#b01c2a', '#a81825', '#cf2229', '#e8585c', '#d3303a', '#4a060d'];
  const pad = (x, w, blue, lean, bottom, up) => {
    const C = blue ? BLUE : CRIM, d = (x + w / 2 - 830) * lean, m = 638, y = bottom, r = x + w;
    if (up) {
      poly(down(604, m, C[1], C[0]), x + 2, 601, r + 1, 601, r - 1, m, x + 1, m); poly(down(m, y, C[4], C[0]), x + 1, m, r - 1, m, r + 1, y, x - 3, y); return;
    }
    poly(C[6], d > 0 ? x : r, m - 4, d > 0 ? x : r, y - 8, d > 0 ? x + d : r + d, y, d > 0 ? x + 6 : r - 6, m);
    g.save(); g.shadowColor = '#000a'; g.shadowBlur = 10 * k; g.shadowOffsetY = 5 * k; poly(C[2], x + d, y, r + d, y, r, m, x, m); g.restore();
    poly(C[0], x + 1, 600, r + 1, 600, r - 1, 608, x - 1, 608); poly(down(608, m, C[1], C[2]), x - 1, 608, r - 1, 608, r, m, x, m);
    poly(down(m, y - 6, C[2], C[3]), x, m, r, m, r + d, y - 6, x + d, y - 6); poly(down(y - 6, y, C[5], C[1]), x + d, y - 6, r + d, y - 6, r + d - .5, y, x + d + .5, y);
    g.lineWidth = 1; g.strokeStyle = C[4]; g.globalAlpha = .75; g.beginPath(); g.moveTo(x - 1, 608); g.lineTo(r - 1, 608); g.lineTo(r, m); g.lineTo(r + d, y - 6); g.lineTo(x + d, y - 6); g.stroke(); g.globalAlpha = 1;
  };
  for (let i = 0; i < 8; i++) { pad(218 + i * 49.1, 45, i < 4, .031, 688); pad(662 + i * 49.1, 45, i < 4, .031, 688); }
  // Farthest from the middle first, so that each one overlaps its neighbour
  for (let i = 5; i >= 0; i--) pad(1106 + i * 48.6, 44.5, i === 2 || i === 4, .036, i === 0 || i === 4 ? 680 : 673, i === 5);
  // Screws
  for (const [x, y] of [[182, 410], [633, 411], [1085, 413], [1437, 415], [190, 560], [635, 562], [1078, 563], [1425, 567]]) { dot(x, y, 9, 9, '#000'); dot(x, y, 7.5, 7.5, '#24272c'); dot(x - 1.5, y - 2, 4, 3.5, '#4c5158'); dot(x, y, 2.4, 2.4, '#050506'); }
  // Front edge of the lid, over everything
  g.strokeStyle = '#0d5f98'; g.lineWidth = 9; g.beginPath(); g.moveTo(119.5, 330); g.quadraticCurveTo(117, 301, 142, 300); g.lineTo(1474, 300); g.quadraticCurveTo(1500, 301, 1497.5, 330); g.stroke();
  g.strokeStyle = '#5fa9d8'; g.lineWidth = 1.6; g.beginPath(); g.moveTo(128, 297); g.lineTo(1488, 297); g.stroke();
  return c;
}
const glow = (() => {                             // one lamp, drawn once per colour
  const made = {};
  return rgb => made[rgb] || (made[rgb] = (() => {
    const c = document.createElement('canvas'); c.width = c.height = 64; const g = c.getContext('2d');
    const q = g.createRadialGradient(32, 32, 0, 32, 32, 32);
    q.addColorStop(0, '#fff'); q.addColorStop(.17, `rgba(${rgb},1)`); q.addColorStop(.36, `rgba(${rgb},.55)`); q.addColorStop(.6, `rgba(${rgb},.14)`); q.addColorStop(1, `rgba(${rgb},0)`);
    g.fillStyle = q; g.fillRect(0, 0, 64, 64); return c;
  })());
})();
function layout() {
  W = stage.clientWidth; H = stage.clientHeight;
  IW = Math.min(W * (W < 700 ? 1.02 : .84), H * (W < 700 ? 1 : 1.06)); IH = IW * PH / PW;
  ix0 = (W - IW) / 2; iy0 = clamp(H * (W < 700 ? .3 : .345) - IH / 2, 62, H);
  const d = Math.min(2, devicePixelRatio || 1), k = IW * d / PW;
  im.width = IW * d; im.height = IH * d; im.style.width = IW + 'px'; im.style.height = IH + 'px';
  im.style.left = ix0 + 'px'; im.style.top = iy0 + 'px'; plate = drawPlate(k); lamps(); scroll();
}
function lamps() {
  const k = im.width / PW, g = ix2; g.globalCompositeOperation = 'source-over'; g.globalAlpha = 1; g.clearRect(0, 0, im.width, im.height); g.drawImage(plate, 0, 0, im.width, im.height);
  g.fillStyle = '#3d0714'; for (const [x, y] of LAMP) { g.beginPath(); g.arc((x - OX) * k, (y - OY) * k, 7 * k, 0, 7); g.fill(); }
  g.globalCompositeOperation = 'lighter'; const s = glow('255,34,72');
  LAMP.forEach(([x, y], i) => { if (lvl[i] > .02) { g.globalAlpha = clamp(lvl[i]); g.drawImage(s, (x - OX - 30) * k, (y - OY - 30) * k, 60 * k, 60 * k); } });
}
function imsaiTick(n) {
  duty.fill(0);
  for (let j = 0; j < n; j++) {
    imz.step(); const z = imz, st = 1 | (z.fetch & 1 ? 0 : 1) << 2 | (z.rd ? 128 : 0) | 2;
    for (let b = 0; b < 8; b++) {
      const m = 128 >> b; if (z.port & m) duty[b]++; if ((z.rd ? 0xA2 : 0x82) & m || (b === 2 && z.fetch & 1)) duty[8 + b]++;
      if (z.data & m) duty[16 + b]++; if (z.addr >> 8 & m) duty[24 + b]++; if ((z.wr || z.rd ? z.addr : z.fetch) & m) duty[32 + b]++;
    }
  }
  duty[40] = duty[41] = n; duty[42] = n * .15;
  for (let i = 0; i < 44; i++) lvl[i] += (Math.sqrt(duty[i] / n) - lvl[i]) * .3;
}
function scroll() {
  const p = clamp(-hero.getBoundingClientRect().top / (hero.offsetHeight - H));
  // The photo starts with its case where the IMSAI stands, then draws back.
  const a = IW * .965 / CASE.w, b = W < H ? Math.max(W * .94 / CASE.w, H * .74 / 720) : Math.max(W / 1280, H / 720), e = still ? 1 : ramp(p, .42, .92), s = a * Math.pow(b / a, e);
  const cx = CASE.x + CASE.w / 2, cy = CASE.y + CASE.h / 2, tx = W / 2, ty = iy0 + IH * .64;
  const fx = clamp(W / 2 - cx * s, W - 1280 * s, 0), fy0 = ty - cy * s, fy = W < H ? Math.min(0, H * .7 - 720 * s) : clamp((H - 720 * s) * .5, H - 720 * s, 0);
  const x = Math.min(0, Math.max(W - 1280 * s, (tx - cx * s) * (1 - e) + fx * e)), y = Math.min(0, Math.max(W < H ? -1e4 : H - 720 * s, fy0 * (1 - e) + fy * e));
  photo.style.transform = `translate(${x}px,${y}px) scale(${s})`; photo.style.opacity = ramp(p, .34, .5);
  im.style.opacity = 1 - ramp(p, .24, .46); im.style.transform = still ? '' : `scale(${1 + .16 * ramp(p, 0, .46)})`;
  shade.style.opacity = Math.max(1 - ramp(p, .1, .3), ramp(p, .66, .88));
  fog.style.opacity = p < .4 ? .5 + .5 * ramp(p, .06, .38) : 1 - ramp(p, .46, .8);
  fog.style.backgroundColor = `rgba(188,202,212,${.8 * ramp(p, .16, .4) * (1 - ramp(p, .44, .7))})`;
  say1.style.opacity = 1 - ramp(p, .1, .24); say1.style.visibility = p > .25 ? 'hidden' : ''; say2.style.opacity = ramp(p, .72, .88); say2.style.visibility = p < .7 ? 'hidden' : '';
}
addEventListener('scroll', scroll, { passive: true });
new ResizeObserver(() => { if (stage.clientWidth !== W || Math.abs(stage.clientHeight - H) > 1) layout(); }).observe(stage);
eye.observe(hero); document.fonts.ready.then(layout); layout();
if (still) { imsaiTick(400); for (let i = 0; i < 20; i++) imsaiTick(50); lamps(); }

// The moving picture is put in once the page is up.
addEventListener('load', () => setTimeout(() => {
  if (still) return;
  const b = atob($('video').textContent), u = new Uint8Array(b.length); for (let i = 0; i < b.length; i++) u[i] = b.charCodeAt(i);
  const v = document.createElement('video'); v.muted = v.loop = v.playsInline = true; v.setAttribute('playsinline', ''); v.setAttribute('aria-hidden', 'true');
  v.style.opacity = 0; v.src = URL.createObjectURL(new Blob([u], { type: 'video/mp4' }));
  v.addEventListener('playing', () => { v.style.opacity = 1; }, { once: true }); photo.append(v); v.play().catch(() => {});
}, 400));

// ---- The lamp panel ----------------------------------------------------
const cv = $('panel'), pg = cv.getContext('2d');
const RED = '255,44,24', AMB = '255,140,40', BLU = '40,90,255', WHT = '235,240,255', GRN = '40,255,150', VIO = '190,170,255', YEL = '255,225,90';
// name, row, first column, bits, colour, value, what it is
const F = [
  ['Port 255', 0, 0, 8, RED, z => z.port, 'the last byte a program sent to port 255'],
  ['A', 0, 16, 8, RED, z => z.a, 'the accumulator, where arithmetic happens'],
  ['Flags', 0, 24, 8, RED, z => z.f, 'zero, carry, sign and the other results of a comparison'],
  ['BC in the second bank', 1, 0, 16, AMB, z => z.alt[0] << 8 | z.alt[1], 'swapped with BC by EXX'],
  ['BC', 1, 16, 16, AMB, z => z.bc, 'often a counter'],
  ['DE in the second bank', 2, 0, 16, AMB, z => z.alt[2] << 8 | z.alt[3], 'swapped with DE by EXX'],
  ['DE', 2, 16, 16, AMB, z => z.de, 'often the address to copy to'],
  ['HL in the second bank', 3, 0, 16, AMB, z => z.alt[4] << 8 | z.alt[5], 'swapped with HL by EXX'],
  ['HL', 3, 16, 16, AMB, z => z.hl, 'usually an address in memory'],
  ['IX', 4, 0, 16, BLU, z => z.ix, 'an index register; Forth keeps its return stack here'],
  ['SP', 4, 16, 16, AMB, z => z.sp, 'the stack pointer: moves with every call and return'],
  ['IY', 5, 0, 16, WHT, z => z.iy, 'the other index register'],
  ['PC', 5, 16, 16, AMB, z => z.pc, 'the program counter: address of the next instruction'],
  ['Control', 6, 11, 12, YEL, z => 1 << 11 | 1 << 5 | (z.out ? 64 : 0) | (z.rd ? 16 : 0) | (z.wr ? 8 : 0) | 2, ''],
  ['Data', 6, 24, 8, GRN, z => z.data, 'the byte on the data bus'],
  ['Physical address', 7, 4, 28, VIO, z => 0x270000 + (z.rd || z.wr ? z.addr : z.fetch), 'the real place in 128 MB of memory, after the memory manager'],
];
const CTRL = ['Interrupts enabled', 'Timer interrupt', 'Serial interrupt', 'Terminal interrupt', 'Interrupt request', 'I/O request', 'Memory request', 'Read', 'Write', 'Halted', 'Fetching an instruction', 'Hold acknowledged'];
let z, prog, on = !still, kind = 'led', hot = -1, debt = 0, pw = 0, ph = 0, rowH = 0, cap = 0;
const sum = new Float32Array(256), lit = new Float32Array(256);
const rate = () => 2 * Math.pow(10, $('speed').value / 20);
function sample() { for (const f of F) { const v = f[5](z), o = f[1] * 32 + f[2], n = f[3]; for (let b = 0; b < n; b++) if (v / 2 ** (n - 1 - b) & 1) sum[o + b]++; } }
function load(i) {
  prog = PROGRAMS[i]; z = new Z80(prog.code, 0x100); lit.fill(0);
  $('list').replaceChildren(...prog.lines.map(([a, t]) => { const s = document.createElement('span'); s.textContent = t.replace(/^(\w+:)? ?/, (m, l) => (l || '').padEnd(7)); if (a < 0) { s.className = 'rem'; s.textContent = t; } s.dataset.a = a; return s; }));
  now();
}
function now() {
  const l = $('list'); let at = null;
  for (const s of l.children) { const h = +s.dataset.a === z.pc; s.classList.toggle('at', h); if (h) at = s; }
  if (at) { const y = at.offsetTop - l.offsetTop; if (y < l.scrollTop + 20 || y > l.scrollTop + l.clientHeight - 44) l.scrollTop = y - l.clientHeight / 2; }
}
function stepOne() { z.out = false; z.step(); }
function size() {
  const d = Math.min(2, devicePixelRatio || 1), w = cv.clientWidth; if (!w) return;
  pw = w / 32; cap = w < 560 ? 13 : 19; rowH = pw + cap + (w < 560 ? 3 : 5); ph = rowH * 8;
  cv.style.height = ph + 'px'; cv.width = w * d; cv.height = ph * d; pg.setTransform(d, 0, 0, d, 0, 0); paint();
}
function paint() {
  const g = pg, w = pw * 32; g.globalCompositeOperation = 'source-over'; g.globalAlpha = 1; g.clearRect(0, 0, w, ph);
  g.font = `600 ${cap < 15 ? 11 : 14}px Archivo,Arial`; g.textBaseline = 'alphabetic'; const short = w < 560;
  for (let r = 0; r < 8; r++) { g.fillStyle = '#07080b'; g.fillRect(0, r * rowH + cap, w, pw); }
  g.fillStyle = '#cfdcff';
  for (const f of F) g.fillText(short ? f[0].replace(' in the second bank', '′') : f[0], f[2] * pw + 1, f[1] * rowH + cap - 4);
  const q = pw * .62, o = (pw - q) / 2;
  for (let i = 0; i < 256; i++) { const x = (i & 31) * pw, y = (i >> 5) * rowH + cap; g.fillStyle = i === hot ? '#8f9bb8' : '#2c2f36'; g.fillRect(x + o, y + o, q, q); g.fillStyle = '#3d4149'; g.beginPath(); g.arc(x + pw / 2, y + pw / 2, q * .36, 0, 7); g.fill(); }
  g.globalCompositeOperation = 'lighter';
  for (const f of F) { const s = glow(f[4]); for (let b = 0; b < f[3]; b++) { const i = f[1] * 32 + f[2] + b, v = lit[i]; if (v < .02) continue; g.globalAlpha = clamp(v); g.drawImage(s, ((i & 31) - .5) * pw, (i >> 5) * rowH + cap - pw / 2, pw * 2, pw * 2); } }
}
function tell() {
  if (hot < 0) return;
  const r = hot >> 5, c = hot & 31, f = F.find(q => q[1] === r && c >= q[2] && c < q[2] + q[3]);
  if (!f) { $('which').textContent = 'This lamp is not used in this layout.'; return; }
  const v = f[5](z), bit = f[3] - 1 - (c - f[2]);
  $('which').textContent = f[0] === 'Control' ? CTRL[c - 11] + (v >> bit & 1 ? ': on.' : ': off.')
    : `${f[0]}, bit ${bit}. ${f[0]} is now ${v.toString(16).toUpperCase().padStart(Math.ceil(f[3] / 4), '0')} hex, ${f[6]}.`;
}
let last = 0, tock = 0;
function frame(t) {
  const dt = Math.min(.1, (t - last) / 1000 || .016); last = t; tock++;
  if (seen.top && !still && tock % 2 && parseFloat(im.style.opacity || 1) > .02) { imsaiTick(60); lamps(); }
  if (seen.panel) {
    let n = 0;
    if (on) { debt = Math.min(debt + rate() * dt, 4000); n = Math.floor(debt); debt -= n; }
    if (n) { sum.fill(0); for (let i = 0; i < n; i++) { stepOne(); sample(); } now(); }
    if (n || on || kind === 'bulb') {
      for (let i = 0; i < 256; i++) {
        const d = n ? sum[i] / n : target[i]; target[i] = d;
        if (kind === 'snap') { if (n) lit[i] = +(snap(i)); }
        else if (kind === 'bulb') lit[i] += (Math.pow(d, .8) - lit[i]) * (1 - Math.exp(-dt / (d > lit[i] ? .07 : .22)));
        else lit[i] += (Math.sqrt(d) - lit[i]) * (rate() < 60 ? 1 : .35);
      }
      paint(); if (tock % 6 === 0) tell();
    }
  }
  if (seen.life && lifeOn && tock % 5 === 0) lifeStep();
  if (seen.gfx && gfxLife && !still && t - gfxAt > 130) { gfxAt = t; gfxStep(); }
  if (seen.tek) tekTick(dt, t);
  if (seen.prof && !still) { profRun(4000 * dt); if (tock % 45 === 1) profShow(); }
  requestAnimationFrame(frame);
}
const target = new Float32Array(256);
const snap = i => { const f = F.find(q => q[1] === i >> 5 && (i & 31) >= q[2] && (i & 31) < q[2] + q[3]); return f ? f[5](z) / 2 ** (f[3] - 1 - ((i & 31) - f[2])) & 1 : 0; };
function direct() { for (let i = 0; i < 256; i++) lit[i] = target[i] = snap(i); paint(); tell(); now(); }
function setRun(v) { on = v; $('run').textContent = v ? 'Stop' : 'Run'; $('run').setAttribute('aria-pressed', v); }
$('run').onclick = () => { setRun(!on); if (!on) direct(); };
$('step').onclick = () => { setRun(false); stepOne(); direct(); };
const say = () => { const r = rate(), n = r < 10 ? Math.round(r) : +r.toPrecision(2); $('rate').textContent = Math.round(n).toLocaleString('en-US') + ' instructions a second'; };
$('speed').oninput = say; say();
$('prog').append(...PROGRAMS.map((p, i) => new Option(p.name, i))); $('prog').onchange = e => { load(+e.target.value); direct(); };
$('lampkind').onchange = e => { kind = e.target.value; };
const pick = e => { const r = cv.getBoundingClientRect(), x = Math.floor((e.clientX - r.left) / pw), y = Math.floor((e.clientY - r.top) / rowH); hot = clamp(y, 0, 7) * 32 + clamp(x, 0, 31); tell(); if (!on) paint(); };
cv.addEventListener('pointermove', pick); cv.addEventListener('pointerdown', pick);
cv.addEventListener('keydown', e => { const k = { ArrowLeft: -1, ArrowRight: 1, ArrowUp: -32, ArrowDown: 32 }[e.key]; if (!k) return; e.preventDefault(); hot = (Math.max(hot, 0) + k + 256) % 256; tell(); paint(); });
load(0); for (let i = 0; i < 400; i++) stepOne(); setRun(on); direct(); size();
const roomy = new ResizeObserver(size); roomy.observe(cv.parentElement); document.fonts.ready.then(size); eye.observe(cv);

// ---- Screens -----------------------------------------------------------
const SCREENS = [$('screen').innerHTML, `CP/M-80 v2.2, 54.0K TPA

B&gt;<u>DIR B:M*.COM</u>
B: MBASIC   COM : MODE     COM
B&gt;<u>B:CPUSPD</u>

RomWBW CPU Speed Selector v1.0, 11-Sep-2024

  50.000 MHz Oscillator
  CPU speed is 25.000 MHz (Double)

D5&gt;<u>mzinfo speed 25</u>
MZINFO 1.0 - MrZ80 hardware information
CPU speed (D8h): 25 MHz (OSD) -&gt; 25 MHz (software)

D5&gt;<u>mzinfo sys</u>
MZINFO 1.0 - MrZ80 hardware information

HBIOS: RomWBW 3.7.0, platform 29 (MrZ80)
…
Memory: 16 banks (512K) ROM, 64 banks (2048K) RAM  (32K banks)
Banks:  HBIOS 80h, user BEh, apps B1h x 11

D5&gt;`, `Boot [H=Help]: <u>f</u>

Loading Forth...
Z80 CamelForth v1.02, MrZ80 RomWBW
Loading FORTH.LIB .. done (help lists what is in it)
<u>: STAR 42 EMIT ;</u>
ok <u>: ROW 0 DO STAR LOOP ;</u>
ok <u>: TREE CR 8 1 DO 8 I - SPACES I 2* 1- ROW CR LOOP ;</u>
ok <u>TREE</u>
       *
      ***
     *****
    *******
   *********
  ***********
 *************

ok <u>HEX 200 4 DISASM</u>
0200: JP 0203h
0203: LD HL, FD00h
0206: LD L, 00h
0208: PUSH HL

ok `];
const tabs = [...document.querySelectorAll('.tabs button')];
tabs.forEach((b, i) => {
  b.onclick = () => { tabs.forEach(o => { o.setAttribute('aria-selected', o === b); o.tabIndex = o === b ? 0 : -1; }); $('screen').innerHTML = SCREENS[i]; $('screen').setAttribute('aria-labelledby', b.id); };
  b.onkeydown = e => { const d = { ArrowRight: 1, ArrowLeft: -1 }[e.key]; if (d) { const n = tabs[(i + d + tabs.length) % tabs.length]; n.click(); n.focus(); } };
});

// ---- The disks on one image --------------------------------------------
const disks = [...document.querySelectorAll('#disks button')];
const diskOut = $('disk');
disks.forEach((b, i) => {
  b.onclick = () => {
    disks.forEach(o => o.setAttribute('aria-pressed', o === b));
    const os = b.classList.contains('os'), c = document.createElement('code'); c.textContent = os ? 'Boot [H=Help]: 2.' + i : 'A>ASSIGN D:=MRZ80SD0:' + i;
    const p = document.createElement('p'), q = document.createElement('p'), n = document.createElement('b'); n.textContent = b.dataset.name + '. '; p.append(n, b.dataset.about);
    q.append(os ? 'To start it: ' : 'To make it drive D: ', c); diskOut.replaceChildren(p, q);
  };
});
disks[11].click();

// ---- Forth -------------------------------------------------------------
const out = $('fout'), eight = $('port'); eight.append(...Array.from({ length: 8 }, () => document.createElement('i')));
let shown = '';
const type = s => { shown = (shown + s).slice(-6000); out.textContent = shown; out.scrollTop = out.scrollHeight; };
const forth = new Forth(type, v => { [...eight.children].forEach((l, i) => l.classList.toggle('on', !!(v >> (7 - i) & 1))); });
async function enter(line) { if (forth.running) { forth.stop = true; type('\n'); return; } type(line + ' '); const r = await forth.line(line); type((/\n$/.test(shown) ? '' : ' ') + r + '\n'); }
$('fform').onsubmit = e => { e.preventDefault(); const f = $('fin'); enter(f.value); f.value = ''; };
const EX = [['Add two numbers', ['3 4 + .']], ['Light some lamps', ['170 255 PC!']],
  ['Make a word', [': STAR 42 EMIT ;', ': ROW 0 DO STAR LOOP ;', '12 ROW']],
  ['Draw a tree', [': STAR 42 EMIT ;', ': ROW 0 DO STAR LOOP ;', ': TREE CR 8 1 DO 8 I - SPACES I 2* 1- ROW CR LOOP ;', 'TREE']],
  ['Chase the lamps', [': LAMP 255 PC! 70 MS ;', ': CHASE 4 0 DO 1 7 0 DO DUP LAMP 2* LOOP 7 0 DO DUP LAMP 2/ LOOP DROP LOOP 0 LAMP ;', 'CHASE']]];
let busy = false;
$('fex').append(...EX.map(([n, ls]) => { const b = document.createElement('button'); b.textContent = n; b.onclick = async () => { if (busy) return; busy = true; for (const l of ls) await enter(l); busy = false; }; return b; }));
type('A miniature Forth. Type WORDS to see what it knows.\n');

// ---- Life, as on the Dazzler -------------------------------------------
const lc = $('life'), lg = lc.getContext('2d'), pic = lg.createImageData(64, 64); let cells = new Uint8Array(4096), lifeOn = !still;
// All in bright green, as the Forth program draws it
function lifeDraw() { for (let i = 0; i < 4096; i++) pic.data.set([0, cells[i] * 255, 0, 255], i * 4); lg.putImageData(pic, 0, 0); }
function lifeStep() {
  const n = new Uint8Array(4096); let alive = 0;
  for (let y = 0; y < 64; y++) for (let x = 0; x < 64; x++) {
    let s = 0; for (let j = -1; j < 2; j++) for (let k = -1; k < 2; k++) if ((j || k) && cells[(y + j & 63) * 64 + (x + k & 63)]) s++;
    const a = cells[y * 64 + x]; if (a ? s === 2 || s === 3 : s === 3) { n[y * 64 + x] = 1; alive++; }
  }
  cells = n; lifeDraw(); if (!alive) soup();
}
function soup() { for (let i = 0; i < 4096; i++) cells[i] = Math.random() < .3 ? 1 : 0; lifeDraw(); }
$('soup').onclick = () => { soup(); lifeOn = true; };
$('rpent').onclick = () => { cells.fill(0); for (const [x, y] of [[32, 31], [33, 31], [31, 32], [32, 32], [32, 33]]) cells[y * 64 + x] = 1; lifeDraw(); lifeOn = true; };
soup(); eye.observe(lc);

// ---- The bitmap graphics page: 320 x 200, one byte RRRGGGBB a pixel ------
const gc = $('gfx'), gg = gc.getContext('2d'), gim = gg.createImageData(320, 200), g32 = new Uint32Array(gim.data.buffer), GW = 160, GH = 100;
// The hardware makes 8 bits of 3 or 2 by repeating them.  Little-endian ABGR
const RGB8 = Uint32Array.from({ length: 256 }, (_, v) => { const r = v >> 5, g = v >> 2 & 7, b = v & 3; return (255 << 24 | b * 85 << 16 | (g << 5 | g << 2 | g >> 1) << 8 | r << 5 | r << 2 | r >> 1) >>> 0; });
let gfxLife = true, gfxAt = 0, gen = 0, gnow = new Uint8Array(GW * GH), gwas = new Uint8Array(GW * GH);
function gfxStart(n, seed) {                      // GSEED and GSPARK: the same cells as on the MrZ80
  const pick = m => { seed ^= seed << 7 & 65535; seed ^= seed >> 9; seed ^= seed << 8 & 65535; return seed * m >>> 16; };
  gnow = new Uint8Array(GW * GH); gwas = new Uint8Array(GW * GH); gen = 0;
  while (n) { const x = pick(GW), i = pick(GH) * GW + x; if (!gnow[i]) { gnow[i] = 1; n--; } }
  gfxDraw();
}
function gfxDraw() {                              // dead, born, died, alive: 0, 28, 192, 146
  for (let y = 0; y < GH; y++) for (let x = 0; x < GW; x++) {
    const i = y * GW + x, p = (y * 640 + x * 2), c = RGB8[[0, 28, 192, 146][gnow[i] | gwas[i] << 1]];
    g32[p] = g32[p + 1] = g32[p + 320] = g32[p + 321] = c;
  }
  gg.putImageData(gim, 0, 0);
}
function gfxStep() {
  const n = gwas; gwas = gnow; const o = gwas;
  for (let y = 0; y < GH; y++) {
    const a = (y + GH - 1) % GH * GW, b = y * GW, c = (y + 1) % GH * GW;
    for (let x = 0; x < GW; x++) {
      const l = (x + GW - 1) % GW, r = (x + 1) % GW, s = o[a + l] + o[a + x] + o[a + r] + o[b + l] + o[b + r] + o[c + l] + o[c + x] + o[c + r];
      n[b + x] = +(s === 3 || (s === 2 && o[b + x] === 1));
    }
  }
  gnow = n; gen++; gfxDraw();
}
const SAY = ['Life, running in this page. It begins with the same 4,000 cells as <code>4000 1234 GLIFE!</code> on the MrZ80, and goes at about the same speed.',
  'Eight levels of red, eight of green and four of blue: that is one byte for each dot.',
  'What <code>MZSHOW</code> shows if you just type its name: the front panel, as it was always meant to be seen.',
  'Another picture from the utilities disk: the inside of a chip, more or less.'];
[...$('gfxpick').children].forEach((b, i, all) => {
  b.onclick = () => {
    all.forEach(o => o.setAttribute('aria-pressed', o === b)); $('gfxsay').innerHTML = SAY[i]; gfxLife = !i;
    gc.setAttribute('aria-label', ['Conway’s Game of Life with 16,000 cells: green where a cell is born, gray where it lives on, red where it has died', 'All 256 colors in 16 columns and 16 rows', 'The name MrZ80 in rainbow letters above rows of colored lamps and switches', 'The name MrZ80 in gold on a colorful drawing of a chip with golden pins'][i]);
    if (!i) gfxStart(4000, 1234);
    else if (i === 1) { for (let p = 0; p < 64000; p++) { const x = p % 320, y = p / 320 | 0; g32[p] = RGB8[y < 192 ? (y / 12 | 0) * 16 + (x / 20 | 0) : 0]; } gg.putImageData(gim, 0, 0); }
    else {                                        // to the nearest of the 256 colors, as MZSHOW does
      const s = $(b.dataset.shot), put = () => {
        gg.drawImage(s, 0, 0); const d = gg.getImageData(0, 0, 320, 200).data;
        for (let p = 0; p < 64000; p++) g32[p] = RGB8[Math.round(d[p * 4] * 7 / 255) << 5 | Math.round(d[p * 4 + 1] * 7 / 255) << 2 | Math.round(d[p * 4 + 2] / 85)];
        gg.putImageData(gim, 0, 0);
      };
      if (s.complete) put(); else s.onload = () => { if (b.getAttribute('aria-pressed') === 'true') put(); };
    }
  };
});
$('gfxsay').innerHTML = SAY[0]; gfxStart(4000, 1234); if (still) for (let i = 0; i < 20; i++) gfxStep(); eye.observe(gc);

// ---- The Tektronix 4014: new strokes glow, settle and stay ----------------
// `held` is what the tube has stored; the strokes of the last half second are drawn over it, brighter
const tc = $('tek'), tg = tc.getContext('2d'), held = document.createElement('canvas'), TW = 1024, TH = 780;
held.width = TW; held.height = TH;
const hg = held.getContext('2d'); let queue = [], fresh = [], flash = null, wipedAt = -1e9, pen = null, aim = null, art = 0, dirty = true;
[tg, hg].forEach(g => { g.lineCap = 'round'; }); hg.strokeStyle = '#2fa35a'; hg.lineWidth = 2.2;
const path = ps => { for (let i = 1; i < ps.length; i++) queue.push([...ps[i - 1], ...ps[i]]); };
const ART = [
  () => {                                         // a surface, front rows first: a row shows only where no row before it is
    const top = new Float32Array(TW).fill(TH), low = new Float32Array(TW).fill(0);
    for (let r = 0; r < 46; r++) {
      const v = 1 - r / 22.5; let was = null, run = [];
      for (let i = 0; i <= 176; i++) {
        const u = i / 88 - 1, d = 11 * Math.hypot(u, v) + .001, px = Math.round(512 + u * 395 + v * 78), py = 452 + v * 190 - 262 * Math.sin(d) / d;
        const a = was ? was[0] : px; let seenHere = false;
        for (let x = a; x <= px; x++) { const y = was ? was[1] + (py - was[1]) * (x - a) / Math.max(1, px - a) : py; if (y <= top[x]) { top[x] = y; seenHere = true; } if (y >= low[x]) { low[x] = y; seenHere = true; } }
        if (seenHere) { if (!run.length && was) run.push(was); run.push([px, py]); } else { path(run); run = []; }
        was = [px, py];
      }
      path(run);
    }
  },
  () => {                                         // three curves of a toy with toothed wheels
    for (const [R, r, d, k] of [[100, 36, 54, 3], [96, 60, 84, 2.2], [63, 24, 16, 2]]) {
      const ps = [], g = (a, b) => b ? g(b, a % b) : a, turns = r / g(R, r);
      for (let i = 0; i <= turns * 90; i++) { const a = i * Math.PI / 45, b = a * (R - r) / r; ps.push([512 + k * ((R - r) * Math.cos(a) + d * Math.cos(b)), 390 + k * ((R - r) * Math.sin(a) - d * Math.sin(b))]); }
      path(ps);
    }
  },
  () => {                                         // a chip with 40 pins, seen from a corner
    const at = (x, y, z) => [172 + x * 27 + y * 30, 490 - x * 9.5 + y * 19 - z * 30], L = 21, D = 6, ring = (...ps) => path([...ps, ps[0]].map(p => at(...p)));
    ring([0, 0, 2], [L, 0, 2], [L, D, 2], [0, D, 2]); path([at(0, 0, 2), at(0, 0, 0), at(0, D, 0), at(0, D, 2)]); path([at(0, D, 0), at(L, D, 0), at(L, D, 2)]);
    path([...Array(13)].map((_, i) => at(.9 * Math.sin(i * Math.PI / 12), 3 - .9 * Math.cos(i * Math.PI / 12), 2)));
    for (let i = 0; i < 20; i++) { const x = .6 + i * 1.02; path([at(x, D, 1), at(x, D + .8, 1), at(x, D + .8, -2), at(x + .5, D + .8, -2), at(x + .5, D + .8, 1), at(x + .5, D, 1)]); }
    const GL = [[[0, 0], [2, 0], [0, 3], [2, 3]], [[.5, 0], [1.5, 0], [2, .5], [2, 1], [1.5, 1.4], [2, 1.9], [2, 2.5], [1.5, 3], [.5, 3], [0, 2.5], [0, 1.9], [.5, 1.4], [0, 1], [0, .5], [.5, 0]], [[.5, 1.4], [1.5, 1.4]], [[.5, 0], [1.5, 0], [2, .6], [2, 2.4], [1.5, 3], [.5, 3], [0, 2.4], [0, .6], [.5, 0]], [[0, 2.4], [2, .6]]];
    GL.forEach((g, i) => path(g.map(([x, y]) => at([5, 9.5, 9.5, 14, 14][i] + x * 1.5, 1.2 + y * 1.2, 2))));
  }];
function tekDraw() { pen = null; ART[art++ % ART.length](); if (still) tekTick(1e3, 0); }
function tekWipe(kind) {                          // at most twice a second, as on the MrZ80
  const t = performance.now(); if (t - wipedAt < 500) return false;
  wipedAt = t; queue = []; fresh = []; pen = null; hg.clearRect(0, 0, TW, TH); flash = still ? null : { kind, t }; dirty = true; return true;
}
function tekTick(dt, t) {
  let go = dt * 9000;                             // dots this time
  while (queue.length && go > 0) {
    const s = queue[0], n = Math.hypot(s[2] - s[0], s[3] - s[1]), part = Math.min(1, go / (n || 1)), x = s[0] + (s[2] - s[0]) * part, y = s[1] + (s[3] - s[1]) * part;
    hg.beginPath(); hg.moveTo(s[0], s[1]); hg.lineTo(x, y); hg.stroke(); if (!still) fresh.push([s[0], s[1], x, y, t]); dirty = true;
    go -= n || 1; if (part === 1) queue.shift(); else { s[0] = x; s[1] = y; }
  }
  if (!dirty && !fresh.length && !flash) return;
  dirty = false; tg.globalAlpha = 1; tg.fillStyle = '#06150c'; tg.fillRect(0, 0, TW, TH); tg.drawImage(held, 0, 0);
  fresh = fresh.filter(s => t - s[4] < 500); tg.strokeStyle = '#dcffe8'; tg.lineWidth = 2.6;
  for (const s of fresh) { tg.globalAlpha = 1 - Math.max(0, t - s[4]) / 500; tg.beginPath(); tg.moveTo(s[0], s[1]); tg.lineTo(s[2], s[3]); tg.stroke(); }
  if (flash) {
    const a = Math.max(0, t - flash.t) / 1000;
    if (flash.kind === 'tube') { tg.globalAlpha = a < .05 ? 1 : Math.max(0, 1 - (a - .05) / .75) ** 1.6; tg.fillStyle = '#3fc873'; tg.fillRect(0, 0, TW, TH); if (a > .8) flash = null; }
    else {
      for (const [late, k] of [[0, 1], [.15, .5]]) {
        const r = Math.max(1, (a - late) * 820), q = tg.createRadialGradient(512, 390, 0, 512, 390, r);
        q.addColorStop(0, 'rgba(63,200,115,.25)'); q.addColorStop(.72, 'rgba(63,200,115,.35)'); q.addColorStop(.93, '#dcffe8'); q.addColorStop(1, 'rgba(63,200,115,0)');
        tg.globalAlpha = a < late ? 0 : k * Math.max(0, 1 - a / 1.1); tg.fillStyle = q; tg.fillRect(0, 0, TW, TH);
      }
      if (a > 1.1) flash = null;
    }
    dirty = true;
  }
  tg.globalAlpha = .55; tg.strokeStyle = '#8df0b0'; tg.lineWidth = 1.5;
  if (aim) { tg.beginPath(); tg.moveTo(aim[0], 0); tg.lineTo(aim[0], TH); tg.moveTo(0, aim[1]); tg.lineTo(TW, aim[1]); tg.stroke(); }
}
const spot = e => { const r = tc.getBoundingClientRect(); return [clamp((e.clientX - r.left) / r.width) * TW, clamp((e.clientY - r.top) / r.height) * TH]; };
tc.addEventListener('pointermove', e => { aim = e.pointerType === 'mouse' ? spot(e) : null; dirty = true; });
tc.addEventListener('pointerleave', () => { aim = null; dirty = true; });
tc.addEventListener('click', e => { const p = spot(e); path(pen ? [pen, p] : [p, [p[0] + .1, p[1]]]); pen = p; });
$('tekdraw').onclick = () => { if (tekWipe('tube')) tekDraw(); };
$('tekwipe').onclick = () => { tekWipe('tube'); }; $('tekboom').onclick = () => { tekWipe('boom'); };
tekDraw(); eye.observe(tc);

// ---- Frère Jacques, from the ringtone disk -----------------------------
const PART = 'c,d,e,c,c,d,e,c,e,f,2g,e,f,2g,8g,8a,8g,8f,e,c,8g,8a,8g,8f,e,c,c,g-,2c,c,g-,2c';
let ac = null;
$('tune').onclick = async () => {
  const b = $('tune'); if (ac) { ac.close(); ac = null; b.textContent = 'Play Frère Jacques in three voices'; return; }
  const me = ac = new (window.AudioContext || window.webkitAudioContext)(); await me.resume(); b.textContent = 'Stop the music';
  const beat = .5, t0 = me.currentTime + .1; let end = 0;
  [[0, 5, -.5], [4, 5, 0], [8, 4, .5]].forEach(([rest, oct, side]) => {
    const g = me.createGain(), p = me.createStereoPanner ? me.createStereoPanner() : null; g.gain.value = 0; if (p) { p.pan.value = side; g.connect(p).connect(me.destination); } else g.connect(me.destination);
    const o = me.createOscillator(); o.type = 'square'; o.connect(g); let t = t0 + rest * beat;
    for (const q of PART.split(',')) {
      const [, d, n, low] = /^(\d*)([a-g])(-?)$/.exec(q), len = beat * 4 / (d || 4), semi = { c: 0, d: 2, e: 4, f: 5, g: 7, a: 9, b: 11 }[n] + 12 * (oct + (low ? 0 : 1));
      o.frequency.setValueAtTime(440 * 2 ** ((semi - 69) / 12), t); g.gain.setValueAtTime(.055, t); g.gain.setValueAtTime(.055, t + len * .82); g.gain.linearRampToValueAtTime(0, t + len * .95); t += len;
    }
    o.start(t0); o.stop(t); end = Math.max(end, t);
  });
  setTimeout(() => { if (ac === me) { ac.close(); ac = null; b.textContent = 'Play Frère Jacques in three voices'; } }, (end - me.currentTime + .2) * 1000);
};

// ---- Which section the bar marks ---------------------------------------
// ---- Too much: the two serial ports, and a profile of a lamp program -----
$('swap').onclick = () => {
  const b = $('swap'), v = b.getAttribute('aria-pressed') !== 'true', a = $('p82'), c = $('p84'), t = a.textContent;
  a.textContent = c.textContent; c.textContent = t; b.setAttribute('aria-pressed', v); b.textContent = 'Serial at $82: ' + (v ? 'User Port' : 'HPS Port');
};
// Clock cycles of the instructions in busy.asm, by opcode; DD and FD: by the next byte
const CYC = { 0x31: 10, 0x3E: 7, 0xD9: 4, 0x21: 10, 0x11: 10, 0x01: 10, 0xD3: 11, 0x07: 4, 0xF5: 11, 0xCD: 17, 0xF1: 10, 0x18: 12, 0x19: 11, 0xEB: 4, 0x03: 6, 0xC9: 10, 0x06: 7, 0x7E: 7, 0x80: 4, 0x77: 7, 0x23: 6, 0x10: 13, 0x56: 7, 0x5F: 4 },
  CYX = { 0x21: 14, 0x39: 15, 0x23: 10 };
// kinds, as the profiler names them; the last two overlap the others
const KIND = [['Call, RST', [0xCD]], ['Return', [0xC9]], ['Jump', [0x18]], ['Conditional jump', [0x10]], ['Push, pop', [0xF5, 0xF1]], ['Arithmetic', [0x19, 0x80, 0x07, 0x03, 0x23, 0x39]], ['Input, output', [0xD3]], ['* reads data', [0x7E, 0x56]], ['* writes data', [0x77]]];
const pp = PROGRAMS[0], pz = new Z80(pp.code, 0x100), hits = {}, cyc = {}; let pn = 0, pc = 0, pd = 0;
const LAB = {}, H4 = v => v.toString(16).toUpperCase().padStart(4, '0');
for (const [a, t] of pp.lines) { const m = /^(\w+):/.exec(t); if (m) LAB[m[1]] = a; }
const TXT = Object.fromEntries(pp.lines.filter(l => l[0] >= 0).map(([a, t]) => [a, t.replace(/^\w+:/, '').trim().replace(/\s+/, ' ').replace(/,/g, ', ').replace(/\b[a-z]\w*$/, w => w in LAB ? H4(LAB[w]) + 'h' : w).toUpperCase().replace(/([0-9A-F])H\b/g, '$1h')]));
const opAt = a => { const o = pz.m[a]; return o === 0xDD || o === 0xFD ? pz.m[a + 1] : o; };
function profRun(n) {
  for (pd = Math.min(pd + n, 400); pd >= 1; pd--) {
    const a = pz.pc, o = pz.m[a]; pz.step();
    const c = o === 0xDD || o === 0xFD ? CYX[pz.m[a + 1]] : o === 0x10 && pz.pc === a + 2 ? 8 : CYC[o];
    hits[a] = (hits[a] || 0) + 1; cyc[a] = (cyc[a] || 0) + c; pn++; pc += c;
  }
}
function profShow() {
  const p1 = v => v.toFixed(1).padStart(5), all = Object.keys(hits), top = [...all].sort((a, b) => cyc[b] - cyc[a] || a - b).slice(0, 12);
  const mix = KIND.map(([n, ops]) => { const f = all.filter(a => ops.includes(opAt(+a))), q = o => f.reduce((s, a) => s + o[a], 0); return `|${n.padEnd(17)}${p1(100 * q(hits) / pn)}  ${p1(100 * q(cyc) / pc)}`; });
  $('prof').textContent = ` Z80 PROFILE  SAMPLING  ${pn} instructions\n\nTIME% instr%  addr  instruction           |MIX              instr%  time%\n`
    + top.map((a, i) => `${p1(100 * cyc[a] / pc)}  ${p1(100 * hits[a] / pn)}  ${H4(+a)}  ${TXT[a].padEnd(22)}${mix[i] || '|'}`).join('\n');
}
eye.observe($('prof')); if (still) { for (let i = 0; i < 10; i++) profRun(400); profShow(); }

const links = [...document.querySelectorAll('nav a')], marks = new IntersectionObserver(es => es.forEach(e => { const a = links.find(l => l.hash === '#' + e.target.id); if (a) a.classList.toggle('on', e.isIntersecting); }), { rootMargin: '-45% 0px -50% 0px' });
links.forEach(a => marks.observe(document.querySelector(a.hash)));
requestAnimationFrame(frame);
