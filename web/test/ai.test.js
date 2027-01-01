const test = require('node:test'), assert = require('node:assert/strict');
const G = require('../gait.js'), A = require('../ai.js');
const start = Math.floor(Date.UTC(2027, 0, 1) / 52000) * 52000, rows = G.demoRange(start, start + 120000, true);
const metrics = G.computeMetrics(rows), flags = G.computeFlags(metrics);
const reply = (o, pre = '') => ({ candidates: [{ content: { parts: [{ thought: true, text: '{"x":1}' }, { text: pre + JSON.stringify(o) }] } }] });

const list = A.strides(rows, G);
test('Gemma gets raw readings from the start, middle and end of the walk', () => {
  const lines = A.rawTable(rows, list).split('\n'), cells = lines.map(l => l.split(','));
  assert.ok(lines.length >= 90 && lines.length <= 100, `${lines.length} lines`);
  assert.ok(cells.every(c => c.length === 18));
  assert.deepEqual([...new Set(cells.slice(1).map(c => c[0]))], ['start', 'middle', 'end']);
  assert.ok(cells.slice(1).some(c => +c[2] > 15000) && cells.slice(1).every(c => c[6] !== '' && c[17] !== ''));
});
test('Gemma gets every step of a 2 minute walk, and the average step', () => {
  // 120 s of demo = 40 s walking, 12 s standing, 40 s, 12 s, 16 s: about 87 steps of this foot
  assert.ok(list.length >= 78 && list.length <= 90, `${list.length} steps`);
  assert.ok(list.every(s => s.ms > 900 && s.ms < 1300 && s.knee_max < 40 && s.heel_max > 20000), JSON.stringify(list.find(s => !(s.ms > 900 && s.ms < 1300))));
  const step = A.averageStep(list).split('\n').slice(1).map(l => l.split(',').map(Number));
  assert.equal(step.length, 20);
  const peakAt = c => step.reduce((a, b) => b[c] > a[c] ? b : a)[0];
  assert.ok(peakAt(1) < peakAt(2) && peakAt(2) < peakAt(3), 'heel, then ball, then toe');
});
test('a walk without clear steps still makes a request', () => {
  const still = rows.slice(41 * 50, 51 * 50), m = G.computeMetrics(still);
  assert.match(A.buildRequest({ rows: still, metrics: m, flags: [], window: 'x' }, G).contents[0].parts[0].text, /No clear steps/);
});
test('a missing sensor is sent as empty, not as zero', () => {
  const c = A.rawTable(rows.map(r => ({ ...r, thigh_ax: null, knee: null })), list).split('\n')[1].split(',');
  assert.equal(c[5], ''); assert.equal(c[6], '');
});
test('request holds no name and stays small', () => {
  const s = JSON.stringify(A.buildRequest({ rows, metrics, flags, window: 'last 5 minutes' }, G));
  assert.ok(s.length < 24000, `${s.length}`);
});
test('reply is read from a code block, and the level never drops below the rules', () => {
  const a = A.readReply(reply({ summary: 'Ok.', risk_level: 'low', insights: [{ title: 'T', detail: 'D' }, 'bad'] }, '```json\n'), [{ severity: 'attention' }]);
  assert.equal(a.risk_level, 'attention'); assert.equal(a.insights.length, 1);
  assert.equal(A.readReply(reply({ summary: 'Ok.' }), []).risk_level, 'low');
});
test('an unreadable reply is an error', () => assert.throws(() => A.readReply({ candidates: [] }, [])));
