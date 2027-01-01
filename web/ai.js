/* Gemma: turns the walk's numbers and a short stretch of raw readings into plain-language insights.
 * Calls Google's Gemini API straight from the browser. The key is typed in the page and kept in this browser only.
 * Model ids: https://ai.google.dev/gemma/docs/core/gemma_on_gemini_api */
(function (root) {
  'use strict';
  const MODEL = 'gemma-4-26b-a4b-it', RAW_SECONDS = 8, EVERY = 4;   // 50 readings a second, every 4th is sent
  const LEVELS = ['low', 'watch', 'attention'];

  const SYSTEM = `You are the movement coach inside Genu Lead AI, a student-built wearable that SCREENS how one leg walks.
It is not a medical device. Rules:
- Never diagnose, never name a disease or injury as present, no medicine or dosages.
- Look at the raw readings yourself: the shape and timing of each step, how the load moves from heel to ball to toe, how far the knee bends, and how alike the steps are. Compare that with the totals and the patterns already flagged.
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

  /** The last 8 seconds of walking, or the last 8 seconds if there was no walking. */
  function rawTable(rows, Gait) {
    const strikes = Gait.heelStrikes(rows), end = strikes.length ? Math.min(rows.length, strikes.at(-1) + 1) : rows.length;
    const last = rows[end - 1]; if (!last) return '';
    const part = rows.slice(0, end).filter(r => r.t > last.t - RAW_SECONDS * 1000), t0 = part[0].t;
    const n = (v, d) => Number.isFinite(v) ? String(+v.toFixed(d)) : '';
    const imu = (r, s) => ['ax', 'ay', 'az'].map(k => n(r[`${s}_${k}`], 2)).concat(['gx', 'gy', 'gz'].map(k => n(r[`${s}_${k}`], 0)));
    const head = 'ms,heel,ball,toe,knee_deg,' + ['thigh', 'shin'].map(s => ['ax', 'ay', 'az', 'gx', 'gy', 'gz'].map(k => `${s}_${k}`).join()).join();
    return [head, ...part.filter((_, i) => i % EVERY === 0).map(r => [r.t - t0, n(r.heel, 0), n(r.ball, 0), n(r.toe, 0), n(r.knee, 0), ...imu(r, 'thigh'), ...imu(r, 'shank')].join())].join('\n');
  }

  function buildRequest({ rows, metrics, flags, window }, Gait) {
    const text = `Period: ${window}\nTotals: ${JSON.stringify(Gait.metricsForAi(metrics))}\n` +
      `Patterns already flagged by fixed rules: ${JSON.stringify(flags.map(({ code, severity, message }) => ({ code, severity, message })))}\n` +
      `Raw readings, ${RAW_SECONDS} seconds, acceleration in g, rotation in degrees a second:\n${rawTable(rows, Gait)}`;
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
    let r;
    try {
      r = await fetch(`https://generativelanguage.googleapis.com/v1beta/models/${encodeURIComponent(model || MODEL)}:generateContent`, {
        method: 'POST', headers: { 'Content-Type': 'application/json', 'x-goog-api-key': key }, body: JSON.stringify(buildRequest(input, Gait)), signal: AbortSignal.timeout(60000),
      });
    } catch (e) { const err = new Error(e.name === 'TimeoutError' ? 'Gemma took too long to answer.' : 'Gemma could not be reached. This needs internet.'); err.offline = e.name !== 'TimeoutError'; throw err; }
    if (!r.ok) throw new Error(WHY[r.status] || 'Gemma is not available right now. Try again later.');
    return readReply(await r.json(), input.flags);
  }

  const api = { MODEL, rawTable, buildRequest, readReply, ask };
  if (typeof module !== 'undefined' && module.exports) module.exports = api; else root.Gemma = api;
})(typeof self !== 'undefined' ? self : this);
