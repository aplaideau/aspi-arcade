// Tests du serveur : node --test test.js
'use strict';
const test = require('node:test');
const assert = require('node:assert');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');

process.env.DATA_DIR = fs.mkdtempSync(path.join(os.tmpdir(), 'aspi-'));
const { server, mergePlans } = require('./index.js');

let base;
test.before(() => new Promise((ok) => server.listen(0, '127.0.0.1', () => { base = `http://127.0.0.1:${server.address().port}`; ok(); })));
test.after(() => server.close());
const call = async (method, p, key, body, raw) => {
  const r = await fetch(base + p, { method, headers: { ...(key ? { Authorization: 'Bearer ' + key } : {}), ...(body && !raw ? { 'Content-Type': 'application/json' } : {}) },
    body: body ? (raw ? body : JSON.stringify(body)) : undefined });
  const t = r.headers.get('content-type') || '';
  return { status: r.status, body: t.includes('json') ? await r.json() : Buffer.from(await r.arrayBuffer()) };
};
const plan = (id, cells, days, extra = {}) => ({ id, name: 'Salon', created: 100, startDir: 0.5, sessions: 1, cells, days, ...extra });

test('fusion de deux plans : la date la plus récente par case, le premier temps de référence, le meilleur temps', () => {
  const a = plan('R', [1, 2, 3], [10, 1, 12], { refTime: 300, bestTime: 280, updated: 1 });
  const b = plan('R', [2, 3, 4], [11, 9, 11], { refTime: 250, bestTime: 240, updated: 2, name: 'Séjour' });
  const m = mergePlans(a, b);
  assert.deepStrictEqual(m.cells, [1, 2, 3, 4]);
  assert.deepStrictEqual(m.days, [10, 11, 12, 11]);
  assert.strictEqual(m.refTime, 300); assert.strictEqual(m.bestTime, 240); assert.strictEqual(m.name, 'Séjour');
});

test('maison : créer, rejoindre, partager une pièce, des scores, puis tout supprimer', async () => {
  const a = await call('POST', '/v1/houses', null, { name: 'Plaideau', who: 'ant', device: 'iPhone 15' });
  assert.strictEqual(a.status, 200); assert.match(a.body.house.code, /^[A-Z2-9]{6}$/);
  const keyA = a.body.key, code = a.body.house.code;
  assert.strictEqual((await call('GET', '/v1/house', 'f'.repeat(64))).status, 401);
  assert.strictEqual((await call('POST', '/v1/join', null, { code: 'ZZZZZZ', who: 'ach' })).status, 404);
  const b = await call('POST', '/v1/join', null, { code: code.toLowerCase(), who: 'ach', device: 'iPhone XS' });
  assert.strictEqual(b.status, 200); assert.strictEqual(b.body.house.members.length, 2);
  const keyB = b.body.key;

  // Antoine envoie sa pièce, Achille l'enrichit : le serveur fusionne
  const rid = 'A1B2C3D4-0000-1111-2222-333344445555';
  assert.strictEqual((await call('PUT', `/v1/rooms/${rid}/map`, keyA, Buffer.alloc(500, 7), true)).status, 409);
  assert.strictEqual((await call('PUT', `/v1/rooms/${rid}/plan`, keyA, plan(rid, [5, 6], [20, 20], { refTime: 400 }))).status, 200);
  const map = Buffer.alloc(5000, 3);
  const up = await call('PUT', `/v1/rooms/${rid}/map`, keyA, map, true); assert.strictEqual(up.status, 200);
  const list = await call('GET', '/v1/rooms', keyB);
  assert.strictEqual(list.body.rooms.length, 1); assert.strictEqual(list.body.rooms[0].mapHash, up.body.mapHash); assert.strictEqual(list.body.rooms[0].by, 'ANT');
  const got = await call('GET', `/v1/rooms/${rid}/map`, keyB); assert.ok(got.body.equals(map));
  const merged = await call('PUT', `/v1/rooms/${rid}/plan`, keyB, plan(rid, [6, 7], [21, 21], { bestTime: 350 }));
  assert.strictEqual(merged.body.planRev, 2); assert.strictEqual(merged.body.mapHash, up.body.mapHash);
  assert.deepStrictEqual(merged.body.plan.cells, [5, 6, 7]); assert.deepStrictEqual(merged.body.plan.days, [20, 21, 21]);
  assert.strictEqual(merged.body.plan.refTime, 400); assert.strictEqual(merged.body.plan.bestTime, 350);
  const again = await call('GET', `/v1/rooms/${rid}/plan`, keyA); assert.strictEqual(again.body.planRev, 2); assert.deepStrictEqual(again.body.plan.cells, [5, 6, 7]);

  // Scores : sans doublon
  const s = { id: 'S1234567-aaaa', who: 'ant', room: rid, score: 1200, coins: 12, date: 1, duration: 300, boss: true };
  await call('POST', '/v1/scores', keyA, { scores: [s] }); await call('POST', '/v1/scores', keyB, { scores: [s, { ...s, id: 'S7654321-bbbb', who: 'ach', score: 900 }] });
  const sc = await call('GET', '/v1/scores', keyA); assert.strictEqual(sc.body.scores.length, 2);

  // Une autre maison ne voit rien
  const c = await call('POST', '/v1/houses', null, { name: 'Voisins', who: 'xyz' });
  assert.strictEqual((await call('GET', '/v1/rooms', c.body.key)).body.rooms.length, 0);
  assert.strictEqual((await call('GET', `/v1/rooms/${rid}/plan`, c.body.key)).status, 404);

  // Nouveau code : l'ancien ne marche plus
  const nc = await call('POST', '/v1/house/code', keyA); assert.notStrictEqual(nc.body.code, code);
  assert.strictEqual((await call('POST', '/v1/join', null, { code, who: 'zzz' })).status, 404);

  // Retirer le téléphone d'Achille : sa clé ne marche plus
  await call('DELETE', `/v1/members/${b.body.member}`, keyA);
  assert.strictEqual((await call('GET', '/v1/rooms', keyB)).status, 401);

  // Supprimer la maison : plus rien
  assert.strictEqual((await call('DELETE', '/v1/house', keyA)).status, 200);
  assert.strictEqual((await call('GET', '/v1/rooms', keyA)).status, 401);
  assert.ok(!fs.existsSync(path.join(process.env.DATA_DIR, 'houses', a.body.house.id)));
});

test('identifiants de pièce dangereux refusés', async () => {
  const a = await call('POST', '/v1/houses', null, { name: 'T', who: 'ttt' });
  assert.strictEqual((await call('GET', '/v1/rooms/..%2F..%2Fcodes/plan', a.body.key)).status, 404);
  assert.strictEqual((await call('PUT', '/v1/rooms/abc/plan', a.body.key, plan('abc', [], []))).status, 400);
});

test('cagnotte et réglages partagés, catalogue public', async () => {
  const cat = await call('GET', '/v1/catalog'); assert.strictEqual(cat.status, 200); assert.strictEqual(cat.body.items.length, 8); assert.ok(cat.body.items.every((x) => x.url && x.group));
  const a = await call('POST', '/v1/houses', null, { name: 'C', who: 'ant' }), k = a.body.key;
  const e = { id: 'E1234567-x', kind: 'earn', who: 'ant', coins: 40, label: 'Salon', date: 1, status: 'pending', rev: 1, room: 'R', percent: 90 };
  let r = await call('POST', '/v1/ledger', k, { entries: [e] }); assert.strictEqual(r.body.entries.length, 1);
  r = await call('POST', '/v1/ledger', k, { entries: [{ ...e, status: 'ok', rev: 2 }] }); assert.strictEqual(r.body.entries[0].status, 'ok');
  r = await call('POST', '/v1/ledger', k, { entries: [{ ...e, status: 'refused', rev: 1 }] }); assert.strictEqual(r.body.entries[0].status, 'ok');   // plus ancienne : ignorée
  assert.strictEqual(r.body.entries[0].who, 'ANT');
  const s1 = { rewards: [{ id: 'RW123456', name: '30 min', cost: 50 }], validateGames: true, pinSalt: 's', pinHash: 'h', updated: 10 };
  r = await call('PUT', '/v1/settings', k, { settings: s1 }); assert.strictEqual(r.body.settings.updated, 10);
  r = await call('PUT', '/v1/settings', k, { settings: { ...s1, validateGames: false, updated: 5 } }); assert.strictEqual(r.body.settings.validateGames, true);
  r = await call('GET', '/v1/settings', k); assert.strictEqual(r.body.settings.rewards[0].cost, 50);
});
