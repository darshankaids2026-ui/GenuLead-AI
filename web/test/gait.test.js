// Run from the repository root: node --test web/test/*.test.js
const test = require('node:test'), assert = require('node:assert/strict'), G = require('../gait.js');
const start = new Date(2026, 10, 28, 9).getTime(), end = start + 5 * 60000;
const codes = rows => G.computeFlags(G.computeMetrics(rows)).map(f => f.code);

test('normal walk: steps counted, nothing flagged', () => {
  const m = G.computeMetrics(G.demoRange(start, end, false));
  assert.ok(m.steps >= 380 && m.steps <= 460, `steps ${m.steps}`);
  assert.ok(m.kneeRom > 45);
  assert.deepEqual(G.computeFlags(m), []);
  assert.equal(G.overall(m, []), 'good');
});
test('stiff walk: limited bend, stiff landing and impacts flagged', () => {
  const rows = G.demoRange(start, end, true), c = codes(rows);
  for (const k of ['low_knee_rom_walking', 'stiff_landing', 'hard_impacts']) assert.ok(c.includes(k), k);
  const m = G.computeMetrics(rows);
  assert.equal(G.overall(m, G.computeFlags(m)), 'attention');
});
test('one motion sensor: knee checks are skipped', () => {
  const rows = G.demoRange(start, end, true).map(r => ({ ...r, single: true })), c = codes(rows);
  assert.ok(!c.includes('low_knee_rom_walking') && !c.includes('stiff_landing'));
  assert.equal(G.metricsForAi(G.computeMetrics(rows)).knee_rom_walking_deg, null);
});
test('heel sensor that reads high at rest does not count as steps', () => {
  const rows = Array.from({ length: 300 }, (_, i) => ({ t: start + 200 * i, heel: 180 + i % 3, ball: 40, toe: 10, knee: null }));
  assert.equal(G.computeMetrics(rows).steps, 0);
});
test('too few rows gives no flags', () => {
  const m = G.computeMetrics(G.demoRange(start, start + 5000, true));
  assert.deepEqual(G.computeFlags(m), []);
  assert.equal(G.overall(m, []), 'none');
});
test('rows without knee_angle get a tilt estimate that analysis ignores', () => {
  const r = G.fromRow({ recorded_at: '2026-11-28T03:00:00Z', heel_kpa: '92', toe_kpa: null, knee_angle: null, shank_ax: 1, shank_ay: 0, shank_az: 1, single_mpu: true });
  assert.equal(r.heel, 92); assert.equal(r.toe, null);
  assert.ok(Math.abs(r.knee - 45) < 1e-9); assert.equal(r.kneeFromTilt, true);
  const kept = G.fromRow({ recorded_at: '2026-11-28T03:00:00Z', knee_angle: '58.2' });
  assert.equal(kept.knee, 58.2); assert.equal(kept.kneeFromTilt, false);
});
