/* Gemma: turns a walk of at least 2 minutes into plain-language insights. It gets every step, the average step
 * and three stretches of raw readings.
 * Calls Google's Gemini API straight from the browser. The key is typed in the page and kept in this browser only.
 * Model ids: https://ai.google.dev/gemma/docs/core/gemma_on_gemini_api */
(function (root) {
  'use strict';
  const MODEL = 'gemma-4-26b-a4b-it', RAW_SECONDS = 2.5, EVERY = 4, MAX_STRIDES = 150;   // 50 readings a second, every 4th raw one is sent
  const LEVELS = ['low', 'watch', 'attention'];

  const SYSTEM = `You are the movement coach inside Genu Lead AI, a student-built wearable that SCREENS how one leg walks.
It is not a medical device. Rules:
- Never diagnose, never name a disease or injury as present, no medicine or dosages.
- Study the whole walk: the table of every step, the average step, and the raw readings from the start, middle and end. Look at the timing of each step, how the load moves from heel to ball to toe, how far the knee bends, how alike the steps are, and what changes from the start to the end.
- Report only what repeats over many steps. Ignore one odd step. Compare your view with the totals and the patterns already flagged.
- If walking_min is under 1, say that little walking was detected and the result is less reliable.
- Base every point on a number you were given and mention it. Do not invent numbers. If a column is empty, a sensor was missing: say what could not be checked.
- Pressure is a sensor value from 0 to 30000, not kPa or weight.
- If the readings are few or unclear, say so.
- Advice must be low risk: walking pattern, pacing, warm-up, gentle strengthening, balance, footwear.
- Plain, short English for a college student.
Reply with ONLY a JSON object:
{"summary": "2 sentences", "risk_level": "low" | "watch" | "attention",
 "insights": [{"title": "max 6 words", "detail": "1 sentence with the number behind it"}] (2 to 4),
 "recommendations": [{"title": "max 6 words", "detail": "1 or 2 sentences"}] (2 to 4),
 "see_professional": "1 sentence on when to see a physiotherapist or doctor"}`;

  const n = (v, d) => Number.isFinite(v) ? String(+v.toFixed(d)) : '';
  const col = (rows, k) => rows.map(r => r[k]).filter(Number.isFinite);
  const top = a => a.length ? Math.max(...a) : null, low = a => a.length ? Math.min(...a) : null;

  /** Every step of this foot, from one heel strike to the next. */
  function strides(rows, Gait) {
    const at = Gait.heelStrikes(rows), out = [];
    for (let k = 1; k < at.length; k++) {
      const part = rows.slice(at[k - 1], at[k]), ms = rows[at[k]].t - rows[at[k - 1]].t;
      if (ms > Gait.T.walkingGapS * 1000) continue;                       // a pause, not a step
      const knee = col(part, 'knee'), g = part.filter(r => Number.isFinite(r.shank_ax)).map(r => Math.hypot(r.shank_ax, r.shank_ay, r.shank_az));
      out.push({
        part, start_s: (part[0].t - rows[0].t) / 1000, ms, ground_pct: part.filter(r => r.phase !== 0).length / part.length * 100,
        heel_max: top(col(part, 'heel')), ball_max: top(col(part, 'ball')), toe_max: top(col(part, 'toe')),
        knee_min: low(knee), knee_max: top(knee), shin_max_g: top(g), shin_max_dps: top(col(part, 'shank_gy').map(Math.abs)),
      });
    }
    return out.slice(-MAX_STRIDES);
  }
  const COLS = { start_s: 0, ms: 0, ground_pct: 0, heel_max: 0, ball_max: 0, toe_max: 0, knee_min: 0, knee_max: 0, shin_max_g: 1, shin_max_dps: 0 };
  const csv = (list, cols) => [Object.keys(cols).join(), ...list.map(x => Object.entries(cols).map(([k, d]) => n(x[k], d)).join())].join('\n');

  /** Average and spread of each column, for the whole walk and for its first and last third. */
  function spread(list) {
    const third = Math.floor(list.length / 3), avg = a => a.length ? a.reduce((x, y) => x + y, 0) / a.length : null, out = {};
    for (const k of Object.keys(COLS).slice(1)) {
      const v = col(list, k); if (!v.length) continue;
      const m = avg(v), d = k === 'shin_max_g' ? 2 : 0;
      out[k] = { average: +n(m, d), spread: +n(Math.sqrt(avg(v.map(x => (x - m) ** 2))), d), first_third: +n(avg(col(list.slice(0, third), k)), d), last_third: +n(avg(col(list.slice(-third), k)), d) };
    }
    return out;
  }

  /** All steps laid over each other: 20 points from heel strike to the next heel strike. */
  function averageStep(list) {
    const keys = ['heel', 'ball', 'toe', 'knee', 'shank_gy'], out = [];
    for (let i = 0; i < 20; i++) {
      const at = list.map(s => s.part[Math.floor((i + 0.5) / 20 * s.part.length)]), row = { percent: i * 5 };
      for (const k of keys) { const v = col(at, k); row[k] = v.length ? v.reduce((x, y) => x + y, 0) / v.length : null; }
      out.push(row);
    }
    return csv(out, { percent: 0, heel: 0, ball: 0, toe: 0, knee: 0, shank_gy: 0 });
  }

  /** Raw readings from the start, middle and end of the walking. */
  function rawTable(rows, list) {
    const first = rows[0]; if (!first) return '';
    const length = (list.length < 8 ? 2 : 1) * RAW_SECONDS * 1000;
    const a = list[0]?.part[0].t ?? first.t, b = Math.max(a, (list.at(-1)?.part.at(-1).t ?? rows.at(-1).t) - length);
    const imu = (r, s) => ['ax', 'ay', 'az'].map(k => n(r[`${s}_${k}`], 2)).concat(['gx', 'gy', 'gz'].map(k => n(r[`${s}_${k}`], 0)));
    const head = 'part,ms,heel,ball,toe,knee_deg,' + ['thigh', 'shin'].map(s => ['ax', 'ay', 'az', 'gx', 'gy', 'gz'].map(k => `${s}_${k}`).join()).join();
    const out = [head];
    [['start', a], ['middle', (a + b) / 2], ['end', b]].forEach(([name, from]) => rows.filter(r => r.t >= from && r.t < from + length).filter((_, i) => i % EVERY === 0)
      .forEach(r => out.push([name, Math.round(r.t - first.t), n(r.heel, 0), n(r.ball, 0), n(r.toe, 0), n(r.knee, 0), ...imu(r, 'thigh'), ...imu(r, 'shank')].join())));
    return out.join('\n');
  }

  function buildRequest({ rows, metrics, flags, window }, Gait) {
    const list = strides(rows, Gait);
    const text = `Period: ${window}, ${rows.length} readings from every sensor\nTotals: ${JSON.stringify(Gait.metricsForAi(metrics))}\n` +
      `Patterns already flagged by fixed rules: ${JSON.stringify(flags.map(({ code, severity, message }) => ({ code, severity, message })))}\n` +
      (list.length ? `Steps of this foot, ${list.length} in all. Averages: ${JSON.stringify(spread(list))}\nEvery step, one line each:\n${csv(list, COLS)}\n` +
        `The average step, from heel strike (0 percent) to the next heel strike:\n${averageStep(list)}\n` : 'No clear steps were found.\n') +
      `Raw readings, acceleration in g, rotation in degrees a second:\n${rawTable(rows, list)}`;
    return {
      systemInstruction: { parts: [{ text: SYSTEM }] }, contents: [{ role: 'user', parts: [{ text }] }],
      generationConfig: { temperature: 0.3, maxOutputTokens: 2048, thinkingConfig: { thinkingLevel: 'minimal' } },
    };
  }

  const str = (v, max) => typeof v === 'string' ? v.trim().slice(0, max) : '';
  const items = v => (Array.isArray(v) ? v : []).map(x => ({ title: str(x?.title, 80), detail: str(x?.detail, 400) })).filter(x => x.title).slice(0, 4);
  /** Checks the reply. The level never drops below what the fixed rules found. */
  function readReply(data, flags) {
    const text = (data?.candidates?.[0]?.content?.parts || []).filter(p => !p.thought).map(p => p.text || '').join('');
    let a; try { a = JSON.parse(text.slice(text.indexOf('{'), text.lastIndexOf('}') + 1)); } catch { a = null; }
    const summary = str(a?.summary, 800);
    if (!summary) throw new Error('Gemma sent an answer this page could not read. Ask again.');
    const floor = flags.some(f => f.severity === 'attention') ? 2 : flags.length ? 1 : 0;
    return { summary, risk_level: LEVELS[Math.max(floor, LEVELS.indexOf(a.risk_level))], insights: items(a.insights), recommendations: items(a.recommendations), see_professional: str(a.see_professional, 400) };
  }

  const WHY = {
    400: 'Google did not accept the request. Check the Gemma key.', 401: 'Google did not accept the Gemma key.', 403: 'Google did not accept the Gemma key.',
    404: 'Google no longer offers this Gemma model. Change the model in config.js.', 429: 'The Gemma key has reached its limit. Wait a minute, then ask again.',
  };
  async function ask(key, model, input, Gait) {
    const send = () => fetch(`https://generativelanguage.googleapis.com/v1beta/models/${encodeURIComponent(model || MODEL)}:generateContent`, {
        method: 'POST', headers: { 'Content-Type': 'application/json', 'x-goog-api-key': key }, body: JSON.stringify(buildRequest(input, Gait)), signal: AbortSignal.timeout(90000),
      });
    let r;
    try {
      r = await send();
      if (r.status >= 500) { await new Promise(ok => setTimeout(ok, 1500)); r = await send(); }   // busy, so one more try
    } catch (e) { const err = new Error(e.name === 'TimeoutError' ? 'Gemma took too long to answer.' : 'Gemma could not be reached. This needs internet.'); err.offline = e.name !== 'TimeoutError'; throw err; }
    if (!r.ok) throw new Error(WHY[r.status] || 'Gemma is not available right now. Try again later.');
    return readReply(await r.json(), input.flags);
  }

  const api = { MODEL, strides, averageStep, rawTable, buildRequest, readReply, ask };
  if (typeof module !== 'undefined' && module.exports) module.exports = api; else root.Gemma = api;
})(typeof self !== 'undefined' ? self : this);
