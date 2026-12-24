// Aspi Arcade : serveur de partage des pièces entre les téléphones d'une même maison.
// Aucune dépendance : node:http, node:crypto, node:fs. Données dans DATA_DIR (un dossier par maison).
'use strict';
const http = require('node:http');
const crypto = require('node:crypto');
const fs = require('node:fs');
const path = require('node:path');

const DATA = process.env.DATA_DIR || path.join(__dirname, 'data');
const PORT = Number(process.env.PORT || 8090);
const MAX_JSON = 4 * 1024 * 1024, MAX_MAP = 60 * 1024 * 1024, MAX_MEMBERS = 12, MAX_ROOMS = 60;
const ALPHABET = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789'; // sans 0/O, 1/I

// ---------- stockage ----------
const sha = (s) => crypto.createHash('sha256').update(s).digest('hex');
const houseDir = (id) => path.join(DATA, 'houses', id);
const roomDir = (h, r) => path.join(houseDir(h), 'rooms', r);
function readJSON(f, dflt) { try { return JSON.parse(fs.readFileSync(f, 'utf8')); } catch { return dflt; } }
function writeJSON(f, v) {
  fs.mkdirSync(path.dirname(f), { recursive: true });
  const tmp = f + '.' + process.pid + '.tmp';
  fs.writeFileSync(tmp, JSON.stringify(v)); fs.renameSync(tmp, f);
}
const codes = () => readJSON(path.join(DATA, 'codes.json'), {});      // code d'invitation -> maison
const tokens = () => readJSON(path.join(DATA, 'tokens.json'), {});    // sha256(clé) -> { house, member }
function newCode() {
  const used = codes();
  for (;;) { let c = ''; const b = crypto.randomBytes(6); for (const x of b) c += ALPHABET[x % ALPHABET.length]; if (!used[c]) return c; }
}
const safeId = (s) => typeof s === 'string' && /^[A-Za-z0-9-]{8,64}$/.test(s);
const cleanWho = (s) => String(s || '').toUpperCase().replace(/[^A-Z0-9]/g, '').slice(0, 3) || 'AAA';
const cleanName = (s, n = 40) => String(s || '').replace(/[\u0000-\u001f]/g, '').trim().slice(0, n);

// ---------- fusion de deux plans d'une même pièce (même logique que RoomPlan.merged dans l'appli) ----------
function mergePlans(a, b) {
  if (!a) return b; if (!b) return a;
  const days = new Map();
  const add = (p) => (p.cells || []).forEach((c, k) => { const d = (p.days || [])[k] | 0; if (d > (days.get(c) || 0)) days.set(c, d); });
  add(a); add(b);
  const cells = [...days.keys()].sort((x, y) => x - y);
  const newer = (b.updated || 0) >= (a.updated || 0) ? b : a;
  const min = (x, y) => (x == null ? y : y == null ? x : Math.min(x, y));
  const max = (x, y) => (x == null ? y : y == null ? x : Math.max(x, y));
  return {
    ...newer,
    id: a.id, created: min(a.created, b.created),
    startDir: (a.created || 0) <= (b.created || 0) ? a.startDir : b.startDir,
    sessions: Math.max(a.sessions || 0, b.sessions || 0),
    lastPlayed: max(a.lastPlayed, b.lastPlayed),
    refTime: a.refTime ?? b.refTime,             // le temps de la toute première découverte reste
    bestTime: min(a.bestTime, b.bestTime),
    updated: max(a.updated, b.updated),
    cells, days: cells.map((c) => days.get(c)),
  };
}

// ---------- catalogue d'accessoires par défaut (remplacé par DATA_DIR/catalog.json s'il existe) ----------
const DEFAULT_CATALOG = {
  note: 'Liens partenaires : une commission peut être versée sur les achats. Les noms de marques indiquent seulement la compatibilité.',
  items: [
    { id: 'balai-dyson', group: 'Aspirateur balai', name: 'Support grand modèle · Dyson', about: 'Pour les Dyson V8, V12, V15, V16 et Gen5. Se fixe sur le corps, sans gêner le réservoir.' },
    { id: 'balai-rowenta', group: 'Aspirateur balai', name: 'Support grand modèle · Rowenta', about: 'Pour les Rowenta X-Pert et X-Force Flex. Se sangle sur le réservoir.' },
    { id: 'balai-samsung', group: 'Aspirateur balai', name: 'Support grand modèle · Samsung Jet', about: 'Pour les Samsung Jet et Bespoke Jet.' },
    { id: 'balai-philips', group: 'Aspirateur balai', name: 'Support grand modèle · Philips', about: 'Pour les Philips SpeedPro, PowerPro et séries 7000/8000.' },
    { id: 'balai-autres', group: 'Aspirateur balai', name: 'Support grand modèle · Bosch, Shark, Dreame', about: 'Pour les Bosch Unlimited, Shark et Dreame les plus courants.' },
    { id: 'universel', group: 'Universel', name: 'Support universel', about: 'Sangle réglable et patin souple : pour la plupart des aspirateurs balais, tubes de 28 à 80 mm.' },
    { id: 'compact', group: 'Universel', name: 'Support compact', about: 'Le petit modèle, léger et discret, pour un tube ou un petit aspirateur.' },
    { id: 'traineau', group: 'Aspirateur traîneau', name: 'Support pour tube d’aspirateur traîneau', about: 'Se clipse sur le tube (30 à 38 mm), le téléphone regarde la brosse.' },
  ].map((x) => ({ price: 'Bientôt disponible', url: 'https://github.com/aplaideau/aspi-arcade', code: null, ...x })),
};

// ---------- limites contre les essais de codes ----------
const tries = new Map();
function tooMany(ip) {
  const now = Date.now(), t = (tries.get(ip) || []).filter((x) => now - x < 60_000);
  t.push(now); tries.set(ip, t); return t.length > 10;
}

// ---------- HTTP ----------
function send(res, code, body, type = 'application/json') {
  const data = Buffer.isBuffer(body) ? body : Buffer.from(typeof body === 'string' ? body : JSON.stringify(body));
  res.writeHead(code, { 'Content-Type': type, 'Content-Length': data.length, 'Cache-Control': 'no-store' });
  res.end(data);
}
const fail = (res, code, msg) => send(res, code, { error: msg });
function readBody(req, limit) {
  return new Promise((ok, ko) => {
    const parts = []; let n = 0;
    req.on('data', (c) => { n += c.length; if (n > limit) { ko(Object.assign(new Error('trop gros'), { status: 413 })); req.destroy(); } else parts.push(c); });
    req.on('end', () => ok(Buffer.concat(parts))); req.on('error', ko);
  });
}
async function json(req) {
  const b = await readBody(req, MAX_JSON);
  try { return JSON.parse(b.toString('utf8') || '{}'); } catch { throw Object.assign(new Error('JSON invalide'), { status: 400 }); }
}
function auth(req) {
  const m = /^Bearer ([a-f0-9]{64})$/.exec(req.headers.authorization || '');
  if (!m) return null;
  const t = tokens()[sha(m[1])];
  if (!t) return null;
  const house = readJSON(path.join(houseDir(t.house), 'house.json'), null);
  if (!house || !house.members.some((x) => x.id === t.member)) return null;
  return { houseId: t.house, memberId: t.member, house };
}
function addMember(houseId, house, who, device) {
  const key = crypto.randomBytes(32).toString('hex');
  const member = { id: crypto.randomUUID(), who: cleanWho(who), device: cleanName(device, 30), joined: Date.now() };
  house.members.push(member);
  writeJSON(path.join(houseDir(houseId), 'house.json'), house);
  const all = tokens(); all[sha(key)] = { house: houseId, member: member.id }; writeJSON(path.join(DATA, 'tokens.json'), all);
  return { key, member };
}
const houseView = (id, h) => ({ id, name: h.name, code: h.code, members: h.members.map(({ id, who, device, joined }) => ({ id, who, device, joined })) });
function roomsOf(houseId) {
  const dir = path.join(houseDir(houseId), 'rooms');
  let ids = []; try { ids = fs.readdirSync(dir); } catch {}
  return ids.map((r) => {
    const meta = readJSON(path.join(dir, r, 'meta.json'), null);
    const plan = readJSON(path.join(dir, r, 'plan.json'), null);
    return meta && plan ? { id: r, name: plan.name, updated: meta.updated, planRev: meta.planRev, mapHash: meta.mapHash || null, by: meta.by } : null;
  }).filter(Boolean);
}

async function handle(req, res) {
  const url = new URL(req.url, 'http://x'), p = url.pathname, m = req.method;
  const ip = (req.headers['x-forwarded-for'] || req.socket.remoteAddress || '').split(',')[0].trim();
  if (p === '/v1/health') return send(res, 200, { ok: true, app: 'aspi-arcade' });
  if (m === 'GET' && p === '/v1/catalog') return send(res, 200, readJSON(path.join(DATA, 'catalog.json'), null) || DEFAULT_CATALOG);

  // Créer une maison
  if (m === 'POST' && p === '/v1/houses') {
    if (tooMany(ip)) return fail(res, 429, 'Trop d\'essais, réessaie dans une minute');
    const b = await json(req), id = crypto.randomUUID(), code = newCode();
    const house = { name: cleanName(b.name) || 'Maison', code, created: Date.now(), members: [] };
    fs.mkdirSync(houseDir(id), { recursive: true });
    const c = codes(); c[code] = id; writeJSON(path.join(DATA, 'codes.json'), c);
    const { key, member } = addMember(id, house, b.who, b.device);
    return send(res, 200, { key, member: member.id, house: houseView(id, house) });
  }
  // Rejoindre avec le code
  if (m === 'POST' && p === '/v1/join') {
    if (tooMany(ip)) return fail(res, 429, 'Trop d\'essais, réessaie dans une minute');
    const b = await json(req), code = String(b.code || '').toUpperCase().replace(/[^A-Z0-9]/g, '');
    const id = codes()[code];
    if (!id) return fail(res, 404, 'Code inconnu');
    const house = readJSON(path.join(houseDir(id), 'house.json'), null);
    if (!house) return fail(res, 404, 'Code inconnu');
    if (house.members.length >= MAX_MEMBERS) return fail(res, 409, 'Maison complète');
    const { key, member } = addMember(id, house, b.who, b.device);
    return send(res, 200, { key, member: member.id, house: houseView(id, house) });
  }

  const a = auth(req);
  if (!a) return fail(res, 401, 'Ce téléphone ne fait pas partie d\'une maison');
  const hfile = path.join(houseDir(a.houseId), 'house.json');

  if (m === 'GET' && p === '/v1/house') return send(res, 200, houseView(a.houseId, a.house));
  // Supprimer la maison et toutes ses données (pièces, cartes, scores, téléphones)
  if (m === 'DELETE' && p === '/v1/house') {
    const c = codes(); delete c[a.house.code]; writeJSON(path.join(DATA, 'codes.json'), c);
    const all = tokens(); for (const [k, v] of Object.entries(all)) if (v.house === a.houseId) delete all[k]; writeJSON(path.join(DATA, 'tokens.json'), all);
    fs.rmSync(houseDir(a.houseId), { recursive: true, force: true });
    return send(res, 200, { ok: true });
  }
  // Retirer un téléphone (soi-même ou un autre)
  let r = /^\/v1\/members\/([A-Za-z0-9-]+)$/.exec(p);
  if (m === 'DELETE' && r) {
    a.house.members = a.house.members.filter((x) => x.id !== r[1]); writeJSON(hfile, a.house);
    const all = tokens(); for (const [k, v] of Object.entries(all)) if (v.member === r[1]) delete all[k]; writeJSON(path.join(DATA, 'tokens.json'), all);
    return send(res, 200, houseView(a.houseId, a.house));
  }
  // Nouveau code d'invitation (l'ancien ne marche plus)
  if (m === 'POST' && p === '/v1/house/code') {
    const c = codes(); delete c[a.house.code]; a.house.code = newCode(); c[a.house.code] = a.houseId;
    writeJSON(path.join(DATA, 'codes.json'), c); writeJSON(hfile, a.house);
    return send(res, 200, houseView(a.houseId, a.house));
  }
  const who = (a.house.members.find((x) => x.id === a.memberId) || {}).who;

  if (m === 'GET' && p === '/v1/rooms') return send(res, 200, { rooms: roomsOf(a.houseId) });
  r = /^\/v1\/rooms\/([A-Za-z0-9-]+)(?:\/(plan|map))?$/.exec(p);
  if (r) {
    const [, rid, part] = r;
    if (!safeId(rid)) return fail(res, 400, 'Pièce invalide');
    const dir = roomDir(a.houseId, rid), metaF = path.join(dir, 'meta.json'), planF = path.join(dir, 'plan.json'), mapF = path.join(dir, 'carte.arworldmap');
    const meta = readJSON(metaF, null);
    if (m === 'GET' && part === 'plan') return meta ? send(res, 200, { plan: readJSON(planF, {}), planRev: meta.planRev, mapHash: meta.mapHash || null }) : fail(res, 404, 'Pièce inconnue');
    if (m === 'GET' && part === 'map') {
      if (!meta || !fs.existsSync(mapF)) return fail(res, 404, 'Pas de carte');
      return send(res, 200, fs.readFileSync(mapF), 'application/octet-stream');
    }
    // Envoyer son plan : le serveur le fusionne avec celui des autres et renvoie le résultat
    if (m === 'PUT' && part === 'plan') {
      if (!meta && roomsOf(a.houseId).length >= MAX_ROOMS) return fail(res, 409, 'Trop de pièces');
      const b = await json(req);
      if (!b || b.id !== rid || !Array.isArray(b.cells) || !Array.isArray(b.days) || b.cells.length !== b.days.length) return fail(res, 400, 'Plan invalide');
      b.name = cleanName(b.name) || 'Pièce';
      const merged = mergePlans(readJSON(planF, null), b);
      writeJSON(planF, merged);
      const nm = { ...(meta || {}), updated: Date.now(), planRev: ((meta && meta.planRev) || 0) + 1, by: who };
      writeJSON(metaF, nm);
      return send(res, 200, { plan: merged, planRev: nm.planRev, mapHash: nm.mapHash || null });
    }
    // Envoyer la carte (la dernière envoyée remplace la précédente)
    if (m === 'PUT' && part === 'map') {
      if (!meta) return fail(res, 409, 'Envoie le plan d\'abord');
      const b = await readBody(req, MAX_MAP);
      if (b.length < 100) return fail(res, 400, 'Carte vide');
      fs.mkdirSync(dir, { recursive: true });
      const tmp = mapF + '.tmp'; fs.writeFileSync(tmp, b); fs.renameSync(tmp, mapF);
      const h = crypto.createHash('sha256').update(b).digest('hex');
      writeJSON(metaF, { ...meta, updated: Date.now(), mapHash: h, by: who });
      return send(res, 200, { mapHash: h });
    }
    if (m === 'DELETE' && !part) { fs.rmSync(dir, { recursive: true, force: true }); return send(res, 200, { ok: true }); }
  }
  // Scores de la maison : on ajoute les siens, on reçoit tous ceux des autres
  if (p === '/v1/scores') {
    const f = path.join(houseDir(a.houseId), 'scores.json'), all = readJSON(f, []);
    if (m === 'GET') return send(res, 200, { scores: all });
    if (m === 'POST') {
      const b = await json(req), have = new Set(all.map((x) => x.id));
      for (const s of Array.isArray(b.scores) ? b.scores.slice(0, 500) : []) {
        if (!s || !safeId(s.id) || have.has(s.id) || !Number.isFinite(s.score)) continue;
        all.push({ id: s.id, who: cleanWho(s.who), room: String(s.room || '').slice(0, 64), score: Math.round(s.score), coins: s.coins | 0,
          date: Number(s.date) || 0, duration: Number(s.duration) || 0, boss: !!s.boss });
        have.add(s.id);
      }
      writeJSON(f, all.slice(-5000));
      return send(res, 200, { scores: all });
    }
  }
  // Cagnotte : opérations des joueurs (gains, demandes de récompense, décisions du parent) ; la révision la plus haute l'emporte
  if (p === '/v1/ledger') {
    const f = path.join(houseDir(a.houseId), 'ledger.json'), all = readJSON(f, []);
    if (m === 'GET') return send(res, 200, { entries: all });
    if (m === 'POST') {
      const b = await json(req), at = new Map(all.map((x, i) => [x.id, i]));
      for (const e of Array.isArray(b.entries) ? b.entries.slice(0, 1000) : []) {
        if (!e || !safeId(e.id) || !['earn', 'spend'].includes(e.kind) || !['pending', 'ok', 'refused'].includes(e.status) || !Number.isFinite(e.coins)) continue;
        const clean = { id: e.id, kind: e.kind, who: cleanWho(e.who), coins: Math.max(0, Math.min(100000, Math.round(e.coins))), label: cleanName(e.label, 60),
          date: Number(e.date) || 0, status: e.status, rev: Math.max(1, e.rev | 0) };
        for (const k of ['room', 'score', 'percent', 'duration']) if (e[k] != null) clean[k] = k === 'room' ? String(e[k]).slice(0, 64) : Number(e[k]) || 0;
        if (at.has(e.id)) { const i = at.get(e.id); if (clean.rev > all[i].rev) all[i] = clean; } else { at.set(e.id, all.length); all.push(clean); }
      }
      writeJSON(f, all.slice(-20000));
      return send(res, 200, { entries: all });
    }
  }
  // Réglages du parent (récompenses, validation des parties, empreinte du code parent) : les plus récents l'emportent
  if (p === '/v1/settings') {
    const f = path.join(houseDir(a.houseId), 'settings.json'), cur = readJSON(f, null);
    if (m === 'GET') return send(res, 200, { settings: cur });
    if (m === 'PUT') {
      const b = (await json(req)).settings;
      if (!b || !Array.isArray(b.rewards) || !Number.isFinite(b.updated)) return fail(res, 400, 'Réglages invalides');
      const clean = { rewards: b.rewards.slice(0, 50).filter((r) => r && safeId(r.id)).map((r) => ({ id: r.id, name: cleanName(r.name, 60) || 'Récompense', cost: Math.max(1, Math.min(100000, r.cost | 0)) })),
        validateGames: !!b.validateGames, pinSalt: b.pinSalt ? String(b.pinSalt).slice(0, 64) : null, pinHash: b.pinHash ? String(b.pinHash).slice(0, 128) : null, updated: b.updated };
      const next = !cur || clean.updated > cur.updated ? clean : cur;
      if (next === clean) writeJSON(f, clean);
      return send(res, 200, { settings: next });
    }
  }
  return fail(res, 404, 'Inconnu');
}

const server = http.createServer((req, res) => {
  handle(req, res).catch((e) => { if (!res.headersSent) fail(res, e.status || 500, e.status ? e.message : 'Erreur du serveur'); if (!e.status) console.error(e); });
});
if (require.main === module) {
  fs.mkdirSync(DATA, { recursive: true });
  server.listen(PORT, () => console.log(`Aspi Arcade : serveur sur le port ${PORT}, données dans ${DATA}`));
}
module.exports = { server, mergePlans };
