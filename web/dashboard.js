/* Dashboard: demo data, or the ESP32 directly over its own Wi-Fi (firmware/genu_lead_wifi). No internet needed. */
(() => {
  'use strict';
  const $ = s => document.querySelector(s), $$ = s => [...document.querySelectorAll(s)];
  const esc = s => String(s ?? '').replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
  const DAY = 864e5, MIN = 60000, cap = s => s[0].toUpperCase() + s.slice(1), num = v => Number.isFinite(v);
  const startOfDay = t => new Date(t).setHours(0, 0, 0, 0), addDays = (t, n) => { const d = new Date(t); d.setDate(d.getDate() + n); return d.getTime(); };
  const fmt = (v, d = 0) => num(v) ? (+v.toFixed(d) || 0).toLocaleString('en-IN', { maximumFractionDigits: d, minimumFractionDigits: d }) : '–';
  const clock = t => new Date(t).toLocaleTimeString('en-IN', { hour: '2-digit', minute: '2-digit', hour12: false });

  /* ---------- settings, kept in this browser only ---------- */
  const store = { get(k) { try { return JSON.parse(localStorage.getItem('genu.' + k)); } catch { return null; } }, set(k, v) { try { localStorage.setItem('genu.' + k, JSON.stringify(v)); } catch { /* private mode */ } } };
  const defaults = window.GENU_CONFIG || {};
  let cfg = { name: '', device: '', onDevice: false, ai: {}, ...defaults, name: store.get('name') ?? defaults.name ?? '' };
  if (!cfg.onDevice) cfg.device = store.get('device') || cfg.device;
  let demo = store.get('demo') ?? !cfg.onDevice, stiff = false, tab = 'home', run = 0;

  /* ---------- sources: both offer the same calls ---------- */
  const demoSource = {
    // Demo history always ends at 6:30 in the evening, so the charts are full at any hour.
    now: () => startOfDay(Date.now()) + 18.5 * 36e5,
    rows: async min => { const end = Math.floor(Date.now() / 52000) * 52000; return Gait.demoRange(end - min * MIN, end, stiff); },
    buckets: async (a, b, s) => Gait.demoBuckets(a, Math.min(b, demoSource.now()), s, stiff),
    steps: async days => days.map(d => Gait.demoSteps(d, demoSource.now())),
  };
  const deviceSource = {
    now: () => Date.now(),
    rows: async min => { const from = Date.now() - min * MIN; return all.filter(r => r.t >= from); },
    async buckets(from, to, sec) {
      const out = new Map();
      for (const m of minutes) {
        if (m.t < from || m.t >= to) continue;
        const k = from + Math.floor((m.t - from) / (sec * 1000)) * sec * 1000, b = out.get(k) || { t: k, n: 0, heel: 0, ball: 0, toe: 0, peak: 0, kneeSum: 0, kneeN: 0, kneeMin: null, kneeMax: null };
        for (const f of ['n', 'heel', 'ball', 'toe', 'kneeSum', 'kneeN']) b[f] += m[f];
        b.peak = Math.max(b.peak, m.peak);
        if (m.kneeN) { b.kneeMin = Math.min(b.kneeMin ?? 999, m.kneeMin); b.kneeMax = Math.max(b.kneeMax ?? 0, m.kneeMax); }
        out.set(k, b);
      }
      return [...out.values()].map(b => ({ t: b.t, heel: b.heel / b.n, ball: b.ball / b.n, toe: b.toe / b.n, peak: b.peak, kneeAvg: b.kneeN ? b.kneeSum / b.kneeN : null, kneeMin: b.kneeMin, kneeMax: b.kneeMax }));
    },
    // The ESP32 counts one foot, so walking steps are twice that.
    steps: async days => days.map(d => { const end = addDays(d, 1); return 2 * minutes.reduce((s, m) => s + (m.t >= d && m.t < end ? m.steps : 0), 0); }),
  };

  /* ---------- history: one summary a minute, kept in this browser for 8 days ---------- */
  let minutes = (store.get('minutes') || []).filter(m => m.t > Date.now() - 8 * DAY), savedAt = 0;
  function remember(r, newSteps) {
    const t = Math.floor(r.t / MIN) * MIN; let m = minutes.at(-1);
    if (!m || m.t !== t) { m = { t, n: 0, heel: 0, ball: 0, toe: 0, peak: 0, kneeSum: 0, kneeN: 0, kneeMin: 0, kneeMax: 0, steps: 0 }; minutes.push(m); }
    m.n++; m.heel += r.heel; m.ball += r.ball; m.toe += r.toe; m.peak = Math.max(m.peak, r.heel, r.ball, r.toe); m.steps += newSteps;
    if (num(r.knee)) { m.kneeMin = m.kneeN ? Math.min(m.kneeMin, r.knee) : r.knee; m.kneeMax = Math.max(m.kneeMax, r.knee); m.kneeSum += r.knee; m.kneeN++; }
  }
  function saveMinutes() { if (minutes.length && !demo) store.set('minutes', minutes); savedAt = Date.now(); }
  addEventListener('pagehide', saveMinutes);

  /* ---------- advice: Gemma when a key is saved, otherwise built-in tips ---------- */
  const aiKey = () => store.get('gemmaKey') || '';
  async function getAdvice({ rows, m, f }) {
    if (!aiKey()) return tips(f);
    try { return await Gemma.ask(aiKey(), cfg.ai?.model, { rows, metrics: m, flags: f, window: windowName() }, Gait); }
    catch (e) { return { ...tips(f), note: `${e.message}${e.offline && !demo ? netHelp() : ''} These are the built-in tips instead.` }; }
  }
  const NET = [
    'The ESP32 has no internet yet. Press “Internet for Gemma” and choose a Wi-Fi.', 'The ESP32 is still joining the Wi-Fi.', 'The ESP32 has joined the Wi-Fi, so check that the Wi-Fi itself has internet.',
    'The ESP32 cannot find that Wi-Fi. It must be switched on, close by and 2.4 GHz.', 'That Wi-Fi did not accept the password.', 'The ESP32 could not join that Wi-Fi. Try again, or choose another one.',
  ];
  function netHelp() {
    return ` ${NET[device?.net ?? 0]} You can also switch this device to any Wi-Fi with internet now and ask again. Your walk stays on this page while it is open.`;
  }
  const src = () => demo ? demoSource : deviceSource;

  function tips(flags) {
    const has = (...c) => flags.some(f => c.includes(f.code)), bad = flags.some(f => f.severity === 'attention'), r = [];
    if (has('low_knee_rom_walking', 'stiff_landing')) r.push(['Gentle knee bends daily', 'Heel slides and sit-to-stands keep the knee moving through its range. Stop if they hurt.']);
    if (has('heel_dominant_load', 'high_peak_pressure', 'hard_impacts')) r.push(['Soften each landing', 'Take slightly shorter steps and let the knee bend a little as the heel lands. Cushioned shoes help.']);
    if (has('side_to_side_wobble')) r.push(['Balance practice', 'Stand on one leg near a wall for 20 to 30 seconds, three times a side.']);
    r.push(['Strengthen the thigh', 'Straight-leg raises, two sets of ten, support the knee. Build up slowly over a few weeks.'], ['Break up long sitting', 'Stand and walk for a few minutes every 30 to 45 minutes.']);
    return {
      builtIn: true, risk_level: !flags.length ? 'low' : bad ? 'attention' : 'watch',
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
    const W = el.clientWidth, H = 210, L = top_ => top_ >= 1000 ? 54 : 34, R = 10, B = 28, hi = Math.max(o.min, ...pts.map(q => q[1]));
    const step = [20, 50, 100, 5000, 10000].find(s => hi / s <= 4.01) || 20000, top = Math.ceil(hi / step) * step, left = L(top);
    const x = t => left + (t - o.from) / (o.to - o.from) * (W - left - R), y = v => 10 + (1 - Math.max(0, v) / top) * (H - B - 10);
    let s = ''; for (let v = 0; v <= top; v += step) s += `<path d="M${left} ${y(v)}H${W}" stroke="#CDBFA6" stroke-dasharray="3 5"/><text x="${left - 9}" y="${y(v) + 4}" text-anchor="end">${fmt(v)}</text>`;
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
  let all = [], lastRow = 0, boot = null, clockStart = 0, device = null, fails = 0, connected = false, timer = 0, poller = 0, chartAt = 0;
  const lastMinute = () => { const end = all.at(-1)?.t; let i = all.length; while (i > 0 && all[i - 1].t > end - MIN) i--; return all.slice(i); };

  const zones = ['heel', 'ball', 'toe'];
  $('#homeBars').innerHTML = zones.map(z => `<div class="bar"><div class="row"><span class="soft sm">${cap(z)}</span><span class="v"><span data-t="${z}"></span><small data-s="${z}"></small></span></div><div class="track"><b data-w="${z}"></b></div></div>`).join('');
  $('#liveVals').innerHTML = [...zones].reverse().map(z => `<div class="row"><span class="soft sm">${cap(z)}</span><span style="font-size:17px;font-variant-numeric:tabular-nums"><span data-t="${z}"></span><small class="soft" style="font-size:12px;margin-left:5px" data-s="${z}"></small></span></div>`).join('');
  function show(r) {
    const v = z => r ? r[z] : null, max = Gait.T.maxPressure, load = r ? r.heel + r.ball + r.toe : 0;
    $$('[data-s]').forEach(e => { e.textContent = load > 0 ? `${Math.round(v(e.dataset.s) / load * 100)}%` : ''; });
    $$('[data-t]').forEach(e => { e.textContent = fmt(v(e.dataset.t)); });
    $$('[data-w]').forEach(e => { e.style.width = `${Math.min(100, (v(e.dataset.w) || 0) / max * 100)}%`; });
    $$('#foot [data-z]').forEach(c => c.setAttribute('opacity', Math.min(1, (v(c.dataset.z) || 0) / max * 1.5)));
    $$('[data-knee]').forEach(e => { e.textContent = r && num(r.knee) ? `${Math.round(r.knee)}°` : '–'; });
    $$('[data-knee-note]').forEach(e => { e.textContent = !r ? 'no reading yet' : num(r.knee) ? 'from both motion sensors' : 'needs both motion sensors'; });
    $('#shin').setAttribute('transform', `rotate(${r?.knee || 0} 60 96)`);
    $('#imuNote').textContent = `Acceleration in g, rotation in degrees a second${!demo && device ? `. Sensors read ${fmt(device.reads)} times a second` : ''}`;
    $('#imu').innerHTML = [['ax', 'X', 'g', 2], ['ay', 'Y', 'g', 2], ['az', 'Z', 'g', 2], ['gx', 'X', '°/s', 0], ['gy', 'Y', '°/s', 0], ['gz', 'Z', '°/s', 0]].map(([k, n, u, p]) => `<tr><td>${n}<small>${u}</small></td><td>${fmt(r?.['thigh_' + k], p)}</td><td>${fmt(r?.['shank_' + k], p)}</td></tr>`).join('');
    const sp = all.slice(-500).filter((q, i) => i % 5 === 0 && num(q.knee));
    $('#phase_').textContent = r ? Gait.PHASES[r.phase] : 'No reading yet';
    const d = device, st = d?.step;
    $('#stepStats').innerHTML = [[fmt(d?.steps), '', 'Steps on this foot'], [st ? fmt(120000 / st.ms) : '–', 'a min', 'Cadence'], [st ? fmt(st.stance) : '–', '%', 'Time on the ground'], [st ? esc(st.contact) : '–', '', 'Landed first on'], [st?.knee ? `${st.knee[0]}–${st.knee[1]}` : '–', '°', 'Knee, last step'], [st ? fmt(st.swing) : '–', '°/s', 'Fastest shin swing']].map(([v, u, k]) => `<div><div class="num">${v}<small>${v === '–' ? '' : u}</small></div><span class="soft sm">${k}</span></div>`).join('');
    $('#spark').innerHTML = sp.length > 1 ? `<path d="M${sp.map((q, i) => `${i * 200 / (sp.length - 1)} ${96 - Math.min(90, q.knee)}`).join('L')}" fill="none" stroke="#1D1C1A" stroke-width="2" vector-effect="non-scaling-stroke"/>` : '';
  }
  function minuteCharts() {
    const recent = lastMinute().filter((_, i) => i % 2 === 0), to = recent.at(-1)?.t ?? Date.now(), o = { from: to - 60000, to, ticks: [[to - 60000, '60 s ago'], [to - 30000, '30 s'], [to, 'Now']], maxGap: 1000, empty: 'The chart fills in as readings arrive.' };
    chart($('#liveKnee'), { ...o, min: 60, label: 'Knee angle over the last minute', lines: [{ pts: recent.map(r => [r.t, r.knee]) }] });
    chart($('#livePress'), { ...o, min: 20000, label: 'Highest pressure over the last minute', lines: [{ pts: recent.map(r => [r.t, Math.max(r.heel ?? 0, r.ball ?? 0, r.toe ?? 0)]), fill: true }] });
  }
  function refresh() { show(all.at(-1) || null); if (tab === 'live' && Date.now() - chartAt > 500) { chartAt = Date.now(); minuteCharts(); } }
  function demoStep() {
    const from = all.at(-1).t + 20, to = Date.now();
    all.push(...Gait.demoRange(from, to, stiff)); if (all.length > 4000) all.splice(0, 900);
    device = { steps: Math.floor((to - demoStart) / 52000 * 40 / Gait.STRIDE_S), step: { ms: 1100, stance: 62, contact: 'Heel', swing: stiff ? 130 : 260, knee: stiff ? [4, 28] : [4, 64] } };
    refresh();
  }
  let demoStart = Date.now();

  /** An online (https) copy may only talk to the ESP32 if the browser asks the user first. Chrome does; give them time to answer. */
  const online = !cfg.onDevice && location.protocol === 'https:';
  const askDevice = (path, o = {}) => fetch(cfg.device.replace(/\/+$/, '') + path, { ...o, ...(online && { targetAddressSpace: 'local' }), signal: AbortSignal.timeout(online && !connected ? 60000 : 3000) });

  /** Asks the ESP32 for every reading since the last one, about ten times a second. */
  async function poll(id) {
    let wait = 90;
    try {
      const r = await askDevice(`/data?since=${lastRow}`, { cache: 'no-store' });
      if (!r.ok) throw new Error(String(r.status));
      const d = await r.json(); if (id !== run) return;
      const fresh = boot !== d.boot, before = fresh ? d.steps : Math.min(device.steps, d.steps);
      if (fresh) { boot = d.boot; clockStart = Date.now() - d.ms; lastRow = 0; if (all.length) all = []; }   // first contact, or the ESP32 restarted
      device = d; fails = 0;
      const rows = d.rows.filter(x => x[0] > lastRow).map(x => Gait.fromDevice(x, clockStart));
      if (fresh && rec) { rec = null; recNote = 'The ESP32 restarted, so the recording stopped. Start it again.'; }
      if (rec) rec.push(...rows);
      rows.forEach((x, i) => { all.push(x); remember(x, i === rows.length - 1 ? d.steps - before : 0); });
      if (rows.length) lastRow = rows.at(-1).n;
      if (all.length > 46500) all.splice(0, 1500);
      if (Date.now() - savedAt > 15000) saveMinutes();
      if (!connected) { connected = true; fail(null, 'link'); if (tab !== 'live') load[tab](run); }
      fail(problems(d, all.at(-1)), 'sensors'); refresh(); drawRecorder();
    } catch {
      if (id !== run) return;
      wait = 1000;
      if (++fails >= 2) { connected = false; fail(['The ESP32 is not answering. Check that it is switched on and that you are on the Wi-Fi network “genu lead ai”. Trying again…', ...(online ? ['If the browser asks to access devices on your local network, press Allow. If it never asks, open http://192.168.4.1 instead.'] : [])], 'link'); fail(null, 'sensors'); }
    }
    setStatus(); if (!connected) drawRecorder();
    poller = setTimeout(() => poll(id), wait);
  }
  /** Wiring faults the sketch can detect, in words that say what to check. */
  function problems(d, r) {
    const out = [], name = ['Heel', 'Ball', 'Toe'];
    const lost = r ? [['thigh', r.thigh_ax], ['shin', r.shank_ax]].filter(x => x[1] === null).map(x => x[0]) : [], here = [1, 2, 4, 8].filter(b => d.found & b).length;
    if (lost.length === 2) out.push('No motion sensor is responding. Check the 3.3V, GND, SDA (GPIO 21) and SCL (GPIO 22) wires.');
    else if (lost.length && !d.mux && here < 2) out.push(
      `The ${lost[0]} motion sensor is not responding. Only one motion sensor answers. Tilt the shin board alone and watch the Live page to see which one it is.`,
      'If both boards are powered, they probably share one address. Switch off, move only the shin board’s SDA wire to GPIO 18 and its SCL wire to GPIO 19, then switch on. Or keep the wires and join the shin board’s AD0 pin to 3.3V.',
      'If the numbers move under the wrong name, press “Swap thigh and shin” on the Live page.');
    else if (lost.length) out.push(`The ${lost[0]} motion sensor is not responding. Check its wires.`);
    d.rest.forEach((mv, i) => { if (mv > d.restLimit) out.push(`The ${name[i].toLowerCase()} pressure sensor read ${fmt(mv)} mV with no load, so its values are too high. Check its resistor to GND, lift the foot, then set pressure to 0.`); });
    return out.length ? out : null;
  }
  function setStatus() {
    $('#pill').classList.toggle('off', !demo && !connected); $$('[data-demo]').forEach(e => { e.hidden = !demo; }); $('#controls').hidden = demo;
    $('#status').textContent = demo ? 'Demo data' : connected ? 'Online' : 'Not connected';
    $$('[data-cmd]').forEach(b => { b.disabled = !connected; });
  }
  const errors = {};
  function fail(list, where) {
    if (list) errors[where] = list; else delete errors[where];
    const html = Object.values(errors).flat().map(m => `<p>${esc(m)}</p>`).join('');
    if ($('#error').innerHTML !== html) $('#error').innerHTML = html;
    $('#error').hidden = !html;
  }
  $('#controls').onclick = async e => {
    const c = e.target.closest('[data-cmd]')?.dataset.cmd; if (!c) return;
    const say = m => { $('#cmdNote').textContent = m; };
    try {
      const r = await askDevice(`/command?do=${c}`, { method: 'POST' }); if (!r.ok) throw 0;
      say({ t: 'Pressure set to 0. Put the foot down again.', z: 'Knee angle set to 0.', r: 'Step count restarted.', s: 'Thigh and shin swapped. Stand straight and still for 5 seconds.' }[c]);
    } catch { say('The ESP32 did not answer. Try again.'); }
  };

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
    src().steps(days).then(s => { if (id === run) drawSteps(s, demo ? 'Twice the steps counted on one foot' : 'Twice the steps counted on one foot, while this page was open'); })
      .catch(e => { if (id === run) drawSteps(new Array(7).fill(null), e.message); });
    try {
      const b = await src().buckets(days[0], addDays(today, 1), 3600); if (id !== run) return;
      const pts = days.map(d => { const r = b.filter(x => x.t >= d && x.t < addDays(d, 1) && num(x.kneeMax) && num(x.kneeMin)).map(x => x.kneeMax - x.kneeMin); return [d, r.length ? Gait.percentile(r, .9) : null]; });
      const have = pts.filter(p => num(p[1]));
      $('#rom').textContent = have.length ? `${Math.round(have.at(-1)[1])}°` : '–';
      chart($('#romChart'), { from: days[0], to: days[6], min: 60, maxGap: 1.5 * DAY, label: 'Knee range of motion by day', empty: pts.length ? 'The chart starts after a second day of walking.' : 'No knee angles saved this week yet. Keep this page open while you walk.', ticks: days.map(d => [d, name(d)]), lines: [{ pts, fill: true }] });
      } catch (e) { if (id === run) fail([e.message], 'home'); }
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
      $('#histNote').textContent = b.length ? `Highest pressure ${fmt(peak)}. ${knee.length ? `Deepest knee bend ${fmt(Math.max(...knee))}°.` : 'No knee angles, because one motion sensor was missing.'}` : `No readings in this period.${demo ? '' : ' History is saved in this browser while the page is open.'}`;
      chart($('#pChart'), { ...o, min: 20000, label: 'Average and highest foot pressure', empty: 'No pressure readings in this period.', lines: [{ pts: b.map(x => [x.t, x.peak]), dash: true }, { pts: b.map(x => [x.t, avg(x)]), fill: true }] });
      chart($('#kChart'), { ...o, min: 60, label: 'Average and highest knee angle', empty: 'No knee angles in this period.', lines: [{ pts: b.map(x => [x.t, x.kneeMax]), dash: true }, { pts: b.map(x => [x.t, x.kneeAvg]), fill: true }] });
      fail(null, 'history');
    } catch (e) { if (id === run && mine === histRun) { $('#histNote').textContent = ''; fail([e.message], 'history'); } }
  }

  /* ---------- insights ---------- */
  let win = '5', result = null, insRun = 0, rec = null, walk = null, recNote = '';
  const NEED = 6000;                           // 2 minutes at 50 readings a second
  const windowName = () => win === 'walk' ? 'one recorded walk of 2 minutes' : `last ${win} minutes`;
  const enough = rows => demo || rows.length >= NEED;

  /** The 2 minute walk. Time is counted by readings received, so a dropped connection only makes it longer. */
  function drawRecorder() {
    if (rec && rec.length >= NEED) { walk = rec; rec = null; win = 'walk'; recNote = 'Recorded. Ask Gemma below, or record again.'; navigator.vibrate?.(400); if (tab === 'insights') loadInsights(run); }
    const done = rec ? rec.length : 0, left = Math.ceil((NEED - done) / 50);
    $('#recorder').hidden = demo; $('#walkTab').hidden = !walk;
    $('#recTime').textContent = `${Math.floor(left / 60)}:${String(left % 60).padStart(2, '0')}`;
    $('#recBar').style.width = `${done / NEED * 100}%`;
    $('#recGo').textContent = rec ? 'Stop' : walk ? 'Record again' : 'Start walking'; $('#recGo').disabled = !rec && !connected;
    $('#recNote').textContent = rec ? connected ? 'Recording. Walk at your normal pace, and keep this page open with the screen on.' : 'Connection lost. The recording continues when the ESP32 answers again.'
      : recNote || 'Stay within about 10 metres of this device, with the screen on.';
  }
  $('#recGo').onclick = () => { rec = rec ? null : []; recNote = rec ? '' : 'Stopped before 2 minutes, so nothing was kept.'; drawRecorder(); };
  function pillOf(t, c = '') { $('#overall').textContent = t; $('#overall').className = `pill ${c}`; }
  async function loadInsights(id) {
    const mine = ++insRun; drawRecorder(); press('#window', win); result = null; $('#ask').disabled = true; $('#ask').textContent = aiKey() ? 'Ask Gemma' : 'Get tips'; $('#advice').innerHTML = ''; pillOf('Reading…'); $('#count').textContent = ''; $('#sumNote').textContent = ''; $('#stats').innerHTML = ''; $('#flags').innerHTML = ''; $('#kneeSkip').hidden = true;
    $('#askNote').textContent = aiKey() ? `Sends this page’s numbers, every step and short stretches of raw ${demo ? 'demo ' : ''}readings to Google. Your name is not sent.` : 'Built-in tips for now. Add a key to let Gemma AI read your sensor data.'; $('#aiSet').textContent = aiKey() ? 'Gemma settings' : 'Add Gemma key'; $('#netSet').hidden = demo || !cfg.onDevice;
    try {
      const rows = win === 'walk' ? walk : await src().rows(+win); if (id !== run || mine !== insRun) return;
      const m = Gait.computeMetrics(rows), f = Gait.computeFlags(m), o = Gait.overall(m, f); fail(null, 'insights');
      if (o === 'none') {
        pillOf('Not enough data'); if (aiKey()) $('#askNote').textContent = 'Gemma needs at least 2 minutes of readings. Record a walk first.';
        $('#sumNote').textContent = m.samples ? 'Record a 2 minute walk to see results here.' : 'No readings yet. Connect the ESP32, then record a 2 minute walk.';
        return;
      }
      result = { rows, m, f }; $('#ask').disabled = !!aiKey() && !enough(rows);
      if ($('#ask').disabled) $('#askNote').textContent = 'Gemma needs at least 2 minutes of readings for a reliable answer. Record a walk first.';
      pillOf({ good: 'Looking steady', watch: 'Worth watching', attention: 'Needs attention' }[o], o); $('#count').textContent = f.length;
      $('#sumNote').textContent = `${fmt(m.samples)} readings, ${fmt(m.walkingMin, 1)} min of walking${!demo && enough(rows) && m.walkingMin < 1 ? '. Little walking was detected, so these results are less reliable. Check the heel sensor.' : ''}`;
      $('#kneeSkip').hidden = m.kneeKnown;
      $('#stats').innerHTML = [['Steps, estimated', fmt(m.steps), ''], ['Cadence', fmt(m.cadence), 'a min'], ['Knee range', fmt(m.kneeRom), num(m.kneeRom) ? '°' : ''], ['Peak pressure', fmt(m.peak), ''], ['Hard impacts', fmt(m.hardImpacts), ''], ['Heel, ball, toe', m.heelShare === null ? '–' : [m.heelShare, m.ballShare, m.toeShare].map(v => Math.round(v * 100)).join(' / '), '%']].map(([k, v, u]) => `<div><div class="num">${v}<small>${u}</small></div><span class="soft sm">${k}</span></div>`).join('');
      $('#flags').innerHTML = f.length ? f.map(x => `<div class="card flag"><div class="row"><strong>${esc(x.title)}</strong><span class="pill ${x.severity}">${x.severity === 'watch' ? 'Watch' : 'Attention'}</span></div><p>${esc(x.message)}</p>${x.note ? `<p class="soft sm">${esc(x.note)}</p>` : ''}</div>`).join('')
        : '<div class="card empty"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" aria-hidden="true"><circle cx="12" cy="12" r="9"/><path d="m8 12 3 3 5-6"/></svg><strong>No patterns flagged</strong><p class="soft sm" style="margin-top:4px">Pressure and motion stayed within the screening ranges.</p></div>';
    } catch (e) { if (id === run && mine === insRun) { pillOf('Not loaded'); fail([e.message], 'insights'); } }
  }
  $('#ask').onclick = async () => {
    if (!result) return; const id = run, mine = insRun, b = $('#ask'); b.disabled = true; b.textContent = aiKey() ? 'Gemma is reading your walk…' : 'Asking…';
    let html;
    try {
      const a = await getAdvice(result), risk = { low: 'Low', watch: 'Watch', attention: 'Attention' }[a.risk_level];
      const recs = (Array.isArray(a.recommendations) ? a.recommendations : []).slice(0, 5).map(r => typeof r === 'string' ? { title: r } : r || {});
      html = `<div class="card deep"><div class="row"><h2>${a.builtIn ? 'Tips for you' : 'What Gemma noticed'}</h2><span class="pill ${{ low: 'good', watch: 'watch', attention: 'attention' }[a.risk_level] || ''}">${risk ? `Level: ${risk}` : 'Not rated'}</span></div><p style="margin-top:10px">${esc(a.summary)}</p>${(a.insights || []).map(x => `<div class="seen"><strong>${esc(x.title)}</strong><p class="soft sm">${esc(x.detail)}</p></div>`).join('')}${a.insights?.length && recs.length ? '<h3 class="try">Things to try</h3>' : ''}${recs.map((r, i) => `<div class="tip"><b>${i + 1}</b><div><strong>${esc(r.title)}</strong><p class="soft sm">${esc(r.detail)}</p></div></div>`).join('')}${a.see_professional ? `<p class="pro">${esc(a.see_professional)}</p>` : ''}<p class="soft sm" style="margin-top:14px">${a.note ? esc(a.note) + ' ' : ''}${a.builtIn ? '' : 'AI can be wrong. '}This is not medical advice.</p></div>`;
    } catch (e) { html = `<p class="alert">${esc(e.message)}</p>`; }
    if (id !== run || mine !== insRun) return;
    $('#advice').innerHTML = html; b.disabled = false; b.textContent = 'Ask again';
  };

  /* ---------- controls and routing ---------- */
  function press(group, v) { $$(`${group} button`).forEach(b => b.setAttribute('aria-pressed', b.dataset.v === v)); }
  const load = { home: loadHome, live: async () => minuteCharts(), history: loadHistory, insights: loadInsights };
  function stop() { run++; clearInterval(timer); clearTimeout(poller); saveMinutes(); }
  function start() {
    stop(); all = []; rec = walk = null; recNote = ''; if (win === 'walk') win = '5'; lastRow = 0; boot = null; device = null; fails = 0; connected = false; for (const k in errors) delete errors[k]; fail(null, 'link');
    press('#walk', stiff ? 'stiff' : 'normal'); $('#walk').hidden = !demo; $('#setup').textContent = demo ? 'Connect ESP32' : 'Settings';
    if (demo) { const t = Math.floor(Date.now() / 20) * 20; all = Gait.demoRange(t - MIN, t, stiff); demoStart = t - MIN; }
    $('#initial').textContent = (cfg.name || 'G')[0].toUpperCase(); $('#hello').textContent = cfg.name ? `Hi, ${cfg.name}!` : 'Hello!';
    show(all.at(-1) || null); setStatus();
    if (demo) timer = setInterval(demoStep, 100); else poll(run);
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
  $('#setup').onclick = () => { $('#cName').value = cfg.name; $('#cDev').value = cfg.onDevice ? location.origin : cfg.device; $('#cDev').disabled = cfg.onDevice; cErr(''); $('#useDemo').hidden = demo; dlg.showModal(); };
  $('#cancel').onclick = () => dlg.close();
  $('#useDemo').onclick = () => { demo = true; store.set('demo', true); dlg.close(); start(); };
  $('#cfg').onsubmit = e => {
    e.preventDefault();
    let address = $('#cDev').value.trim(); if (address && !/^https?:\/\//.test(address)) address = 'http://' + address;
    saveMinutes(); cfg.name = $('#cName').value.trim(); store.set('name', cfg.name);
    if (!cfg.onDevice) { cfg.device = address; store.set('device', address); }
    demo = false; store.set('demo', false); dlg.close(); start();
  };
  const aiDlg = $('#aiDlg');
  $('#aiSet').onclick = () => { $('#aKey').value = aiKey(); $('#aRemove').hidden = !aiKey(); aiDlg.showModal(); };
  $('#aCancel').onclick = () => aiDlg.close();
  const saveKey = k => { store.set('gemmaKey', k); aiDlg.close(); loadInsights(run); };
  $('#aRemove').onclick = () => saveKey('');
  $('#aiForm').onsubmit = e => { e.preventDefault(); saveKey($('#aKey').value.trim()); };

  /* ---------- internet for Gemma: the ESP32 joins a Wi-Fi chosen here ---------- */
  const netDlg = $('#netDlg'); let netTimer = 0, netShown = '';
  const look = () => askDevice('/command?do=n', { method: 'POST' }).catch(() => {});
  async function readWifi(first) {
    clearTimeout(netTimer); if (!netDlg.open) return;
    try {
      const w = await (await askDevice('/wifi', { cache: 'no-store' })).json(), list = JSON.stringify(w.networks);
      if (device) device.net = w.net;
      $('#nNow').textContent = w.net === 2 ? `The ESP32 has joined “${w.name}”. Gemma can now be used. Devices on that Wi-Fi can also open this page at http://${w.ip}.` : w.net === 1 ? `Joining “${w.name}”…` : w.net ? `“${w.name}”: ${NET[w.net]}` : 'No Wi-Fi chosen yet.';
      if (list !== netShown) { netShown = list; $('#nList').innerHTML = [...new Map(w.networks.map(x => [x[0], x])).values()].map(x => `<button class="pill deep" type="button" data-n="${esc(x[0])}">${esc(x[0])}</button>`).join(''); }
      $('#nLook').textContent = w.scanning ? 'Searching…' : 'Search again';
      if (first && w.net !== 1) look();
    } catch { $('#nNow').textContent = 'Waiting for the ESP32. If this takes long, join the Wi-Fi “genu lead ai” again.'; }
    netTimer = setTimeout(readWifi, 1200);
  }
  $('#netSet').onclick = () => { netShown = ''; $('#nList').innerHTML = ''; $('#nPass').value = ''; $('#nNow').textContent = 'Asking the ESP32…'; netDlg.showModal(); readWifi(true); };
  $('#nList').onclick = e => { const b = e.target.closest('[data-n]'); if (b) { $('#nName').value = b.dataset.n; $('#nPass').focus(); } };
  $('#nLook').onclick = look; $('#nClose').onclick = () => netDlg.close();
  $('#netForm').onsubmit = async e => {
    e.preventDefault(); clearTimeout(netTimer);
    try { const r = await askDevice('/wifi', { method: 'POST', body: `${$('#nName').value.trim()}\n${$('#nPass').value}` }); $('#nNow').textContent = r.ok ? 'Joining…' : 'Check the name and the password. A password has at least 8 characters.'; if (!r.ok) return; $('#nPass').value = ''; }
    catch { $('#nNow').textContent = 'The ESP32 did not answer. Try again.'; return; }
    netTimer = setTimeout(readWifi, 1500);
  };
  route();
})();
