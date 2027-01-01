/* Dashboard: demo data or a real device through Supabase (table sensor_readings, the same source as the Android app). */
(() => {
  'use strict';
  const $ = s => document.querySelector(s), $$ = s => [...document.querySelectorAll(s)];
  const esc = s => String(s ?? '').replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
  const DAY = 864e5, MAX_KPA = 300, ONLINE_MS = 15000, cap = s => s[0].toUpperCase() + s.slice(1), num = v => Number.isFinite(v);
  const startOfDay = t => new Date(t).setHours(0, 0, 0, 0), addDays = (t, n) => { const d = new Date(t); d.setDate(d.getDate() + n); return d.getTime(); };
  const fmt = (v, d = 0) => num(v) ? (+v.toFixed(d) || 0).toLocaleString('en-IN', { maximumFractionDigits: d, minimumFractionDigits: d }) : '–';
  const clock = t => new Date(t).toLocaleTimeString('en-IN', { hour: '2-digit', minute: '2-digit', hour12: false });

  /* ---------- settings, kept in this browser only ---------- */
  const store = { get(k) { try { return JSON.parse(localStorage.getItem('genu.' + k)); } catch { return null; } }, set(k, v) { try { localStorage.setItem('genu.' + k, JSON.stringify(v)); } catch { /* private mode */ } } };
  const defaults = window.GENU_CONFIG || {};
  let cfg = { name: '', url: '', key: '', device: '', ...defaults, ...store.get('config') };
  let demo = store.get('demo') !== false || !cfg.key, stiff = false, tab = 'home', run = 0;

  /* ---------- sources: both offer the same five calls ---------- */
  const demoSource = {
    // Demo history always ends at 6:30 in the evening, so the charts are full at any hour.
    now: () => startOfDay(Date.now()) + 18.5 * 36e5,
    rows: async min => { const end = Math.floor(Date.now() / 52000) * 52000; return Gait.demoRange(end - min * 60000, end, stiff); },
    buckets: async (a, b, s) => Gait.demoBuckets(a, Math.min(b, demoSource.now()), s, stiff),
    steps: async days => days.map(d => Gait.demoSteps(d, demoSource.now())),
    advice: async (_, __, flags) => sampleAdvice(flags),
  };
  async function call(path, opt = {}) {
    let r;
    try { r = await fetch(cfg.url.replace(/\/+$/, '') + path, { ...opt, signal: AbortSignal.timeout(opt.wait || 20000), headers: { apikey: cfg.key, 'Content-Type': 'application/json', ...opt.headers } }); }
    catch (e) { throw new Error(e.name === 'TimeoutError' ? 'Supabase took too long to answer. Check the connection and try again.' : 'Could not reach Supabase. Check the internet connection and the project URL.'); }
    const body = await r.json().catch(() => null);
    if (!r.ok) { const e = new Error(r.status === 401 ? 'Supabase refused the key. Check the publishable key.' : body?.error || body?.message || `Supabase answered with error ${r.status}.`); e.status = r.status; throw e; }
    return body;
  }
  const rest = q => call(`/rest/v1/sensor_readings?select=*&device_id=eq.${encodeURIComponent(cfg.device)}&${q}`);
  const rpc = (f, a) => call(`/rest/v1/rpc/${f}`, { method: 'POST', body: JSON.stringify(a) });
  const iso = t => new Date(t).toISOString();
  const liveSource = {
    now: () => Date.now(),
    async rows(min) {
      const from = encodeURIComponent(iso(Date.now() - min * 60000)), out = [];
      while (out.length < 18000) {          // Supabase returns at most 1,000 rows a call
        const page = await rest(`recorded_at=gte.${from}&order=recorded_at.desc,id.desc&limit=1000&offset=${out.length}`);
        out.push(...page); if (page.length < 1000) break;
      }
      return out.reverse().map(Gait.fromRow);
    },
    async buckets(a, b, s) {
      const r = await rpc('readings_buckets', { p_device: cfg.device, p_from: iso(a), p_to: iso(b), p_bucket_seconds: s });
      return r.map(x => ({ t: Date.parse(x.bucket), heel: x.heel, ball: x.ball, toe: x.toe, peak: Math.max(x.heel_peak ?? 0, x.ball_peak ?? 0, x.toe_peak ?? 0), kneeAvg: x.knee_avg, kneeMin: x.knee_min, kneeMax: x.knee_max }));
    },
    async steps(days) {
      const r = await rpc('daily_steps', { p_device: cfg.device, p_from: iso(days[0]), p_to: iso(addDays(days.at(-1), 1)), p_utc_offset_minutes: -new Date().getTimezoneOffset() });
      const by = Object.fromEntries(r.map(x => [x.day, +x.steps]));
      return days.map(d => { const t = new Date(d); return by[`${t.getFullYear()}-${String(t.getMonth() + 1).padStart(2, '0')}-${String(t.getDate()).padStart(2, '0')}`] ?? 0; });
    },
    async advice(windowName, metrics, flags) {
      const body = JSON.stringify({ window: windowName, metrics: Gait.metricsForAi(metrics), flags: flags.map(({ code, severity, message, value }) => ({ code, severity, message, value })) });
      let a;
      try { a = await call('/functions/v1/ai-recommend', { method: 'POST', body, wait: 45000 }); }
      catch (e) {
        if (e.status === 404) throw new Error('The AI function is not set up yet. Deploy ai-recommend in Supabase.');
        if (e.status === 401) throw new Error('The AI function refused the request. Turn off "Verify JWT" for ai-recommend in Supabase.');
        throw e;
      }
      if (!a?.summary) throw new Error('The AI answer came back in a form this page cannot read. Ask again.');
      return a;
    },
  };
  const src = () => demo ? demoSource : liveSource;

  function sampleAdvice(flags) {
    const has = (...c) => flags.some(f => c.includes(f.code)), bad = flags.some(f => f.severity === 'attention'), r = [];
    if (has('low_knee_rom_walking', 'stiff_landing')) r.push(['Gentle knee bends daily', 'Heel slides and sit-to-stands keep the knee moving through its range. Stop if they hurt.']);
    if (has('heel_dominant_load', 'high_peak_pressure', 'hard_impacts')) r.push(['Soften each landing', 'Take slightly shorter steps and let the knee bend a little as the heel lands. Cushioned shoes help.']);
    if (has('side_to_side_wobble')) r.push(['Balance practice', 'Stand on one leg near a wall for 20 to 30 seconds, three times a side.']);
    r.push(['Strengthen the thigh', 'Straight-leg raises, two sets of ten, support the knee. Build up slowly over a few weeks.'], ['Break up long sitting', 'Stand and walk for a few minutes every 30 to 45 minutes.']);
    return {
      sample: true, risk_level: !flags.length ? 'low' : bad ? 'attention' : 'watch',
      summary: flags.length ? `The sensors showed ${flags.length} pattern${flags.length > 1 ? 's' : ''} worth watching. These are screening signals, not a diagnosis.` : 'The readings look steady, with no patterns flagged. Keep up regular, comfortable walking.',
      recommendations: r.slice(0, 4).map(([title, detail]) => ({ title, detail })),
      see_professional: bad ? 'Book a check with a physiotherapist or doctor if these patterns keep showing up, or sooner with pain, swelling, locking or the knee giving way.' : 'See a physiotherapist or doctor if you notice pain, swelling, locking or the knee giving way.',
    };
  }

  /* ---------- charts ---------- */
  const charts = new Map();
  /** lines: [{ pts: [[t, v]], dash, fill }]; a gap longer than maxGap breaks the line. */
  function chart(el, o) { charts.set(el, { ...o, animate: !el.id.startsWith('live') }); paint(el); charts.get(el).animate = false; }
  function paint(el) {
    const o = charts.get(el); if (!o || !el.clientWidth) return;
    const pts = o.lines.flatMap(l => l.pts).filter(q => num(q[1]));
    if (pts.length < 2) { el.innerHTML = `<p class="none">${esc(o.empty)}</p>`; return; }
    const W = el.clientWidth, H = 210, L = 38, R = 10, B = 28, hi = Math.max(o.min, ...pts.map(q => q[1]));
    const step = [5, 10, 20, 50, 100, 200, 500, 1000].find(s => hi / s <= 4.01) || 2000, top = Math.ceil(hi / step) * step;
    const x = t => L + (t - o.from) / (o.to - o.from) * (W - L - R), y = v => 10 + (1 - Math.max(0, v) / top) * (H - B - 10);
    let s = ''; for (let v = 0; v <= top; v += step) s += `<path d="M${L} ${y(v)}H${W}" stroke="#CDBFA6" stroke-dasharray="3 5"/><text x="${L - 9}" y="${y(v) + 4}" text-anchor="end">${v}</text>`;
    s += o.ticks.map(([t, n], i) => `<text x="${x(t)}" y="${H - 6}" text-anchor="${i === 0 ? 'start' : i === o.ticks.length - 1 ? 'end' : 'middle'}">${esc(n)}</text>`).join('');
    for (const l of o.lines) {
      const parts = []; let prev = null;
      for (const [t, v] of l.pts) { if (!num(v)) { prev = null; continue; } if (prev === null || t - prev > o.maxGap) parts.push([]); parts.at(-1).push([x(t).toFixed(1), y(v).toFixed(1)]); prev = t; }
      for (const q of parts) {
        const d = q.map(c => c.join(' ')).join('L');
        if (l.fill && q.length > 1) s += `<path d="M${d}L${q.at(-1)[0]} ${y(0)}L${q[0][0]} ${y(0)}Z" fill="#1D1C1A" opacity=".1"/>`;
        s += q.length > 1 ? `<path d="M${d}" fill="none" stroke="${l.dash ? '#8C7E69' : '#1D1C1A'}" stroke-width="2.4" stroke-linejoin="round"${l.dash ? ' stroke-dasharray="6 5"' : o.animate ? ' class="line" pathLength="1"' : ''}/>` : `<circle cx="${q[0][0]}" cy="${q[0][1]}" r="3" fill="#1D1C1A"/>`;
      }
    }
    el.innerHTML = `<svg width="${W}" height="${H}" role="img" aria-label="${esc(o.label)}">${s}</svg>`;
  }
  const watchSize = new ResizeObserver(es => es.forEach(e => paint(e.target)));
  $$('.chart').forEach(e => watchSize.observe(e));

  /* ---------- live readings ---------- */
  let recent = [], queue = [], lastId = null, lastSeen = 0, timer = 0, poller = 0, frame = 0;

  const zones = ['heel', 'ball', 'toe'];
  $('#homeBars').innerHTML = zones.map(z => `<div class="bar"><div class="row"><span class="soft sm">${cap(z)}</span><span class="v"><span data-t="${z}"></span><small>kPa</small></span></div><div class="track"><b data-w="${z}"></b></div></div>`).join('');
  $('#liveVals').innerHTML = [...zones].reverse().map(z => `<div class="row"><span class="soft sm">${cap(z)}</span><span style="font-size:17px;font-variant-numeric:tabular-nums"><span data-t="${z}"></span><small style="font-size:10px"> kPa</small></span></div>`).join('');
  function show(r) {
    const v = z => r ? r[z] : null;
    $$('[data-t]').forEach(e => { e.textContent = fmt(v(e.dataset.t)); });
    $$('[data-w]').forEach(e => { e.style.width = `${Math.min(100, (v(e.dataset.w) || 0) / MAX_KPA * 100)}%`; });
    $$('#foot [data-z]').forEach(c => c.setAttribute('opacity', Math.min(1, (v(c.dataset.z) || 0) / MAX_KPA * 1.3)));
    $$('[data-knee]').forEach(e => { e.textContent = r && num(r.knee) ? `${Math.round(r.knee)}°` : '–'; });
    $$('[data-knee-note]').forEach(e => { e.textContent = !r ? 'no reading yet' : r.kneeFromTilt ? 'rough estimate from sensor tilt' : r.single ? 'estimate (one motion sensor)' : 'from both motion sensors'; });
    $('#shin').setAttribute('transform', `rotate(${r?.knee || 0} 60 96)`);
    $('#imuNote').textContent = r?.single ? 'Only the shin sensor is working, so the thigh column mirrors the shin.' : 'Acceleration in g, rotation in degrees a second';
    $('#imu').innerHTML = [['ax', 'X', 'g', 2], ['ay', 'Y', 'g', 2], ['az', 'Z', 'g', 2], ['gx', 'X', '°/s', 0], ['gy', 'Y', '°/s', 0], ['gz', 'Z', '°/s', 0]].map(([k, n, u, p]) => `<tr><td>${n}<small>${u}</small></td><td>${fmt(r?.['thigh_' + k], p)}</td><td>${fmt(r?.['shank_' + k], p)}</td></tr>`).join('');
    const sp = recent.slice(-50).filter(q => num(q.knee));
    $('#spark').innerHTML = sp.length > 1 ? `<path d="M${sp.map((q, i) => `${i * 200 / (sp.length - 1)} ${96 - Math.min(90, q.knee)}`).join('L')}" fill="none" stroke="#1D1C1A" stroke-width="2" vector-effect="non-scaling-stroke"/>` : '';
  }
  function minuteCharts() {
    const to = recent.at(-1)?.t ?? Date.now(), o = { from: to - 60000, to, ticks: [[to - 60000, '60 s ago'], [to - 30000, '30 s'], [to, 'Now']], maxGap: 2500, empty: 'The chart fills in as readings arrive.' };
    chart($('#liveKnee'), { ...o, min: 60, label: 'Knee angle over the last minute', lines: [{ pts: recent.map(r => [r.t, r.knee]) }] });
    chart($('#livePress'), { ...o, min: 200, label: 'Highest pressure over the last minute', lines: [{ pts: recent.map(r => [r.t, Math.max(r.heel ?? 0, r.ball ?? 0, r.toe ?? 0)]), fill: true }] });
  }
  function step() {                                  // 5 readings a second, as stored
    let r;
    if (demo) r = Gait.demoReading(Math.floor(Date.now() / 200) * 200, stiff);
    else { if (queue.length > 15) recent.push(...queue.splice(0, queue.length - 5)); r = queue.shift(); setStatus(); }
    if (!r) return;
    recent.push(r); recent = recent.filter(q => q.t > r.t - 60000);
    show(r);
    if (tab === 'live' && frame++ % 3 === 0) minuteCharts();
  }
  async function poll(id) {
    let wait = 1000;
    try {
      const rows = await rest(lastId === null ? 'order=id.desc&limit=300' : `id=gt.${lastId}&order=id.asc&limit=500`);
      if (id !== run) return;
      if (rows.length) {
        if (lastId === null) { rows.reverse(); recent = rows.map(Gait.fromRow); recent = recent.filter(q => q.t > recent.at(-1).t - 60000); show(recent.at(-1)); minuteCharts(); } else queue.push(...rows.map(Gait.fromRow));
        lastId = rows.at(-1).id; lastSeen = Date.parse(rows.at(-1).recorded_at);
      } else if (lastId === null) lastId = 0;
      fail(null, 'live');
    } catch (e) { if (id !== run) return; fail(e, 'live'); wait = 8000; }
    setStatus();
    poller = setTimeout(() => poll(id), document.hidden ? 10000 : wait);
  }
  function setStatus() {
    const online = Date.now() - lastSeen < ONLINE_MS;
    $('#pill').classList.toggle('off', !demo && !online); $$('[data-demo]').forEach(e => { e.hidden = !demo; });
    $('#status').textContent = demo ? 'Demo data' : online ? 'Online' : lastSeen ? `Offline since ${new Date(lastSeen).toLocaleString('en-IN', { day: 'numeric', month: 'short', hour: '2-digit', minute: '2-digit', hour12: false })}` : `No readings from ${cfg.device} yet`;
  }
  const errors = {};
  function fail(e, where) { if (e) errors[where] = e.message; else delete errors[where]; const m = Object.values(errors)[0]; $('#error').hidden = !m; $('#error').textContent = m || ''; }

  /* ---------- home ---------- */
  async function loadHome(id) {
    const today = startOfDay(src().now()), days = Array.from({ length: 7 }, (_, i) => addDays(today, i - 6)), name = d => new Date(d).toLocaleDateString('en-IN', { weekday: 'short' });
    const drawSteps = (s, note) => {
      const top = Math.max(1, ...s.map(v => v || 0));
      $('#stepsNow').innerHTML = `${fmt(s[6])}<small>steps</small>`; $('#stepsNote').textContent = note;
      if (!$('#steps').children.length) $('#steps').innerHTML = days.map((_, i) => `<div style="--i:${i}" class="${i === 6 ? 'today' : ''}"></div>`).join('');
      requestAnimationFrame(() => [...$('#steps').children].forEach((e, i) => { e.style.height = `${(s[i] || 0) / top * 100}%`; e.title = num(s[i]) ? `${fmt(s[i])} steps` : 'No data'; }));
      $('#stepDays').innerHTML = days.map((d, i) => `<span class="${i === 6 ? 'today' : ''}">${esc(name(d))}</span>`).join('');
    };
    drawSteps(new Array(7).fill(null), 'Counting steps…');
    src().steps(days).then(s => { if (id === run) drawSteps(s, 'Estimated from heel strikes on one foot'); })
      .catch(e => { if (id === run) drawSteps(new Array(7).fill(null), e.status === 404 ? 'To count steps, run supabase/app_setup.sql once in Supabase.' : e.message); });
    try {
      const b = await src().buckets(days[0], addDays(today, 1), 3600); if (id !== run) return;
      const pts = days.map(d => { const r = b.filter(x => x.t >= d && x.t < addDays(d, 1) && num(x.kneeMax) && num(x.kneeMin)).map(x => x.kneeMax - x.kneeMin); return [d, r.length ? Gait.percentile(r, .9) : null]; });
      const have = pts.filter(p => num(p[1]));
      $('#rom').textContent = have.length ? `${Math.round(have.at(-1)[1])}°` : '–';
      chart($('#romChart'), { from: days[0], to: days[6], min: 60, maxGap: 1.5 * DAY, label: 'Knee range of motion by day', empty: 'No knee angles are stored for this week.', ticks: days.map(d => [d, name(d)]), lines: [{ pts, fill: true }] });
      fail(null, 'home');
    } catch (e) { if (id === run) fail(e, 'home'); }
  }

  /* ---------- history ---------- */
  let day = null, range = '24h', histRun = 0;
  async function loadHistory(id) {
    const now = src().now(), today = startOfDay(now), mine = ++histRun; if (day === null || day > today) day = today;
    const isToday = day === today, end = isToday ? now : demo ? day + 18.5 * 36e5 : addDays(day, 1);
    $('#dateTitle').textContent = new Date(day).toLocaleDateString('en-IN', { day: 'numeric', month: 'long' });
    $('#week').innerHTML = Array.from({ length: 7 }, (_, i) => addDays(today, i - 6)).map(d => `<button type="button" aria-pressed="${d === day}" data-d="${d}"><span>${new Date(d).toLocaleDateString('en-IN', { weekday: 'short' })}</span>${new Date(d).getDate()}</button>`).join('');
    press('#range', range);
    const [from, to, sec] = range === '1h' ? [end - 36e5, end, 60] : range === '24h' ? [day, addDays(day, 1), 900] : [addDays(day, -6), addDays(day, 1), 7200];
    const ticks = range === '7d' ? Array.from({ length: 7 }, (_, i) => addDays(from, i)).map(d => [d, String(new Date(d).getDate())]) : range === '24h' ? [0, 6, 12, 18, 24].map(h => [from + h * 36e5, `${String(h).padStart(2, '0')}:00`]) : [[from, clock(from)], [(from + to) / 2, clock((from + to) / 2)], [to, clock(to)]];
    $('#histNote').textContent = 'Loading…';
    try {
      const b = await src().buckets(from, to, sec); if (id !== run || mine !== histRun) return;
      const o = { from, to, ticks, maxGap: range === '7d' ? 12 * 36e5 : sec * 2500 }, avg = x => Gait.mean([x.heel, x.ball, x.toe].filter(num));
      const peak = b.length ? Math.max(...b.map(x => x.peak)) : null, knee = b.map(x => x.kneeMax).filter(num);
      $('#histNote').textContent = b.length ? `Highest pressure ${fmt(peak)} kPa. ${knee.length ? `Deepest knee bend ${fmt(Math.max(...knee))}°.` : 'No knee angles stored.'}` : 'No readings in this period. Pick another day.';
      chart($('#pChart'), { ...o, min: 100, label: 'Average and highest foot pressure', empty: 'No pressure readings in this period.', lines: [{ pts: b.map(x => [x.t, x.peak]), dash: true }, { pts: b.map(x => [x.t, avg(x)]), fill: true }] });
      chart($('#kChart'), { ...o, min: 60, label: 'Average and highest knee angle', empty: b.length ? 'The device did not store knee angles in this period.' : 'No knee readings in this period.', lines: [{ pts: b.map(x => [x.t, x.kneeMax]), dash: true }, { pts: b.map(x => [x.t, x.kneeAvg]), fill: true }] });
      fail(null, 'history');
    } catch (e) { if (id === run && mine === histRun) { $('#histNote').textContent = ''; fail(e, 'history'); } }
  }

  /* ---------- insights ---------- */
  let win = '15', result = null, insRun = 0;
  const windowName = () => win === '15' ? 'last 15 minutes' : 'last hour';
  function pillOf(t, c = '') { $('#overall').textContent = t; $('#overall').className = `pill ${c}`; }
  async function loadInsights(id) {
    const mine = ++insRun; press('#window', win); result = null; $('#ask').disabled = true; $('#ask').textContent = 'Get AI advice'; $('#advice').innerHTML = ''; pillOf('Reading…'); $('#count').textContent = ''; $('#sumNote').textContent = ''; $('#stats').innerHTML = ''; $('#flags').innerHTML = ''; $('#kneeSkip').hidden = true;
    $('#askNote').textContent = demo ? 'In demo mode this shows sample advice written for the demo, not an AI answer.' : 'Only the numbers on this page are sent, never raw readings.';
    try {
      const rows = await src().rows(+win); if (id !== run || mine !== insRun) return;
      const m = Gait.computeMetrics(rows), f = Gait.computeFlags(m), o = Gait.overall(m, f); fail(null, 'insights');
      if (o === 'none') {
        pillOf('Not enough data');
        $('#sumNote').textContent = m.samples ? `Only ${m.samples} readings in the ${windowName()}. Walk for a few minutes, then open this page again.` : `No readings in the ${windowName()}. Wear the device and walk for a few minutes.`;
        return;
      }
      result = { m, f }; $('#ask').disabled = false;
      pillOf({ good: 'Looking steady', watch: 'Worth watching', attention: 'Needs attention' }[o], o); $('#count').textContent = f.length;
      $('#sumNote').textContent = `${fmt(m.samples)} readings, ${fmt(m.walkingMin, 1)} min of walking`;
      $('#kneeSkip').hidden = m.kneeReliable;
      $('#stats').innerHTML = [['Steps, estimated', fmt(m.steps), ''], ['Cadence', fmt(m.cadence), 'a min'], ['Knee range', m.kneeReliable ? fmt(m.kneeRom) : '–', '°'], ['Peak pressure', fmt(m.peakKpa), 'kPa'], ['Hard impacts', fmt(m.hardImpacts), ''], ['Heel, ball, toe', m.heelShare === null ? '–' : [m.heelShare, m.ballShare, m.toeShare].map(v => Math.round(v * 100)).join(' / '), '%']].map(([k, v, u]) => `<div><div class="num">${v}<small>${u}</small></div><span class="soft sm">${k}</span></div>`).join('');
      $('#flags').innerHTML = f.length ? f.map(x => `<div class="card flag"><div class="row"><strong>${esc(x.title)}</strong><span class="pill ${x.severity}">${x.severity === 'watch' ? 'Watch' : 'Attention'}</span></div><p>${esc(x.message)}</p>${x.note ? `<p class="soft sm">${esc(x.note)}</p>` : ''}</div>`).join('')
        : '<div class="card empty"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" aria-hidden="true"><circle cx="12" cy="12" r="9"/><path d="m8 12 3 3 5-6"/></svg><strong>No patterns flagged</strong><p class="soft sm" style="margin-top:4px">Pressure and motion stayed within the screening ranges.</p></div>';
    } catch (e) { if (id === run && mine === insRun) { pillOf('Not loaded'); fail(e, 'insights'); } }
  }
  $('#ask').onclick = async () => {
    if (!result) return; const id = run, mine = insRun, b = $('#ask'); b.disabled = true; b.textContent = 'Asking…';
    let html;
    try {
      const a = await src().advice(windowName(), result.m, result.f), risk = { low: 'Low', watch: 'Watch', attention: 'Attention' }[a.risk_level];
      const recs = (Array.isArray(a.recommendations) ? a.recommendations : []).slice(0, 5).map(r => typeof r === 'string' ? { title: r } : r || {});
      html = `<div class="card deep"><div class="row"><h2>${a.sample ? 'Sample advice' : 'What the AI noticed'}</h2><span class="pill ${{ low: 'good', watch: 'watch', attention: 'attention' }[a.risk_level] || ''}">${risk ? `Level: ${risk}` : 'Not rated'}</span></div><p style="margin-top:10px">${esc(a.summary)}</p>${recs.map((r, i) => `<div class="tip"><b>${i + 1}</b><div><strong>${esc(r.title)}</strong><p class="soft sm">${esc(r.detail)}</p></div></div>`).join('')}${a.see_professional ? `<p class="pro">${esc(a.see_professional)}</p>` : ''}${a.sample ? '' : '<p class="soft sm" style="margin-top:14px">AI can be wrong. This is not medical advice.</p>'}</div>`;
    } catch (e) { html = `<p class="alert">${esc(e.message)}</p>`; }
    if (id !== run || mine !== insRun) return;
    $('#advice').innerHTML = html; b.disabled = false; b.textContent = 'Ask again';
  };

  /* ---------- controls and routing ---------- */
  function press(group, v) { $$(`${group} button`).forEach(b => b.setAttribute('aria-pressed', b.dataset.v === v)); }
  const load = { home: loadHome, live: async () => minuteCharts(), history: loadHistory, insights: loadInsights };
  function stop() { run++; clearInterval(timer); clearTimeout(poller); }
  function start() {
    stop(); recent = []; queue = []; lastId = null; lastSeen = 0; for (const k in errors) delete errors[k]; fail(null, '');
    press('#walk', stiff ? 'stiff' : 'normal'); $('#walk').hidden = !demo; $('#setup').textContent = demo ? 'Connect device' : 'Device settings';
    if (demo) { const t = Math.floor(Date.now() / 200) * 200; recent = Gait.demoRange(t - 60000, t, stiff); }
    $('#initial').textContent = (cfg.name || 'G')[0].toUpperCase(); $('#hello').textContent = cfg.name ? `Hi, ${cfg.name}!` : 'Hello!';
    show(recent.at(-1) || null); setStatus();
    timer = setInterval(step, 200); if (!demo) poll(run);
    load[tab](run);
  }
  let open = false;
  function moveSpot() { const a = $(`[data-tab=${tab}]`); $('#spot').style.transform = innerWidth >= 900 ? `translateY(${a.offsetTop}px)` : `translate(${a.offsetLeft}px,${a.offsetTop}px)`; }
  addEventListener('resize', moveSpot);
  function route() {
    const h = location.hash.slice(1), to = h in load ? h : null;
    $('#site').hidden = !!to; $('#app').hidden = !to;
    if (!to) { if (open) { open = false; stop(); window.Showcase?.resume(); } if (h) document.getElementById(h)?.scrollIntoView(); return; }
    tab = to; $$('.view').forEach(v => { const on = v.id === 'v-' + to; v.classList.toggle('on', on); v.classList.toggle('enter', on); }); moveSpot();
    $$('[data-tab]').forEach(a => a.dataset.tab === to ? a.setAttribute('aria-current', 'page') : a.removeAttribute('aria-current'));
    scrollTo({ top: 0, behavior: 'instant' });
    if (!open) { open = true; start(); } else load[tab](run);
  }
  addEventListener('hashchange', route);
  const pick = (sel, fn) => { $(sel).onclick = e => { const b = e.target.closest('button'); if (b) fn(b.dataset.v ?? b.dataset.d); }; };
  pick('#walk', v => { stiff = v === 'stiff'; start(); });
  pick('#range', v => { range = v; loadHistory(run); });
  pick('#week', v => { day = +v; loadHistory(run); });
  $('#today').onclick = () => { day = null; loadHistory(run); };
  pick('#window', v => { win = v; loadInsights(run); });

  const dlg = $('#dlg'), cErr = m => { $('#cErr').hidden = !m; $('#cErr').textContent = m || ''; };
  $('#setup').onclick = () => { $('#cName').value = cfg.name; $('#cUrl').value = cfg.url; $('#cKey').value = cfg.key; $('#cDev').value = cfg.device; cErr(''); $('#useDemo').hidden = demo; dlg.showModal(); };
  $('#cancel').onclick = () => dlg.close();
  $('#useDemo').onclick = () => { demo = true; store.set('demo', true); dlg.close(); start(); };
  /** True for sb_secret_ keys and for old-style keys whose role is service_role. */
  function isSecret(k) { if (/^sb_secret_/.test(k)) return true; try { return JSON.parse(atob(k.split('.')[1].replace(/-/g, '+').replace(/_/g, '/'))).role === 'service_role'; } catch { return false; } }
  $('#cfg').onsubmit = e => {
    e.preventDefault(); const key = $('#cKey').value.trim(), url = $('#cUrl').value.trim();
    if (isSecret(key)) { $('#cKey').value = ''; return cErr('That is a secret key. Use the publishable key, which starts with sb_publishable_.'); }
    if (!/^https:\/\//.test(url)) return cErr('The project URL must start with https://');
    cfg = { name: $('#cName').value.trim(), url, key, device: $('#cDev').value.trim() }; demo = false; store.set('config', cfg); store.set('demo', false); dlg.close(); start();
  };
  route();
})();
