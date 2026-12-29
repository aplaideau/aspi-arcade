'use strict';
/* Aspi Arcade : tout se passe dans le téléphone. Aucune image ni aucun score n'est envoyé. */

/* ───────── Réglages du jeu ───────── */
const CFG = {
  durations: [{ s: 300, label: '5 min' }, { s: 600, label: '10 min' }],
  practice: 60,          // partie d'essai, ne compte pas
  bossTime: 30,          // durée du boss final (s)
  coinEvery: 1.1,        // une pièce au plus toutes les x secondes
  comboStep: 7,          // secondes de mouvement pour gagner un cran de multiplicateur
  comboGrace: 2.5,       // secondes d'arrêt tolérées
  maxMult: 8,
  moveMin: 0.06,         // vitesse minimale (hauteurs d'écran par seconde)
  strokeMin: 0.14,       // longueur minimale d'un aller (hauteurs d'écran)
  bossHp: 18,
};

/* ───────── Sauvegarde locale ───────── */
const KEY = 'aspi-arcade-v1';
const DEFAULTS = {
  pin: null, salt: '',
  rooms: ['Salon', 'Cuisine', 'Chambre', 'Couloir'].map((name, i) => ({ id: 'r' + i, name })),
  games: [], wallets: {},
  rewards: [
    { id: 'w0', name: '30 min de jeu en plus', price: 600 },
    { id: 'w1', name: "5 € d'argent de poche", price: 3000 },
  ],
  claims: [], last: { who: 'AAA', room: 'r0', dur: 300 }, mute: false,
};
let S = load(), storageOk = true;
function load() {
  try { return Object.assign(structuredClone(DEFAULTS), JSON.parse(localStorage.getItem(KEY) || '{}')); }
  catch { return structuredClone(DEFAULTS); }
}
function save() {
  try { localStorage.setItem(KEY, JSON.stringify(S)); storageOk = true; } catch { storageOk = false; }
}
const uid = () => Date.now().toString(36) + Math.random().toString(36).slice(2, 6);
const fmt = n => Math.round(n).toLocaleString('fr-BE').replace(/[  ]/g, ' ');
const roomName = id => (S.rooms.find(r => r.id === id) || { name: 'Pièce supprimée' }).name;
const validated = () => S.games.filter(g => g.status === 'ok');
const roomLevel = id => 1 + Math.floor(validated().filter(g => g.room === id).length / 2);
const pending = () => S.games.filter(g => g.status === 'wait');

/* ───────── Petits outils d'interface ───────── */
const $ = s => document.querySelector(s);
function h(tag, props = {}, ...kids) {
  const el = document.createElement(tag);
  for (const [k, v] of Object.entries(props)) {
    if (v == null || v === false) continue;
    if (k.startsWith('on')) el.addEventListener(k.slice(2), v);
    else if (k === 'class') el.className = v;
    else el.setAttribute(k, v === true ? '' : v);
  }
  el.append(...kids.flat().filter(k => k != null && k !== false));
  return el;
}
const btn = (label, fn, cls = '') => h('button', { type: 'button', class: 'btn ' + cls, onclick: fn }, label);
function screen(...kids) { $('#app').replaceChildren(...kids.flat().filter(Boolean)); scrollTo(0, 0); }
const topbar = (title, back = home) => h('div', { class: 'bar' },
  h('h1', {}, title), h('button', { type: 'button', class: 'back', onclick: back }, 'Retour'));

const dlg = $('#dlg');
function modal(build) {
  return new Promise(res => {
    let out = null;
    const close = v => { out = v; dlg.close(); };
    dlg.replaceChildren(build(close));
    dlg.onclose = () => res(out);
    dlg.showModal();
  });
}

/* ───────── Code parent ───────── */
async function hash(pin, salt) {
  const b = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(salt + pin));
  return [...new Uint8Array(b)].map(x => x.toString(16).padStart(2, '0')).join('');
}
let tries = 0, lockedUntil = 0;
const pinInput = label => h('input', { type: 'password', class: 'pin', inputmode: 'numeric', maxlength: 4, autocomplete: 'off', 'aria-label': label });

function askPin(why) {
  return modal(close => {
    const inp = pinInput('Code parent'), err = h('p', { class: 'err', role: 'alert' });
    const check = async e => {
      e.preventDefault();
      const wait = Math.ceil((lockedUntil - Date.now()) / 1000);
      if (wait > 0) { err.textContent = `Trop d'essais. Réessaie dans ${wait} s.`; return; }
      if (await hash(inp.value, S.salt) === S.pin) { tries = 0; return close(true); }
      inp.value = ''; inp.focus();
      if (++tries >= 5) { tries = 0; lockedUntil = Date.now() + 60000; err.textContent = "Trop d'essais. Réessaie dans 60 s."; }
      else err.textContent = 'Ce code ne correspond pas.';
    };
    return h('form', { class: 'stack', onsubmit: check },
      h('h2', {}, 'Code parent'), h('p', {}, why), inp, err,
      h('button', { class: 'btn ok' }, 'Valider le code'), btn('Annuler', () => close(false)));
  });
}
function choosePin(first) {
  return modal(close => {
    const a = pinInput('Nouveau code'), b = pinInput('Répète le code'), err = h('p', { class: 'err', role: 'alert' });
    const go = async e => {
      e.preventDefault();
      if (!/^\d{4}$/.test(a.value)) { err.textContent = 'Le code doit avoir 4 chiffres.'; a.focus(); return; }
      if (a.value !== b.value) { err.textContent = 'Les deux codes sont différents.'; b.value = ''; b.focus(); return; }
      S.salt = uid(); S.pin = await hash(a.value, S.salt); save(); close(true);
    };
    return h('form', { class: 'stack', onsubmit: go },
      h('h2', {}, first ? 'Crée le code parent' : 'Change le code'),
      h('p', {}, 'Il sert à valider les parties et les récompenses. Garde-le pour toi.'),
      h('label', {}, 'Code à 4 chiffres', a), h('label', {}, 'Encore une fois', b), err,
      h('button', { class: 'btn ok' }, 'Enregistrer le code'), btn('Annuler', () => close(false)));
  });
}

/* ───────── Écrans ───────── */
function home() {
  const best = validated().sort((a, b) => b.score - a.score)[0];
  const wait = pending().length;
  const art = h('canvas', { width: 320, height: 110, 'aria-hidden': 'true', style: 'width:100%;image-rendering:pixelated' });
  drawAttract(art);
  screen(
    h('div', { class: 'logo', role: 'heading', 'aria-level': 1 }, 'ASPI', h('span', {}, 'ARCADE')),
    art,
    !storageOk && h('p', { class: 'notice warn' }, 'Ce navigateur bloque la sauvegarde : les scores seront perdus à la fermeture.'),
    best && h('div', { style: 'text-align:center' }, h('h2', {}, 'RECORD À BATTRE'),
      h('div', { class: 'big' }, fmt(best.score)), h('p', { class: 'dim' }, `${best.who}, ${roomName(best.room)}`)),
    !S.pin && h('div', { class: 'notice stack' },
      h('p', {}, "Avant la première vraie partie, un parent doit créer son code. C'est lui qui valide le sol propre."),
      btn('Je suis le parent : créer le code', async () => { if (await choosePin(true)) parent(); }, 'ok')),
    h('div', { class: 'stack push' },
      S.pin ? btn('JOUER', setup, 'main') : btn('ESSAI 1 MIN', () => prepare({ practice: true }), 'main'),
      S.pin && wait > 0 && btn(wait > 1 ? `${wait} parties à faire valider` : '1 partie à faire valider', validate, 'ok'),
      h('div', { class: 'row' }, btn('Scores', scores), btn('Cagnotte', bank)),
      S.pin && btn('Espace parent', async () => { if (await askPin("Pour ouvrir l'espace parent.")) parent(); }),
      h('a', { href: 'guide/', class: 'back', style: 'display:block;text-align:center;color:var(--mint)' }, 'Comment ça marche, conseils et accessoires')),
  );
}

function setup() {
  const pick = { ...S.last };
  if (!S.rooms.some(r => r.id === pick.room)) pick.room = S.rooms[0].id;
  const L = [...pick.who];
  const wheels = h('div', { class: 'initials' }, L.map((_, i) => {
    const b = h('b', {}, L[i]);
    const turn = d => () => { L[i] = String.fromCharCode(65 + (L[i].charCodeAt(0) - 65 + d + 26) % 26); b.textContent = L[i]; sfx.tick(); };
    return h('div', { class: 'wheel' },
      h('button', { type: 'button', 'aria-label': `Lettre ${i + 1} suivante`, onclick: turn(1) }, '▲'), b,
      h('button', { type: 'button', 'aria-label': `Lettre ${i + 1} précédente`, onclick: turn(-1) }, '▼'));
  }));
  const picks = (items, key) => {
    const box = h('div', { class: 'picks' });
    items.forEach(([v, label]) => box.append(h('button', {
      type: 'button', class: 'pick', 'aria-pressed': String(pick[key] === v),
      onclick: e => { pick[key] = v; [...box.children].forEach(c => c.setAttribute('aria-pressed', String(c === e.currentTarget))); },
    }, label)));
    return box;
  };
  screen(topbar('Nouvelle partie'),
    h('div', { class: 'stack' }, h('h2', {}, 'Ton pseudo'), wheels),
    h('div', { class: 'stack' }, h('h2', {}, 'La pièce à aspirer'),
      picks(S.rooms.map(r => [r.id, `${r.name} · niv. ${roomLevel(r.id)}`]), 'room')),
    h('div', { class: 'stack' }, h('h2', {}, 'La durée'), picks(CFG.durations.map(d => [d.s, d.label]), 'dur')),
    h('div', { class: 'stack push' },
      btn('CONTINUER', () => { pick.who = L.join(''); S.last = pick; save(); prepare({ ...pick }); }, 'main'),
      btn('Essai 1 min (ne compte pas)', () => prepare({ practice: true }))));
}

function prepare(opts) {
  const err = h('p', { class: 'err', role: 'alert' });
  const go = btn('LANCER', async () => {
    go.disabled = true; err.textContent = '';
    sfx.unlock();
    const motion = askMotion();           // doit partir directement du toucher (iOS)
    try { await openCamera(); await motion; startGame(opts); }
    catch (e) {
      closeCamera(); go.disabled = false;
      err.textContent = e && e.name === 'NotAllowedError'
        ? "La caméra est bloquée. Autorise-la pour ce site dans les réglages de Safari, puis réessaie."
        : "La caméra ne démarre pas. Ferme les autres applis qui l'utilisent, puis réessaie.";
    }
  }, 'main');
  screen(topbar('Prépare-toi', opts.practice ? home : setup),
    h('ol', { class: 'stack', style: 'padding-left:1.3em' },
      h('li', {}, "Fixe bien le téléphone sur le manche, écran vers toi, caméra arrière vers le sol."),
      h('li', {}, "Monte le son à fond : l'aspirateur fait du bruit."),
      h('li', {}, 'Allume l\'aspirateur et avance. Les pièces à ta portée sont aspirées dans le cercle.'),
      h('li', {}, 'Ne t\'arrête pas : ton multiplicateur monte jusqu\'à x8.'),
      h('li', {}, `Les ${CFG.bossTime} dernières secondes, bats le boss avec de grands allers-retours pour tout doubler.`)),
    h('p', { class: 'dim' }, 'Garde un œil sur les meubles et le fil. Les images de la caméra restent dans le téléphone.'),
    h('div', { class: 'stack push' }, err, go));
}

function result(g) {
  const list = validated().filter(x => x.room === g.room);
  const rank = 1 + list.filter(x => x.score > g.score).length;
  screen(h('h1', {}, g.practice ? "Fin de l'essai" : 'Partie terminée'),
    h('div', {}, h('h2', {}, 'SCORE'), h('div', { class: 'big' }, fmt(g.score))),
    h('p', {}, `${fmt(g.coins)} pièces. ` + (g.boss ? 'Boss vaincu : tout est doublé !' : "Le boss s'est échappé cette fois.")),
    !g.practice && h('div', { class: 'notice stack' },
      h('p', {}, rank === 1 ? `Nouveau record pour ${roomName(g.room)} si le sol est validé !` : `Place n° ${rank} pour ${roomName(g.room)} si le sol est validé.`),
      h('p', { class: 'dim' }, 'Le score et les pièces comptent dès qu\'un parent a vérifié le sol.')),
    h('div', { class: 'stack push' },
      g.practice ? btn(S.pin ? 'VRAIE PARTIE' : 'ACCUEIL', S.pin ? setup : home, 'main') : btn('FAIRE VALIDER', validate, 'main'),
      btn(g.practice ? "Refaire l'essai" : 'Plus tard', g.practice ? () => prepare({ practice: true }) : home)));
}

async function validate() {
  if (!await askPin('Le sol est propre ? Entre ton code pour juger la partie.')) return home();
  judge();
}
function judge() {
  const list = pending();
  if (!list.length) return scores();
  const set = (g, ok) => {
    g.status = ok ? 'ok' : 'no';
    if (ok) { S.wallets[g.who] = (S.wallets[g.who] || 0) + g.coins; sfx.win(); }
    S.games = S.games.filter(x => x.status !== 'no'); save(); judge();
  };
  screen(topbar('À valider'), list.map(g => h('div', { class: 'notice stack' },
    h('div', { class: 'row' }, h('span', { class: 'who grow' }, g.who), h('span', { class: 'pts' }, fmt(g.score))),
    h('p', {}, `${roomName(g.room)}, ${Math.round(g.dur / 60)} min, ${fmt(g.coins)} pièces`),
    btn('Sol propre : valider', () => set(g, true), 'ok'),
    btn('Pas assez propre : annuler la partie', () => set(g, false)))));
}

function scores(roomId) {
  const sel = typeof roomId === 'string' ? roomId : S.last.room;
  const room = S.rooms.some(r => r.id === sel) ? sel : S.rooms[0].id;
  const list = validated().filter(g => g.room === room).sort((a, b) => b.score - a.score).slice(0, 10);
  screen(topbar('Scores'),
    h('div', { class: 'picks' }, S.rooms.map(r => h('button', { type: 'button', class: 'pick', 'aria-pressed': String(r.id === room), onclick: () => scores(r.id) }, r.name))),
    h('p', { class: 'dim' }, `Niveau ${roomLevel(room)}. La pièce monte d'un niveau toutes les 2 parties validées, et son boss devient plus coriace.`),
    list.length ? h('ol', { class: 'list' }, list.map((g, i) => h('li', { class: i ? '' : 'first' },
      h('span', { class: 'rank' }, i + 1 + '.'), h('span', { class: 'grow' }, h('span', { class: 'who' }, g.who),
        h('small', {}, `${new Date(g.date).toLocaleDateString('fr-BE')} · ${Math.round(g.dur / 60)} min`)), h('span', { class: 'pts' }, fmt(g.score)))))
      : h('p', { class: 'notice' }, 'Aucune partie validée ici. Le premier score sera le record.'),
    h('div', { class: 'stack push' }, S.pin && btn('JOUER', setup, 'main')));
}

function bank(whoArg) {
  const names = Object.keys(S.wallets).sort();
  const who = typeof whoArg === 'string' ? whoArg : names.includes(S.last.who) ? S.last.who : names[0];
  const have = S.wallets[who] || 0;
  const claim = async w => {
    if (!await askPin(`${who} échange ${fmt(w.price)} pièces contre : ${w.name}.`)) return;
    if ((S.wallets[who] || 0) < w.price) return;
    S.wallets[who] -= w.price; S.claims.unshift({ who, name: w.name, price: w.price, date: Date.now() });
    S.claims = S.claims.slice(0, 50); save(); sfx.win(); bank(who);
  };
  const mine = S.claims.filter(c => c.who === who).slice(0, 5);
  screen(topbar('Cagnotte'),
    names.length > 1 && h('div', { class: 'picks' }, names.map(n => h('button', { type: 'button', class: 'pick', 'aria-pressed': String(n === who), onclick: () => bank(n) }, n))),
    who ? h('div', {}, h('h2', {}, who), h('div', { class: 'big' }, fmt(have)), h('p', { class: 'dim' }, 'pièces à dépenser'))
      : h('p', { class: 'notice' }, 'La cagnotte est vide. Les pièces arrivent dès la première partie validée.'),
    h('h2', {}, 'Récompenses'),
    S.rewards.length ? h('ul', { class: 'list' }, S.rewards.map(w => h('li', {},
      h('span', { class: 'grow' }, w.name, h('small', {}, `${fmt(w.price)} pièces` + (who && have < w.price ? `, encore ${fmt(w.price - have)}` : ''))),
      h('button', { type: 'button', class: 'btn small' + (who && have >= w.price ? ' ok' : ''), disabled: !who || have < w.price, onclick: () => claim(w) }, 'Échanger'))))
      : h('p', { class: 'dim' }, "Aucune récompense pour l'instant. Un parent peut en ajouter dans l'espace parent."),
    mine.length > 0 && h('div', { class: 'stack' }, h('h2', {}, 'Derniers échanges'), h('ul', { class: 'list' }, mine.map(c => h('li', {},
      h('span', { class: 'grow' }, c.name, h('small', {}, new Date(c.date).toLocaleDateString('fr-BE'))), h('span', { class: 'pts' }, '-' + fmt(c.price)))))));
}

function parent() {
  const wait = pending().length;
  const editList = (items, render, remove, min) => h('ul', { class: 'list' }, items.map(x => h('li', {},
    h('span', { class: 'grow' }, render(x)),
    h('button', { type: 'button', class: 'btn small', disabled: items.length <= min, onclick: () => { remove(x); save(); parent(); } }, 'Retirer'))));
  const rName = h('input', { type: 'text', maxlength: 24, 'aria-label': 'Nom de la pièce', placeholder: 'Bureau' });
  const wName = h('input', { type: 'text', maxlength: 40, 'aria-label': 'Récompense', placeholder: 'Choix du film' });
  const wPrice = h('input', { type: 'number', min: 1, max: 99999, inputmode: 'numeric', 'aria-label': 'Prix en pièces', placeholder: 'Prix en pièces' });
  const err = h('p', { class: 'err', role: 'alert' });
  screen(topbar('Espace parent'),
    wait > 0 && btn(wait > 1 ? `Juger ${wait} parties` : 'Juger 1 partie', judge, 'ok'),
    h('div', { class: 'stack' }, h('h2', {}, 'Récompenses'),
      h('p', { class: 'dim' }, 'Repère : une partie de 5 min rapporte environ 100 à 250 pièces, le double si le boss est battu.'),
      editList(S.rewards, w => [w.name, h('small', {}, fmt(w.price) + ' pièces')], w => { S.rewards = S.rewards.filter(x => x !== w); }, 0),
      wName, wPrice, err,
      btn('Ajouter la récompense', () => {
        const name = wName.value.trim(), price = Math.round(+wPrice.value);
        if (!name || !(price > 0)) { err.textContent = 'Indique un nom et un prix en pièces.'; return; }
        S.rewards.push({ id: uid(), name, price }); save(); parent();
      })),
    h('div', { class: 'stack' }, h('h2', {}, 'Pièces de la maison'),
      editList(S.rooms, r => r.name, r => { S.rooms = S.rooms.filter(x => x !== r); }, 1),
      rName, btn('Ajouter la pièce', () => { const name = rName.value.trim(); if (!name) return rName.focus(); S.rooms.push({ id: uid(), name }); save(); parent(); })),
    h('div', { class: 'stack' }, h('h2', {}, 'Réglages'), btn('Changer le code parent', async () => { await choosePin(false); parent(); })));
}

/* ───────── Sons ───────── */
const sfx = (() => {
  let ac, out;
  const tone = (f, t, d, type = 'square', v = .25, to) => {
    if (!ac || S.mute) return;
    const t0 = ac.currentTime + t, o = ac.createOscillator(), g = ac.createGain();
    o.type = type; o.frequency.setValueAtTime(f, t0); if (to) o.frequency.exponentialRampToValueAtTime(to, t0 + d);
    g.gain.setValueAtTime(v, t0); g.gain.exponentialRampToValueAtTime(.001, t0 + d);
    o.connect(g).connect(out); o.start(t0); o.stop(t0 + d + .02);
  };
  const seq = (notes, step, d, type, v) => notes.forEach((f, i) => f && tone(f, i * step, d, type, v));
  return {
    unlock() {
      try { if (navigator.audioSession) navigator.audioSession.type = 'playback'; } catch {}
      if (!ac) {
        const AC = window.AudioContext || window.webkitAudioContext; if (!AC) return;
        ac = new AC(); out = ac.createDynamicsCompressor(); out.connect(ac.destination);
      }
      ac.resume();
    },
    tick: () => tone(520, 0, .05, 'square', .12),
    coin: m => { const f = 620 * 2 ** (m / 12); tone(f, 0, .07); tone(f * 1.5, .06, .16); },
    giant: () => seq([523, 659, 784, 1047, 1319], .06, .16),
    up: () => seq([440, 660, 880], .05, .1, 'triangle', .4),
    drop: () => tone(300, 0, .35, 'sawtooth', .18, 70),
    hit: () => tone(180, 0, .12, 'sawtooth', .35, 60),
    alarm: () => seq([392, 311, 392, 311, 392, 311], .16, .15, 'sawtooth', .25),
    count: last => tone(last ? 880 : 440, 0, last ? .4 : .14),
    beat: i => tone([110, 110, 131, 98][i % 4], 0, .14, 'square', .2),
    win: () => seq([523, 523, 523, 659, 784, 0, 659, 784, 1047], .1, .18),
    lose: () => seq([392, 349, 311, 262], .16, .22),
  };
})();

/* ───────── Dessins en pixels ───────── */
const MONSTER = [
  '..#..##..##..#..', '.##.########.##.', '..############..', '.##############.',
  '###oo######oo###', '##oooo####oooo##', '##ookk####kkoo##', '###okk####kko###',
  '.##############.', '###kkkkkkkkkk###', '.##kwkkwwkkwk##.', '.###kkkkkkkk###.',
  '..############..', '.##.##.##.##.##.', '.#...#..#..#..#.',
];
function drawMonster(c, x, y, size, color, flash) {
  const p = size / 16, map = { '#': flash ? '#fff' : color, o: '#f3f0e6', k: '#14060a', w: '#f3f0e6' };
  MONSTER.forEach((row, j) => [...row].forEach((ch, i) => {
    if (ch === '.') return;
    c.fillStyle = map[ch]; c.fillRect(Math.round(x + (i - 8) * p), Math.round(y + (j - 7.5) * p), Math.ceil(p), Math.ceil(p));
  }));
}
function drawCoin(c, x, y, r, phase) {
  const w = Math.max(.18, Math.abs(Math.cos(phase)));
  const disc = (rad, col, oy = 0) => { c.fillStyle = col; c.beginPath(); c.ellipse(x, y + oy, rad * w, rad, 0, 0, 7); c.fill(); };
  disc(r, '#7a3d08', r * .14); disc(r, '#ffcf33'); disc(r * .76, '#e59a12'); disc(r * .66, '#ffcf33');
  c.fillStyle = '#fff3b8'; c.fillRect(x - r * .12 * w, y - r * .38, r * .24 * w, r * .76);
}
function drawAttract(cv) {
  const c = cv.getContext('2d'); let t0;
  const still = matchMedia('(prefers-reduced-motion: reduce)').matches;
  const loop = t => {
    if (!cv.isConnected && t0) return;
    t0 = t0 || t; const s = still ? 1.2 : (t - t0) / 1000;
    c.clearRect(0, 0, 320, 110);
    const mx = -50 + (s * 70) % 620;                  // le monstre fuit, l'aspirateur le suit
    drawMonster(c, mx, 60 + Math.round(Math.sin(s * 9)) * 2, 64, '#ff4058');
    for (let i = 0; i < 9; i++) { const x = 18 + i * 36; if (x > mx + 40 || x < mx - 190) drawCoin(c, x, 66, 9, s * 3 + i); }
    const vx = mx - 110;                              // aspirateur stylisé
    c.strokeStyle = '#3df0b0'; c.lineWidth = 8; c.beginPath(); c.moveTo(vx, 88); c.lineTo(vx - 52, 8); c.stroke();
    c.fillStyle = '#3df0b0'; c.fillRect(vx - 22, 84, 56, 14); c.fillStyle = '#128059'; c.fillRect(vx - 22, 94, 56, 4);
    c.fillStyle = '#f3f0e6'; c.fillRect(vx - 44, 26, 22, 30);
    if (!still) requestAnimationFrame(loop);
  };
  requestAnimationFrame(loop);
}

/* ───────── Caméra et capteurs ───────── */
const cam = $('#cam');
let stream = null;
async function openCamera() {
  closeCamera();
  if (!navigator.mediaDevices) throw new Error('camera');
  stream = await navigator.mediaDevices.getUserMedia({ audio: false, video: { facingMode: 'environment', width: { ideal: 1280 }, height: { ideal: 720 }, frameRate: { ideal: 30 } } });
  cam.srcObject = stream; await cam.play();
}
function closeCamera() { if (stream) stream.getTracks().forEach(t => t.stop()); stream = null; cam.srcObject = null; }

const acc = { x: 0, y: 0, z: 0, mag: 0, flips: [], sign: 0, shaken: false };
function askMotion() {
  const D = window.DeviceMotionEvent;
  return D && D.requestPermission ? D.requestPermission().catch(() => 'denied') : Promise.resolve('granted');
}
addEventListener('devicemotion', e => {
  const a = e.acceleration; if (!a || a.x == null) return;
  for (const k of ['x', 'y', 'z']) acc[k] += (a[k] - acc[k]) * .3;     // filtre les vibrations du moteur
  const m = Math.hypot(acc.x, acc.y, acc.z); acc.mag += (m - acc.mag) * .1;
  const main = ['x', 'y', 'z'].reduce((p, k) => Math.abs(acc[k]) > Math.abs(acc[p]) ? k : p, 'x');
  const s = Math.sign(acc[main]), now = performance.now();
  if (Math.abs(acc[main]) > 5 && s !== acc.sign) { acc.sign = s; acc.flips.push(now); }
  while (acc.flips.length && now - acc.flips[0] > 1500) acc.flips.shift();
  if (acc.flips.length >= 9) { acc.shaken = true; acc.flips.length = 0; }
});

/* Mesure le déplacement du sol entre deux images (recherche du meilleur recouvrement). */
const flow = (() => {
  const W = 54, RX = 9, RY = 12;
  const cv = document.createElement('canvas'), c = cv.getContext('2d', { willReadFrequently: true });
  let H = 0, prev = null;
  function grab(sw, sh) {
    const vw = cam.videoWidth, vh = cam.videoHeight; if (!vw) return null;
    const nh = Math.max(32, Math.min(118, Math.round(W * sh / sw)));
    if (nh !== H) { H = nh; cv.width = W; cv.height = H; prev = null; }
    const k = Math.max(sw / vw, sh / vh), cw = sw / k, ch = sh / k;
    c.drawImage(cam, (vw - cw) / 2, (vh - ch) / 2, cw, ch, 0, 0, W, H);
    const d = c.getImageData(0, 0, W, H).data, g = new Float32Array(W * H); let m = 0;
    for (let i = 0; i < g.length; i++) m += g[i] = d[i * 4] * .3 + d[i * 4 + 1] * .59 + d[i * 4 + 2] * .11;
    m /= g.length; for (let i = 0; i < g.length; i++) g[i] -= m;
    return g;
  }
  return {
    reset() { prev = null; },
    step(sw, sh) {
      const cur = grab(sw, sh); if (!cur) return null;
      const old = prev; prev = cur; if (!old) return null;
      const ry = Math.min(RY, (H >> 1) - 6), cols = 2 * RX + 1, rows = 2 * ry + 1, cost = new Float32Array(cols * rows);
      let best = 1e9, bi = 0, sum = 0;
      for (let dy = -ry; dy <= ry; dy++) for (let dx = -RX; dx <= RX; dx++) {
        let s = 0, n = 0;
        for (let y = ry; y < H - ry; y += 3) for (let x = RX; x < W - RX; x += 2) { s += Math.abs(cur[(y + dy) * W + x + dx] - old[y * W + x]); n++; }
        const i = (dy + ry) * cols + dx + RX; s = s / n + (Math.abs(dx) + Math.abs(dy)) * .004; cost[i] = s; sum += s;
        if (s < best) { best = s; bi = i; }
      }
      const ix = bi % cols, iy = (bi / cols) | 0;
      const sub = (a, b, d) => { const q = a - 2 * b + d; return q > 1e-6 ? Math.max(-.5, Math.min(.5, (a - d) / (2 * q))) : 0; };
      let dx = ix - RX, dy = iy - ry;
      if (dx || dy) {                                  // précision inférieure au pixel
        if (ix > 0 && ix < cols - 1) dx += sub(cost[bi - 1], best, cost[bi + 1]);
        if (iy > 0 && iy < rows - 1) dy += sub(cost[bi - cols], best, cost[bi + cols]);
      }
      const k = sw / W;
      return { dx: dx * k, dy: dy * k, sure: sum / cost.length - best > 1.6 };
    },
  };
})();

/* ───────── Partie ───────── */
const play = $('#play'), fx = $('#fx'), cx = fx.getContext('2d'), pauseBox = $('#pause');
let G = null, wake = null;
const el = { score: $('#h-score'), time: $('#h-time'), mult: $('#h-mult'), combo: $('#h-combo'), coins: $('#h-coins'), msg: $('#h-msg'), boss: $('#h-boss'), bossName: $('#h-boss-name'), bossHp: $('#h-boss-hp') };
const put = (n, v) => { if (n.textContent !== v) n.textContent = v; };

async function keepAwake(on) {
  try { if (on) wake = await navigator.wakeLock.request('screen'); else if (wake) { wake.release(); wake = null; } } catch {}
}
function resize() {
  const d = Math.min(2, devicePixelRatio || 1);
  fx.width = innerWidth * d; fx.height = innerHeight * d; cx.setTransform(d, 0, 0, d, 0, 0); flow.reset();
}
addEventListener('resize', () => G && resize());

function startGame(o) {
  const total = o.practice ? CFG.practice : o.dur;
  G = {
    o, total, left: total, level: o.practice ? 1 : roomLevel(o.room), score: 0, coins: 0, mult: 1, combo: 0, still: 0,
    items: [], parts: [], foe: null, nextCoin: 0, nextEvent: 12, eventNo: 0, bossDone: false, bossWon: false,
    vx: 0, vy: 0, px: 0, py: 0, moving: false, stroke: 0, blind: 0, tilt: 0, msgT: 0, beat: 0, beatN: 0, lastSec: 99,
    state: 'count', count: 3.99, last: performance.now(), lastFlow: 0, vt: -1,
  };
  acc.shaken = false; acc.flips.length = 0;
  el.msg.textContent = ''; el.boss.hidden = true; el.time.className = '';
  $('#app').hidden = true; play.hidden = false; pauseBox.hidden = true; resize(); keepAwake(true); hud();
  requestAnimationFrame(frame);
}
function quit() { G = null; keepAwake(false); closeCamera(); play.hidden = true; $('#app').hidden = false; }

function pause() {
  if (!G || G.state === 'pause' || G.state === 'end') return;
  G.state = 'pause'; keepAwake(false);
  const err = h('p', { class: 'err', role: 'alert' });
  pauseBox.replaceChildren(h('h1', {}, 'PAUSE'),
    h('p', {}, 'Bouge les meubles, change de prise, puis reprends. Ton multiplicateur repart à x1.'), err,
    btn('REPRENDRE', async () => {
      const g = G; sfx.unlock();
      try { if (!stream || stream.getTracks().some(t => t.readyState !== 'live')) await openCamera(); else await cam.play(); }
      catch { err.textContent = 'La caméra ne redémarre pas. Réessaie.'; return; }
      if (G !== g || g.state !== 'pause') return;
      pauseBox.hidden = true; g.state = 'count'; g.count = 3.99; g.mult = 1; g.combo = 0; g.last = performance.now(); flow.reset(); keepAwake(true);
    }, 'main'),
    btn(S.mute ? 'Remettre le son' : 'Couper le son', e => { S.mute = !S.mute; save(); e.currentTarget.textContent = S.mute ? 'Remettre le son' : 'Couper le son'; }),
    btn('Abandonner la partie', () => { quit(); home(); }));
  pauseBox.hidden = false;
}
$('#h-pause').addEventListener('click', pause);
document.addEventListener('visibilitychange', () => { if (document.hidden) pause(); });

function say(t, s = 1.6) {
  G.msgT = s; el.msg.textContent = t; el.msg.classList.remove('pop'); void el.msg.offsetWidth; el.msg.classList.add('pop');
}
function burst(x, y, n, col) {
  for (let i = 0; i < n; i++) { const a = Math.random() * 6.3, v = 60 + Math.random() * 220; G.parts.push({ x, y, vx: Math.cos(a) * v, vy: Math.sin(a) * v, t: .5, col }); }
}
function gain(n, x, y, label) {
  const pts = n * 10 * G.mult; G.coins += n; G.score += pts;
  G.parts.push({ x, y, vx: 0, vy: -90, t: .8, txt: label || '+' + pts });
}

function frame(now) {
  if (!G) return;
  requestAnimationFrame(frame);
  const g = G, dt = Math.min(.1, (now - g.last) / 1000); g.last = now;
  const W = innerWidth, H = innerHeight;
  if (g.state === 'pause') return;
  if (g.state === 'count') {
    const a = Math.floor(g.count); g.count -= dt; const b = Math.floor(g.count);
    if (b !== a || g.count > 3.9) { if (b > 0) { say(String(b), 1); sfx.count(false); } else if (a > 0) { say('ASPIRE !', 1.2); sfx.count(true); } }
    if (g.count < 1) { g.state = 'run'; flow.reset(); g.lastFlow = now; acc.shaken = false; }
    draw(W, H, now); return;
  }
  sense(g, now, dt, W, H);
  update(g, dt, W, H);
  if (!G || g.state === 'end') return;
  draw(W, H, now); hud();
}

/* Traduit l'image et l'accéléromètre en mouvement de jeu. */
function sense(g, now, dt, W, H) {
  if (now - g.lastFlow >= (cam.currentTime === g.vt ? 150 : 32)) {
    const f = flow.step(W, H), el2 = Math.max(.02, Math.min(.2, (now - g.lastFlow) / 1000)); g.lastFlow = now; g.vt = cam.currentTime;
    if (f) {
      let { dx, dy } = f;
      g.sure = f.sure;
      if (!f.sure) {                                   // sol uni : on se fie à l'accéléromètre
        dx = 0; dy = acc.mag > .9 ? H * .45 * el2 : 0;
        g.blind = dy ? g.blind + el2 : 0;
        if (g.blind > 1.1) { g.blind = 0; strike(g); }
      } else g.blind = 0;
      g.px += dx; g.py += dy;
      const q = Math.min(1, el2 * 9);
      g.vx += (dx / el2 - g.vx) * q; g.vy += (dy / el2 - g.vy) * q;
      if (f.sure) {                                    // un aller = assez de distance avant de changer de sens
        const d = (Math.abs(g.vy) >= Math.abs(g.vx) ? dy : dx) / H;
        if (Math.abs(d) > .002) {
          if (Math.sign(d) !== Math.sign(g.stroke)) { if (Math.abs(g.stroke) > CFG.strokeMin) { strike(g); g.stroke = 0; } else g.stroke *= .5; }
          g.stroke += d;
        }
      }
    }
  }
  g.moving = Math.hypot(g.vx, g.vy) / H > CFG.moveMin;
  if (acc.shaken) {
    acc.shaken = false; g.tilt = 3; g.mult = 1; g.combo = 0; say('TILT !\nNE SECOUE PAS', 2.5); sfx.drop();
  }
}

function strike(g) {
  const f = g.foe; if (!f || f.dead || g.tilt > 0) return;
  f.hp--; f.flash = .12; sfx.hit(); burst(f.x, f.y, 8, f.col);
  if (f.hp > 0) return;
  f.dead = true;
  if (f.boss) {
    g.bossWon = true; g.score += 500 * g.mult; g.score *= 2; g.coins *= 2;
    burst(f.x, f.y, 70, '#ffcf33'); say('BOSS VAINCU !\nTOUT x2', 3); sfx.win();
  } else { burst(f.x, f.y, 40, f.col); gain(20, f.x, f.y); say('MONSTRE ASPIRÉ', 1.6); sfx.giant(); }
}

function update(g, dt, W, H) {
  g.left -= dt; g.tilt = Math.max(0, g.tilt - dt);
  const ax = W / 2, ay = H * .6, R = Math.min(W, H) * .17;

  // Multiplicateur
  if (g.moving && !g.tilt) {
    g.still = 0; g.combo += dt;
    if (g.combo >= CFG.comboStep && g.mult < CFG.maxMult) { g.mult++; g.combo = 0; sfx.up(); say(g.mult === CFG.maxMult ? 'x8 MAXIMUM !' : 'x' + g.mult, 1); }
  } else {
    g.still += dt;
    if (g.still > CFG.comboGrace && g.mult > 1) { g.mult = 1; g.combo = 0; say('COMBO PERDU', 1.2); sfx.drop(); }
  }

  // Le décor suit le sol
  const k = Math.min(1, dt * 18), mx = g.px * k, my = g.py * k; g.px -= mx; g.py -= my;
  for (const it of g.items) { it.x += mx; it.y += my; it.age += dt; }

  // Apparition des pièces, devant ou derrière selon l'axe du mouvement
  g.nextCoin -= dt;
  if (g.moving && g.nextCoin <= 0 && g.items.length < 9) {
    g.nextCoin = CFG.coinEvery * (.7 + Math.random() * .6);
    const side = Math.random() < .5 ? -1 : 1, dist = H * (.2 + Math.random() * .22), off = (Math.random() - .5) * W * .62;
    const vert = Math.abs(g.vy) >= Math.abs(g.vx) * .7;
    g.items.push({ x: vert ? ax + off : ax + side * dist * .8, y: vert ? ay + side * dist : ay + off * .7, age: 0, n: 1, r: R * .36 });
  }

  // Surprises
  const played = g.total - g.left;
  if (played > g.nextEvent && g.left > CFG.bossTime + 16 && !g.foe) {
    g.nextEvent = played + 38;
    if (g.eventNo++ % 2 === 0) { g.items.push({ x: ax + (Math.random() - .5) * W * .4, y: ay - H * .34, age: -6, n: 15, r: R * .85 }); say('PIÈCE GÉANTE !'); sfx.giant(); }
    else { g.foe = { hp: 6, max: 6, t: 15, col: '#b48cff', name: 'MONSTRE DE POUSSIÈRE' }; say('ALLERS-RETOURS !'); sfx.alarm(); }
  }
  if (!g.bossDone && g.left <= CFG.bossTime) {
    const hp = CFG.bossHp + Math.min(8, g.level - 1);
    g.bossDone = true; g.foe = { hp, max: hp, t: 99, boss: true, col: '#ff4058', name: 'BOSS NIV. ' + g.level };
    say('BOSS !\nFROTTE À FOND', 2.4); sfx.alarm();
  }
  if (g.foe) {
    const f = g.foe; f.t -= dt; f.flash = Math.max(0, (f.flash || 0) - dt); f.x = ax + Math.sin(played * 1.7) * W * .16; f.y = H * .4 + Math.sin(played * 3.1) * 10;
    if (f.dead || f.t <= 0) { if (!f.dead) { say('IL S\'EST ENFUI', 1.4); sfx.drop(); } g.foe = null; }
  }

  // Aspiration
  g.items = g.items.filter(it => {
    const dx = ax - it.x, dy = ay - it.y, d = Math.hypot(dx, dy) || 1;
    if (!g.tilt && (g.moving || g.still < .6)) {
      if (d < R * .75 + it.r * .4) {
        gain(it.n, it.x, it.y); burst(it.x, it.y, it.n > 1 ? 40 : 7, '#ffcf33');
        if (it.n > 1) sfx.giant(); else sfx.coin(g.mult); return false;
      }
      if (d < R * 2) { const v = Math.min(d, 420 * dt); it.x += dx / d * v; it.y += dy / d * v; }
    }
    return it.age < 9 && d < H * 1.1;
  });
  g.parts = g.parts.filter(p => { p.t -= dt; p.x += p.vx * dt; p.y += p.vy * dt; if (!p.txt) p.vy += 300 * dt; return p.t > 0; });

  // Rythme sonore
  g.beat -= dt; if (g.beat <= 0 && (g.moving || g.foe)) { g.beat = g.foe && g.foe.boss ? .2 : .5 - g.mult * .03; sfx.beat(g.beatN++); }
  if (g.msgT > 0 && (g.msgT -= dt) <= 0) el.msg.textContent = '';
  const sec = Math.ceil(g.left); if (sec <= 5 && sec > 0 && sec !== g.lastSec) { g.lastSec = sec; sfx.count(false); }
  if (g.left <= 0) finish(g);
}

function finish(g) {
  g.state = 'end';
  const r = { id: uid(), who: g.o.who, room: g.o.room, dur: g.total, score: Math.round(g.score), coins: g.coins, boss: g.bossWon, date: Date.now(), status: 'wait', practice: !!g.o.practice };
  if (!r.practice) { S.games.push(r); save(); }
  if (g.bossWon) sfx.win(); else sfx.lose();
  quit(); result(r);
}

function hud() {
  const g = G, s = Math.max(0, Math.ceil(g.left));
  put(el.score, fmt(g.score)); put(el.time, `${Math.floor(s / 60)}:${String(s % 60).padStart(2, '0')}`);
  el.time.className = s <= CFG.bossTime ? 'low' : '';
  put(el.mult, 'x' + g.mult); put(el.coins, fmt(g.coins));
  const full = g.mult === CFG.maxMult ? 1 : g.combo / CFG.comboStep;
  el.combo.style.transform = `scaleX(${g.moving ? full : full * Math.max(0, 1 - g.still / CFG.comboGrace)})`;
  el.boss.hidden = !g.foe;
  if (g.foe) { put(el.bossName, g.foe.name); el.bossHp.style.transform = `scaleX(${Math.max(0, g.foe.hp / g.foe.max)})`; }
}

function draw(W, H, now) {
  const g = G, t = now / 1000, ax = W / 2, ay = H * .6, R = Math.min(W, H) * .17;
  cx.clearRect(0, 0, W, H);
  // Zone d'aspiration
  const on = g.moving && !g.tilt; cx.lineWidth = 4; cx.strokeStyle = g.tilt ? '#ff4058' : '#3df0b0';
  for (let i = 0; i < 3; i++) {
    const q = on ? 1 - (t * 1.4 + i / 3) % 1 : (i + 1) / 3; cx.globalAlpha = on ? 1 - q * .7 : .45;
    cx.setLineDash([R * .5, R * .2]); cx.lineDashOffset = -t * 60; cx.beginPath(); cx.arc(ax, ay, R * (.25 + q * .9), 0, 7); cx.stroke();
  }
  cx.setLineDash([]); cx.globalAlpha = 1;
  for (const it of g.items) { if (it.age > 7 && Math.floor(t * 8) % 2) continue; drawCoin(cx, it.x, it.y, it.r, t * 3 + it.r); }
  if (g.foe && g.foe.x) drawMonster(cx, g.foe.x, g.foe.y, Math.min(W, H) * (g.foe.boss ? .52 : .34), g.foe.col, g.foe.flash > 0);
  cx.font = '18px "Press Start 2P"'; cx.textAlign = 'center';
  for (const p of g.parts) {
    cx.globalAlpha = Math.min(1, p.t * 3);
    if (p.txt) { cx.lineWidth = 5; cx.strokeStyle = '#000'; cx.strokeText(p.txt, p.x, p.y); cx.fillStyle = '#fff3b8'; cx.fillText(p.txt, p.x, p.y); }
    else { cx.fillStyle = p.col; cx.fillRect(p.x - 4, p.y - 4, 8, 8); }
  }
  cx.globalAlpha = 1;
}

home();
