'use strict';
/* Page de test : le sol est-il reconnu, et la trace de l'aspirateur reste-t-elle en place ?
   Repères du moteur : mètres, y vers le haut, sol à y = 0, la caméra regarde vers -z. */

const CELL = .06;            // taille d'une case peinte (m)
const JUMP = 4;              // au-delà de cette vitesse (m/s), c'est un décrochage, pas un mouvement
const LIFT = .2;             // embout plus haut que ça (m) : aspirateur levé, on ne peint pas
const $ = s => document.querySelector(s);

/* ── Interface ── */
function h(tag, props = {}, ...kids) {
  const el = document.createElement(tag);
  for (const [k, v] of Object.entries(props)) {
    if (v == null || v === false) continue;
    if (k.startsWith('on')) el.addEventListener(k.slice(2), v); else el.setAttribute(k, v === true ? '' : v);
  }
  el.append(...kids.flat().filter(k => k != null && k !== false)); return el;
}
const btn = (label, fn, cls = '') => h('button', { type: 'button', class: 'btn ' + cls, onclick: fn }, label);
const num = (v, d = 1) => v.toFixed(d).replace('.', ',');
const clock = s => `${Math.floor(s / 60)}:${String(Math.floor(s % 60)).padStart(2, '0')}`;

/* ── Géométrie ── */
const rot = (q, v) => {      // v tourné par le quaternion q
  const { x, y, z, w } = q, tx = 2 * (y * v.z - z * v.y), ty = 2 * (z * v.x - x * v.z), tz = 2 * (x * v.y - y * v.x);
  return { x: v.x + w * tx + y * tz - z * ty, y: v.y + w * ty + z * tx - x * tz, z: v.z + w * tz + x * ty - y * tx };
};
const inv = q => ({ x: -q.x, y: -q.y, z: -q.z, w: q.w });
const add = (a, b) => ({ x: a.x + b.x, y: a.y + b.y, z: a.z + b.z });
const mul = (a, b) => ({ w: a.w * b.w - a.x * b.x - a.y * b.y - a.z * b.z, x: a.w * b.x + a.x * b.w + a.y * b.z - a.z * b.y,
  y: a.w * b.y - a.x * b.z + a.y * b.w + a.z * b.x, z: a.w * b.z + a.x * b.y - a.y * b.x + a.z * b.w });
const minus = (a, b) => ({ x: a.x - b.x, y: a.y - b.y, z: a.z - b.z });
const flat = (a, b) => Math.hypot(a.x - b.x, a.z - b.z);

function project(p, cam) {   // point du monde → pixel écran, null s'il est derrière
  const c = rot(inv(cam.q), minus(p, cam.p)), m = cam.m, w = -c.z;
  if (w < .05) return null;
  return { x: ((m[0] * c.x + m[4] * c.y + m[8] * c.z) / w * .5 + .5) * innerWidth, y: (.5 - (m[1] * c.x + m[5] * c.y + m[9] * c.z) / w * .5) * innerHeight };
}
function floorAt(sx, sy, cam) { // pixel écran → point du sol, null si on ne vise pas le sol
  const nx = sx / innerWidth * 2 - 1, ny = 1 - sy / innerHeight * 2, m = cam.m;
  const d = rot(cam.q, { x: (nx + m[8]) / m[0], y: (ny + m[9]) / m[5], z: -1 });
  if (d.y > -.05) return null;
  const s = -cam.p.y / d.y; return s > 0 && s < 6 ? { x: cam.p.x + d.x * s, y: 0, z: cam.p.z + d.z * s } : null;
}

/* ── État ── */
const opt = { height: 90, width: 28 };   // cm ; la largeur est mesurée en touchant les deux bouts de l'embout
let T = null, cam = null, wake = null, running = false;
const feed = $('#feed'), over = $('#over'), ox = over.getContext('2d'), map = $('#map'), foot = $('#foot'), chip = $('#chip');

function fresh() {
  return { mode: 'scan', cells: new Map(), offset: null, nozzle: null, prev: null, mark: null, travel: 0, okTime: 0, time: 0, lost: 0, losses: 0, jumps: 0,
    dist: 0, frames: 0, last: 0, wasOk: true, since: performance.now(), lastCam: null,
    fix: null, ui: '', log: [], cause: '', resets: 0, hMin: 9, hMax: 0, light: null, detail: null, sampled: 0,
    track: null, offset0: null, half: null, tap1: null, seen: 0, slip: 0 };
}

/* ── Écrans ── */
function intro(error) {
  const stepper = (key, min, max, step, label) => {
    const out = h('output', {}, opt[key] + ' cm');
    const turn = d => () => { opt[key] = Math.max(min, Math.min(max, opt[key] + d)); out.textContent = opt[key] + ' cm'; };
    return h('div', {}, h('p', {}, label), h('div', { class: 'step' },
      h('button', { type: 'button', 'aria-label': label + ' : moins', onclick: turn(-step) }, '−'), out,
      h('button', { type: 'button', 'aria-label': label + ' : plus', onclick: turn(step) }, '+')));
  };
  const go = btn('OUVRIR LA CAMÉRA', () => { go.disabled = true; go.textContent = 'CHARGEMENT…'; launch(); }, 'main');
  $('#ar').hidden = true; $('#app').hidden = false;
  $('#app').replaceChildren(h('h1', {}, 'Test du sol'),
    h('p', {}, "On vérifie une seule chose : le téléphone retient-il où l'aspirateur est passé ? Deux minutes suffisent."),
    ...(error ? [h('p', { class: 'notice warn', role: 'alert' }, error)] : []),
    h('div', { class: 'stack' }, h('h2', {}, 'Avant de commencer'),
      h('ol', { class: 'stack', style: 'padding-left:1.3em' },
        h('li', {}, "Fixe le téléphone sur le manche, caméra arrière vers le sol, avec l'embout visible à l'écran si possible."),
        h('li', {}, 'Allume la lumière de la pièce.'),
        h('li', {}, "Tiens l'aspirateur comme pour aspirer."))),
    h('div', { class: 'stack' }, h('h2', {}, 'Ta mesure'),
      stepper('height', 30, 150, 5, 'Hauteur du téléphone au-dessus du sol'),),
    h('div', { class: 'stack push' }, go,
      h('p', { class: 'legal' }, 'Le suivi utilise « XR Engine », créé par Niantic Spatial, Inc. © 2026 Niantic Spatial, Inc. Fourni sans garantie, sous ',
        h('a', { href: 'xr/LICENSE' }, 'XR Engine License Agreement'), '. Les images de la caméra sont analysées dans le téléphone.')));
  scrollTo(0, 0);
}

let engine = null;
function loadEngine() {
  return engine = engine || new Promise((ok, ko) => {
    if (window.XR8) return ok();
    addEventListener('xrloaded', ok, { once: true });
    document.head.append(h('script', { src: 'xr/xr.js', 'data-preload-chunks': 'slam', onerror: () => { engine = null; ko(new Error('load')); } }));
  });
}

async function launch() {
  // Les autorisations de mouvement doivent être demandées directement depuis le toucher (iOS)
  const asks = [window.DeviceMotionEvent, window.DeviceOrientationEvent].filter(E => E && E.requestPermission).map(E => E.requestPermission().catch(() => 'denied'));
  try {
    const motion = await Promise.all(asks);
    if (motion.includes('denied')) return intro("L'accès aux mouvements est refusé, mais le suivi du sol en a besoin. Ferme l'onglet, rouvre la page et accepte.");
    await loadEngine(); await XR8.loadChunk('slam');
  } catch { return intro("Le moteur de suivi ne s'est pas chargé. Vérifie ta connexion, puis réessaie."); }
  T = fresh(); cam = null; $('#app').hidden = true; $('#ar').hidden = false; map.hidden = true; foot.classList.remove('high'); size(); scanUI();
  XR8.XrController.configure({ disableWorldTracking: false, scale: 'responsive' });
  place();
  if (!launch.ready) {
    launch.ready = true;
    XR8.addCameraPipelineModules([XR8.GlTextureRenderer.pipelineModule(), XR8.XrController.pipelineModule(), {
      name: 'aspi',
      onStart: place,
      onCameraStatusChange: ({ status }) => { if (status === 'failed') fail("La caméra n'a pas démarré. Autorise-la pour ce site, ferme les autres applis qui l'utilisent, puis réessaie."); },
      onException: e => fail('Le suivi du sol s\'est arrêté : ' + String(e && e.message || e).slice(0, 140)),
      onRender: () => { sample(); follow(); },
      onUpdate: ({ processCpuResult: r }) => { if (r && r.reality) tick(r.reality); },
    }]);
  }
  running = true;
  XR8.run({ canvas: feed, allowedDevices: XR8.XrConfig.device().ANY });
  try { wake = await navigator.wakeLock.request('screen'); } catch {}
}
function stop() { if (!running) return; running = false; try { XR8.stop(); } catch {} if (wake) { wake.release(); wake = null; } }
function fail(msg) { if (!running) return; stop(); T = null; intro(msg); }
document.addEventListener('visibilitychange', async () => {
  if (!running) return;
  if (document.hidden) XR8.pause(); else { XR8.resume(); if (T) { T.last = 0; T.prev = null; } try { wake = await navigator.wakeLock.request('screen'); } catch {} }
});

function size() {
  const d = Math.min(2, devicePixelRatio || 1);
  for (const c of [feed, over]) { c.width = Math.round(innerWidth * d); c.height = Math.round(innerHeight * d); }
  ox.setTransform(d, 0, 0, d, 0, 0);
}
function place() {           // la caméra part à la hauteur indiquée, au-dessus du sol y = 0
  XR8.XrController.updateCameraProjectionMatrix({
    origin: { x: 0, y: opt.height / 100, z: 0 }, facing: { w: 1, x: 0, y: 0, z: 0 },
    cam: { pixelRectWidth: feed.width, pixelRectHeight: feed.height, nearClipPlane: .01, farClipPlane: 100 },
  });
}
addEventListener('resize', () => { if (running) size(); });

/* ── Étapes pendant la caméra ── */
const tip = (...k) => h('div', { class: 'tip', role: 'status' }, ...k);
function scanUI() {
  const bar = h('progress', { max: 1, value: 0, 'aria-label': 'Repérage du sol' });
  foot.replaceChildren(tip(h('p', {}, h('b', {}, '1. Repérage. '), "Avance et recule doucement l'aspirateur. Les points blancs doivent se coller au sol."), bar));
  T.bar = bar;
}
function aimUI() {
  T.mode = 'aim'; foot.classList.add('high'); foot.replaceChildren(tip(h('p', {}, h('b', {}, "2. L'embout. "), "Pose l'aspirateur, puis touche un bout de l'embout à l'écran, et ensuite l'autre bout. S'il n'est pas visible, touche le sol là où il serait.")));
}
function aimed() {
  foot.classList.toggle('high', T.track.y > innerHeight * .5);   // la consigne se met du côté où l'embout n'est pas
  foot.replaceChildren(tip(h('p', {}, "La barre jaune est-elle bien sur l'embout ? Sinon, touche à nouveau. Épaisse : l'embout est suivi. Fine : il n'est pas reconnu.")), btn("C'est bien l'embout", startUI, 'ok'),
    btn("L'embout n'est pas visible", () => { T.track.off = true; T.offset = T.offset0; startUI(); }));
}
function startUI() {
  T.mode = 'ready'; foot.classList.remove('high'); foot.replaceChildren(tip(h('p', {}, h('b', {}, '3. Le repère. '), "Mets l'embout contre un endroit facile à retrouver, comme un pied de meuble. Tu y reviendras à la fin, dans le même sens.")), floorWarning() || '',
    btn('DÉMARRER', () => {
      T.mode = 'run'; T.offset0 = T.offset; T.seen = T.slip = 0; T.mark = { ...T.nozzle }; T.prev = null; T.wasOk = true; T.log = []; T.fix = T.fix || null; T.time = T.lost = T.losses = T.jumps = T.dist = T.frames = 0; map.hidden = false;
      runUI();
    }, 'main'));
}
function runUI() { T.ui = 'run'; foot.replaceChildren(btn('Terminer', endUI)); }

/* ── Sol perdu : conseil, puis recalage sur le repère sans effacer la trace ── */
function lostUI() {
  T.ui = 'lost';
  const why = T.cause === 'engine' ? 'Arrête-toi et vise une zone bien éclairée, avec des joints ou des veines visibles.'
    : `Le téléphone semble à ${num(cam.p.y * 100, 0)} cm du sol au lieu de ${opt.height} cm. Remets-le à sa hauteur.`;
  foot.replaceChildren(tip(h('p', {}, h('b', {}, 'Sol perdu. '), why + ' Si rien ne revient, recale-toi.')),
    btn('ME RECALER SUR LE REPÈRE', recalUI, 'main'), btn('Terminer', endUI));
}
function recalUI() {
  T.ui = 'recal'; T.fix = null; T.prev = null;
  place(); XR8.XrController.recenter();       // relance le suivi ; la nouvelle position est raccordée à l'ancienne ci-dessous
  T.recalBtn = btn('JE SUIS AU REPÈRE', () => {
    const n = T.nozzle, m = T.mark, a = Math.atan2(n.rx, n.rz), b = Math.atan2(m.rx, m.rz), t = b - a;
    const q = { w: Math.cos(t / 2), x: 0, y: Math.sin(t / 2), z: 0 }, p = rot(q, { x: n.x, y: 0, z: n.z });
    T.fix = { q, d: { x: m.x - p.x, y: 0, z: m.z - p.z } }; T.prev = null; T.resets++; runUI();
  }, 'main');
  T.recalBtn.disabled = true;
  foot.replaceChildren(tip(h('p', {}, h('b', {}, 'Recalage. '), "Remets l'embout contre le repère de départ, dans le même sens et à la même hauteur qu'au début. Le bouton s'allume quand le sol est retrouvé.")),
    T.recalBtn, btn('Terminer sans repère', () => report(false)));
}

/* ── Lumière et détails du sol, mesurés sur l'image de la caméra ── */
const probe = document.createElement('canvas'), pc = probe.getContext('2d', { willReadFrequently: true });
function sample() {
  const now = performance.now(); if (!T || now - T.sampled < 500) return; T.sampled = now;
  const w = probe.width = 96, hh = probe.height = Math.round(96 * feed.height / feed.width);
  try { pc.drawImage(feed, 0, 0, w, hh); } catch { return; }
  const d = pc.getImageData(0, 0, w, hh).data, g = i => d[i * 4] * .3 + d[i * 4 + 1] * .59 + d[i * 4 + 2] * .11;
  let sum = 0, edge = 0, n = 0;
  for (let y = 2; y < hh - 2; y += 2) for (let x = 2; x < w - 2; x += 2) { const i = y * w + x, v = g(i); sum += v; edge += Math.abs(g(i + 2) - v) + Math.abs(g(i + 2 * w) - v); n++; }
  if (!sum) return;                           // image illisible : on ne conclut rien
  const mix = (a, b) => a == null ? b : a * .6 + b * .4;
  T.light = mix(T.light, sum / n / 2.55); T.detail = mix(T.detail, edge / n / 2);
}
/* ── Suivi de l'embout dans l'image ──
   On mémorise l'apparence autour du point touché, puis on la recherche près de sa dernière position.
   Les points qui changent tout le temps (le sol qui défile) comptent peu ; ceux qui restent pareils (l'aspirateur) comptent beaucoup. */
const GW = 120, eye = document.createElement('canvas'), ec = eye.getContext('2d', { willReadFrequently: true });
function follow() {
  const t = T && T.track, now = performance.now();
  if (!t || t.off || !cam || !T.nozzle || now - (t.at || 0) < 45) return; t.at = now;
  const k = innerWidth / GW, GH = Math.round(innerHeight / k);
  if (eye.width !== GW || eye.height !== GH) { eye.width = GW; eye.height = GH; }
  try { ec.drawImage(feed, 0, 0, GW, GH); } catch { return; }
  const px = ec.getImageData(0, 0, GW, GH).data;

  if (!t.tpl) {                               // apprentissage
    const n = T.nozzle, w = opt.width / 200, a = project({ x: n.x - n.rx * w, y: 0, z: n.z - n.rz * w }, cam), b = project({ x: n.x + n.rx * w, y: 0, z: n.z + n.rz * w }, cam);
    const wide = a && b ? Math.hypot(a.x - b.x, a.y - b.y) / k : 40, hw = Math.max(8, Math.min(46, Math.round(wide * .65))), hh = Math.max(7, Math.min(18, Math.round(hw * .4)));
    const ang = a && b ? Math.atan2(b.y - a.y, b.x - a.x) : 0, ca = Math.cos(ang), sa = Math.sin(ang);
    const sx = Math.max(1, Math.ceil(hw / 11)), sy = Math.max(1, Math.ceil(hh / 7)), cx = Math.round(t.x / k), cy = Math.round(t.y / k);
    t.tpl = []; t.gx = cx; t.gy = cy; t.sep = Math.max(4, hh * .5); t.base = 5; t.miss = 0; t.ff = t.fd = 0; t.prev = null;
    for (let v = -hh; v <= hh; v += sy) for (let u = -hw; u <= hw; u += sx) {
      const dx = Math.round(u * ca - v * sa), dy = Math.round(u * sa + v * ca), x = cx + dx, y = cy + dy; if (x < 0 || y < 0 || x >= GW || y >= GH) continue;
      const i = (y * GW + x) * 4, c = [px[i], px[i + 1], px[i + 2]]; t.tpl.push({ dx, dy, c0: c, c: [...c], v: 12, w: 1 / 18 });
    }
    t.all = t.tpl.reduce((q, p) => q + p.w, 0); t.ok = true; return;
  }

  const cost = (x, y) => {
    let sw = 0, m = 0;
    for (const p of t.tpl) { const X = x + p.dx, Y = y + p.dy; if (X < 0 || Y < 0 || X >= GW || Y >= GH) continue; const i = (Y * GW + X) * 4; sw += p.w; m += p.w * (px[i] + px[i + 1] + px[i + 2] - p.c[0] - p.c[1] - p.c[2]); }
    if (sw < t.all * .55) return 1e3;
    m = m / sw / 3 * .6; let s = 0;           // tolère un changement d'éclairage
    for (const p of t.tpl) { const X = x + p.dx, Y = y + p.dy; if (X < 0 || Y < 0 || X >= GW || Y >= GH) continue; const i = (Y * GW + X) * 4; s += p.w * (Math.abs(px[i] - p.c[0] - m) + Math.abs(px[i + 1] - p.c[1] - m) + Math.abs(px[i + 2] - p.c[2] - m)); }
    return s / sw / 3;
  };
  const lost = t.miss > 8, S = lost ? 24 : 12, st = lost ? 2 : 1, res = [];
  let best = { c: 1e9 };
  for (let dy = -S; dy <= S; dy += st) for (let dx = -S; dx <= S; dx += st) {
    const q = { x: t.gx + dx, y: t.gy + dy, c: cost(t.gx + dx, t.gy + dy) }; q.s = q.c + Math.hypot(dx, dy) * .04; res.push(q); if (q.s < (best.s ?? 1e9)) best = q;
  }
  let second = 1e9; for (const q of res) if (Math.max(Math.abs(q.x - best.x), Math.abs(q.y - best.y)) >= t.sep) second = Math.min(second, q.c);
  let good = best.c < Math.max(14, t.base * 2.2) && second - best.c > Math.max(1.2, best.c * .12);
  const jump = Math.hypot(best.x - t.gx, best.y - t.gy);
  if (good && jump > 8) {                     // grand saut : on attend une confirmation
    const c = t.cand; t.cand = best; if (!c || Math.hypot(c.x - best.x, c.y - best.y) > 4) good = false;
  } else if (good) t.cand = null;
  t.ok = good; if (!good) { t.miss++; t.prev = null; return; }
  t.miss = 0; t.base += (best.c - t.base) * .05;

  const sub = (a, b, c) => { const q = a - 2 * b + c; return q > 1e-6 && a < 999 && c < 999 ? Math.max(-.5, Math.min(.5, (a - c) / (2 * q))) : 0; };
  const x = best.x + sub(cost(best.x - 1, best.y), best.c, cost(best.x + 1, best.y)), y = best.y + sub(cost(best.x, best.y - 1), best.c, cost(best.x, best.y + 1));
  t.gx = best.x; t.gy = best.y;
  for (const p of t.tpl) {
    const X = best.x + p.dx, Y = best.y + p.dy; if (X < 0 || Y < 0 || X >= GW || Y >= GH) continue; const i = (Y * GW + X) * 4;
    p.v += ((Math.abs(px[i] - p.c[0]) + Math.abs(px[i + 1] - p.c[1]) + Math.abs(px[i + 2] - p.c[2])) / 3 - p.v) * .06; p.w = 1 / (6 + p.v);
    for (let j = 0; j < 3; j++) p.c[j] += (.5 * p.c0[j] + .5 * px[i + j] - p.c[j]) * .04;   // s'adapte, mais reste ancré au départ
  }
  t.all = t.tpl.reduce((q, p) => q + p.w, 0);

  const hit = floorAt(x * k, y * k, cam); if (!hit) { t.ok = false; return; }
  if (t.prev) {                               // ce qu'on suit défile comme le sol ? alors ce n'est pas l'aspirateur
    const f = project(t.prev.hit, cam);
    if (f) { const fx = f.x / k - t.prev.x, fy = f.y / k - t.prev.y; t.ff = t.ff * .98 + fx * fx + fy * fy; t.fd = t.fd * .98 + fx * (x - t.prev.x) + fy * (y - t.prev.y); }
    if (t.ff > 300 && t.fd / t.ff > .6) { t.off = t.floor = true; t.ok = false; T.offset = T.offset0; return; }
  }
  t.prev = { x, y, hit };
  if (T.cause) return;
  const o = rot(inv(cam.q), minus(hit, cam.p)), a = .4;
  T.offset = { x: T.offset.x + (o.x - T.offset.x) * a, y: T.offset.y + (o.y - T.offset.y) * a, z: T.offset.z + (o.z - T.offset.z) * a };
  if (T.mode === 'run') T.slip = Math.max(T.slip, Math.hypot(T.offset.x - T.offset0.x, T.offset.y - T.offset0.y, T.offset.z - T.offset0.z));
}

const LIGHT_MIN = 22, DETAIL_MIN = 3.5;
function floorWarning() {
  const dark = T.light != null && T.light < LIGHT_MIN, plain = T.detail != null && T.detail < DETAIL_MIN;
  if (!dark && !plain) return null;
  return h('p', { class: 'notice warn', role: 'alert' }, dark ? "L'image est très sombre. Allume d'autres lampes avant de démarrer, sinon le sol risque d'être perdu."
    : "Le sol paraît très uni à l'image. Vise des joints ou des veines, ou essaie dans une autre pièce.");
}
function endUI() {
  T.ui = 'end';
  foot.replaceChildren(tip(h('p', {}, "Remets l'embout exactement contre ton repère de départ.")),
    btn('JE SUIS AU REPÈRE', () => report(true), 'main'), btn('Terminer sans repère', () => report(false)),
    btn('Continuer à aspirer', runUI));
}
over.addEventListener('pointerdown', e => {
  if (!T || T.mode !== 'aim' || !cam) return;
  const say = t => foot.replaceChildren(tip(h('p', {}, t)));
  const hit = floorAt(e.clientX, e.clientY, cam);
  if (!hit) return say("Ce point n'est pas sur le sol. Touche plus bas.");
  if (!T.tap1) { T.offset = T.offset0 = T.nozzle = T.track = null; T.tap1 = hit; foot.classList.toggle('high', e.clientY > innerHeight * .5); return say("Premier bout noté. Touche maintenant l'autre bout."); }
  const a = T.tap1, wide = flat(a, hit) * 100; T.tap1 = null;
  if (wide < 10 || wide > 60) return say(`Ces deux points sont à ${num(wide, 0)} cm l'un de l'autre, ce n'est pas la taille d'un embout. Recommence par un bout.`);
  const mid = { x: (a.x + hit.x) / 2, y: 0, z: (a.z + hit.z) / 2 }, at = project(mid, cam), back = inv(cam.q);
  opt.width = wide;
  T.offset = T.offset0 = rot(back, minus(mid, cam.p));   // milieu de l'embout, vu du téléphone
  T.half = rot(back, minus(hit, a));                     // son sens, vu du téléphone
  T.track = { x: at.x, y: at.y, tpl: null, ok: false, off: false, floor: false };
  aimed();
});

/* ── À chaque image ── */
function tick(r) {
  if (!T) return;
  const now = performance.now(), dt = T.last ? Math.min(.25, (now - T.last) / 1000) : 0; T.last = now;
  cam = { p: r.position, q: r.rotation, m: r.intrinsics };
  if (T.fix) cam = { p: add(rot(T.fix.q, cam.p), T.fix.d), q: mul(T.fix.q, cam.q), m: cam.m };   // après un recalage
  // Le téléphone reste à peu près à sa hauteur : sinon, le suivi a décroché même s'il se dit normal
  const base = opt.height / 100;
  T.cause = r.trackingStatus !== 'NORMAL' ? 'engine' : cam.p.y <= base * .4 ? 'low' : cam.p.y >= base * 2.2 ? 'high' : '';
  const ok = !T.cause;
  chip.className = 'chip' + (ok ? '' : ' bad');

  if (T.mode === 'scan') {
    if (ok) { T.okTime += dt; if (T.lastCam) T.travel += Math.min(.1, Math.hypot(cam.p.x - T.lastCam.x, cam.p.y - T.lastCam.y, cam.p.z - T.lastCam.z)); }
    T.lastCam = { ...cam.p }; T.bar.value = Math.min(1, T.okTime / 2.5, T.travel / .5);
    chip.textContent = ok ? 'Sol repéré' : 'Je cherche le sol';
    if (T.bar.value >= 1) aimUI();
    else if (now - T.since > 20000 && !T.skip) { T.skip = true; foot.append(btn('Continuer quand même', aimUI)); }
  }

  if (T.offset) {
    const n = add(cam.p, rot(cam.q, T.offset)), d = rot(cam.q, T.half), l = Math.hypot(d.x, d.z) || 1;
    T.nozzle = { x: n.x, y: 0, z: n.z, lift: n.y, rx: d.x / l, rz: d.z / l };
  }

  if (T.mode === 'run') {
    T.time += dt; T.frames++; const tr = T.track; if (tr && !tr.off && tr.ok) T.seen += dt;
    if (!ok) {
      T.lost += dt; T.prev = null;
      if (T.wasOk) { T.losses++; T.log.push({ t: T.time, cause: T.cause, y: cam.p.y, d: 0, light: T.light, detail: T.detail, back: false }); }
      const e = T.log[T.log.length - 1]; if (e && !e.back) e.d += dt;
      if (e && e.d > 3 && T.ui === 'run') lostUI();
    } else {
      const e = T.log[T.log.length - 1]; if (e) e.back = true;
      if (T.ui === 'lost') runUI();
      T.hMin = Math.min(T.hMin, cam.p.y); T.hMax = Math.max(T.hMax, cam.p.y);
      const n = T.nozzle, d = T.prev ? flat(n, T.prev) : 0;
      if (T.prev && dt && d / dt > JUMP && d > .15) { T.jumps++; T.prev = n; }
      else if (n.lift > LIFT || T.ui === 'recal') T.prev = null;   // levé ou en recalage : on ne peint pas
      else { paint(T.prev || n, n, d); T.dist += d; T.prev = n; }
    }
    const a = T.cells.size * CELL * CELL;
    chip.replaceChildren(h('b', {}, clock(T.time)), !ok ? 'Sol perdu' : T.nozzle.lift > LIFT ? 'Embout levé' : num(a) + ' m²', ok && tr && !tr.off && !tr.ok ? h('div', {}, 'Embout non vu') : '');
    if (T.frames % 6 === 0) plan(map, false);
  } else if (T.mode !== 'scan') chip.textContent = ok ? 'Sol repéré' : 'Sol perdu';
  T.wasOk = ok;
  if (T.ui === 'recal') T.recalBtn.disabled = !ok;
  draw(ok);
}

function paint(a, b, d) {    // balaie la largeur de l'embout entre deux positions
  const steps = Math.max(1, Math.ceil(d / (CELL * .5))), half = opt.width / 200, bars = Math.max(1, Math.ceil(half * 2 / (CELL * .5)));
  for (let i = 1; i <= steps; i++) {
    const t = i / steps, x = a.x + (b.x - a.x) * t, z = a.z + (b.z - a.z) * t;
    for (let j = 0; j <= bars; j++) {
      const o = -half + 2 * half * j / bars, ix = Math.floor((x + b.rx * o) / CELL), iz = Math.floor((z + b.rz * o) / CELL);
      T.cells.set(ix + ',' + iz, [ix, iz]);
    }
  }
}

function draw(ok) {
  const W = innerWidth, H = innerHeight; ox.clearRect(0, 0, W, H);
  const at = (x, z) => project({ x, y: 0, z }, cam);
  // Trace : toutes les cases dans un seul tracé, pour éviter les coutures
  ox.beginPath();
  for (const [ix, iz] of T.cells.values()) {
    const x = ix * CELL, z = iz * CELL; if (Math.abs(x - cam.p.x) + Math.abs(z - cam.p.z) > 5) continue;
    const a = at(x, z); if (!a || a.x < -200 || a.x > W + 200 || a.y < -200 || a.y > H + 300) continue;
    const b = at(x + CELL, z), c = at(x + CELL, z + CELL), d = at(x, z + CELL); if (!b || !c || !d) continue;
    ox.moveTo(a.x, a.y); ox.lineTo(b.x, b.y); ox.lineTo(c.x, c.y); ox.lineTo(d.x, d.y); ox.closePath();
  }
  ox.fillStyle = 'rgba(61,240,176,.5)'; ox.fill();
  // Points collés au sol, tous les 25 cm
  const look = floorAt(W / 2, H / 2, cam) || cam.p, gx = Math.round(look.x / .25), gz = Math.round(look.z / .25);
  ox.fillStyle = ok ? 'rgba(255,255,255,.85)' : 'rgba(255,64,88,.85)';
  for (let i = -8; i <= 8; i++) for (let j = -8; j <= 8; j++) { const s = at((gx + i) * .25, (gz + j) * .25); if (s) ox.fillRect(s.x - 2, s.y - 2, 4, 4); }
  if (T.mark) { const s = project(T.mark, cam); if (s) { ox.strokeStyle = '#ff4058'; ox.lineWidth = 5; ox.beginPath(); ox.moveTo(s.x - 14, s.y - 14); ox.lineTo(s.x + 14, s.y + 14); ox.moveTo(s.x + 14, s.y - 14); ox.lineTo(s.x - 14, s.y + 14); ox.stroke(); } }
  if (T.tap1) { const s = project(T.tap1, cam); if (s) { ox.fillStyle = '#ffcf33'; ox.beginPath(); ox.arc(s.x, s.y, 9, 0, 7); ox.fill(); } }
  if (T.nozzle) {
    const n = T.nozzle, w = opt.width / 200, a = at(n.x - n.rx * w, n.z - n.rz * w), b = at(n.x + n.rx * w, n.z + n.rz * w);
    if (a && b) { const sure = T.track && T.track.ok && !T.track.off; ox.strokeStyle = '#ffcf33'; ox.lineWidth = sure ? 9 : 4; ox.lineCap = 'round'; ox.beginPath(); ox.moveTo(a.x, a.y); ox.lineTo(b.x, b.y); ox.stroke(); }
  }
}

function plan(cv, big) {     // plan vu du dessus, cadré sur la zone parcourue
  const c = cv.getContext('2d'), S = cv.width; c.clearRect(0, 0, S, S);
  let x0 = T.nozzle.x, x1 = x0, z0 = T.nozzle.z, z1 = z0;
  for (const [ix, iz] of T.cells.values()) { const x = ix * CELL, z = iz * CELL; x0 = Math.min(x0, x); x1 = Math.max(x1, x + CELL); z0 = Math.min(z0, z); z1 = Math.max(z1, z + CELL); }
  const span = Math.max(1.5, x1 - x0, z1 - z0) * 1.15, k = S / span, mx = (x0 + x1) / 2 - span / 2, mz = (z0 + z1) / 2 - span / 2;
  c.fillStyle = '#3df0b0'; for (const [ix, iz] of T.cells.values()) c.fillRect((ix * CELL - mx) * k, (iz * CELL - mz) * k, CELL * k + .7, CELL * k + .7);
  const dot = (p, col, r) => { c.fillStyle = col; c.beginPath(); c.arc((p.x - mx) * k, (p.z - mz) * k, r, 0, 7); c.fill(); };
  if (T.mark) dot(T.mark, '#ff4058', S * .025); dot(T.nozzle, '#ffcf33', S * .025);
  if (big) { c.fillStyle = '#f3f0e6'; c.fillRect(S * .04, S * .95, k, 6); c.font = '500 26px "Chakra Petch",sans-serif'; c.fillText('1 m', S * .04, S * .935); }
}

/* ── Bilan ── */
function report(back) {
  const gap = back && !T.cause ? flat(T.nozzle, T.mark) * 100 : null, t = Math.max(.1, T.time), area = T.cells.size * CELL * CELL;
  const rows = [['Durée', clock(T.time)], ['Surface aspirée', num(area) + ' m²'], ['Distance parcourue', num(T.dist, 0) + ' m'],
    ['Écart au retour sur le repère', gap == null ? (back ? 'non mesuré, sol perdu' : 'non mesuré') : num(gap, 0) + ' cm'], ['Temps sans voir le sol', num(T.lost / t * 100, 0) + ' %'],
    ['Pertes du sol', String(T.losses)], ['Sauts de position', String(T.jumps)], ['Recalages', String(T.resets)], ['Images par seconde', num(T.frames / t, 0)],
    ['Embout bien suivi', !T.track || T.track.floor ? 'abandonné, le point touché était le sol' : T.track.off ? 'sans suivi' : num(T.seen / t * 100, 0) + ' %'],
    ['Glissement corrigé', !T.track || T.track.off ? 'aucun' : num(T.slip * 100, 0) + ' cm'], ['Hauteur calculée', T.hMax ? `${num(T.hMin * 100, 0)} à ${num(T.hMax * 100, 0)} cm` : 'inconnue'],
    ['Lumière', T.light == null ? 'inconnue' : num(T.light, 0) + ' / 100'], ['Détails du sol', T.detail == null ? 'inconnus' : num(T.detail)]];
  const causes = { engine: 'le moteur ne suit plus', low: 'hauteur calculée trop basse', high: 'hauteur calculée trop haute' };
  const lossText = T.log.slice(0, 8).map((e, i) => `Perte ${i + 1} à ${clock(e.t)} : ${causes[e.cause]}, hauteur ${num(e.y * 100, 0)} cm, lumière ${e.light == null ? '?' : num(e.light, 0)}, détails ${e.detail == null ? '?' : num(e.detail)}, ${e.back ? 'retrouvé après ' + num(e.d) + ' s' : 'jamais retrouvé'}`);
  const cv = h('canvas', { id: 'plan', width: 700, height: 700, role: 'img', 'aria-label': 'Plan de la zone aspirée' }); plan(cv, true);
  stop(); $('#ar').hidden = true; $('#app').hidden = false;
  let verdict = '';
  const picks = h('div', { class: 'picks' }, ['Oui', 'Un peu décalée', 'Non'].map(v => h('button', { type: 'button', class: 'pick', 'aria-pressed': 'false',
    onclick: e => { verdict = v; [...picks.children].forEach(b => b.setAttribute('aria-pressed', String(b === e.currentTarget))); } }, v)));
  const text = () => ['Aspi Arcade, test du sol', ...rows.map(([a, b]) => `${a} : ${b}`), ...lossText, `Trace collée au sol : ${verdict || 'pas répondu'}`, `Réglages : hauteur ${opt.height} cm, embout mesuré à ${num(opt.width, 0)} cm`].join('\n');
  const copy = btn('COPIER LE BILAN', async () => {
    try { await navigator.clipboard.writeText(text()); copy.textContent = 'COPIÉ'; }
    catch { copy.replaceWith(h('textarea', { rows: 12, readonly: true, style: 'width:100%;background:var(--bg);color:inherit;font:inherit;padding:12px' }, text())); }
  }, 'main');
  $('#app').replaceChildren(h('h1', {}, 'Bilan'), cv,
    h('p', { class: 'dim' }, 'Vert : sol aspiré. Rouge : départ. Jaune : arrivée. Ça ressemble à ta pièce ?'),
    h('dl', { class: 'facts' }, rows.flatMap(([a, b]) => [h('dt', {}, a), h('dd', {}, b)])),
    ...(lossText.length ? [h('div', { class: 'stack' }, h('h2', {}, 'Pertes du sol'), ...lossText.map(l => h('p', {}, l)))] : []),
    h('div', { class: 'stack' }, h('h2', {}, 'La trace restait-elle collée au sol ?'), picks),
    h('div', { class: 'stack push' }, copy, btn('Refaire un test', () => intro())));
  scrollTo(0, 0);
}

intro();
