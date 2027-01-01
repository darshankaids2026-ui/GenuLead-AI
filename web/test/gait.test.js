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
test('without both motion sensors there is no knee angle and no knee check', () => {
  const rows = G.demoRange(start, end, true).map(r => ({ ...r, knee: null })), c = codes(rows);
  assert.ok(!c.includes('low_knee_rom_walking') && !c.includes('stiff_landing'));
  assert.equal(G.metricsForAi(G.computeMetrics(rows)).knee_rom_walking_deg, null);
});
test('one landing counts as one hard impact', () => {
  const m = G.computeMetrics(G.demoRange(start, end, true));
  assert.ok(m.hardImpacts > 150 && m.hardImpacts <= m.strikes + 8, `${m.hardImpacts} impacts, ${m.strikes} strikes`);
});
test('a sensor at the top of its range is flagged', () => {
  const rows = G.demoRange(start, end, false).map(r => ({ ...r, heel: r.heel > 15000 ? 30000 : r.heel }));
  assert.ok(codes(rows).includes('high_peak_pressure'));
});
test('heel sensor that reads high at rest does not count as steps', () => {
  const rows = Array.from({ length: 300 }, (_, i) => ({ t: start + 20 * i * 5, heel: 14000 + i % 3 * 100, ball: 3000, toe: 800, knee: null }));
  assert.equal(G.computeMetrics(rows).steps, 0);
});
test('too few rows gives no flags', () => {
  const m = G.computeMetrics(G.demoRange(start, start + 5000, true));
  assert.deepEqual(G.computeFlags(m), []);
  assert.equal(G.overall(m, []), 'none');
});
test('a row from the ESP32 is read in the right order', () => {
  const r = G.fromDevice([7, 1500, 100, 200, 300, 1, 2, 3, 4, 5, 6, null, null, null, null, null, null, null, 2], 1000);
  assert.deepEqual([r.n, r.t, r.heel, r.ball, r.toe, r.thigh_ax, r.thigh_gz, r.shank_ax, r.knee, r.phase], [7, 2500, 100, 200, 300, 1, 6, null, null, 2]);
});
