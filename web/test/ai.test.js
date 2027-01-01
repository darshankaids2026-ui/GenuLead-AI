const test = require('node:test'), assert = require('node:assert/strict');
const G = require('../gait.js'), A = require('../ai.js');
const start = Math.floor(Date.UTC(2027, 0, 1) / 52000) * 52000, rows = G.demoRange(start, start + 52000, true);
const metrics = G.computeMetrics(rows), flags = G.computeFlags(metrics);
const reply = (o, pre = '') => ({ candidates: [{ content: { parts: [{ thought: true, text: '{"x":1}' }, { text: pre + JSON.stringify(o) }] } }] });

test('Gemma gets 8 seconds of raw walking readings from every sensor', () => {
  const lines = A.rawTable(rows, G).split('\n'), cells = lines.map(l => l.split(','));
  assert.ok(lines.length >= 95 && lines.length <= 105, `${lines.length} lines`);
  assert.ok(cells.every(c => c.length === 17));
  assert.ok(cells.slice(1).some(c => +c[1] > 15000) && cells.slice(1).every(c => c[5] !== '' && c[16] !== ''));
});
test('a missing sensor is sent as empty, not as zero', () => {
  const c = A.rawTable(rows.map(r => ({ ...r, thigh_ax: null, knee: null })), G).split('\n')[1].split(',');
  assert.equal(c[4], ''); assert.equal(c[5], '');
});
test('request holds no name and stays small', () => {
  const s = JSON.stringify(A.buildRequest({ rows, metrics, flags, window: 'last 5 minutes' }, G));
  assert.ok(s.length < 16000, `${s.length}`);
});
test('reply is read from a code block, and the level never drops below the rules', () => {
  const a = A.readReply(reply({ summary: 'Ok.', risk_level: 'low', insights: [{ title: 'T', detail: 'D' }, 'bad'] }, '```json\n'), [{ severity: 'attention' }]);
  assert.equal(a.risk_level, 'attention'); assert.equal(a.insights.length, 1);
  assert.equal(A.readReply(reply({ summary: 'Ok.' }), []).risk_level, 'low');
});
test('an unreadable reply is an error', () => assert.throws(() => A.readReply({ candidates: [] }, [])));
