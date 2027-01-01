/* Motion on the project page: icons, hero cards, the walking leg, the live samples and the arriving panels.
   The leg: every frame is drawn from one number: p, the position in a stride (0..1). */
(() => {
  'use strict';
  const $ = s => document.querySelector(s), leg = $('#leg'), trace = $('#trace'), scrub = $('#scrub'), play = $('#play');
  // Icons shared with the dashboard.
  const ICON = {
    home: '<path d="M4 11 12 4l8 7v9h-5v-6H9v6H4z"/>', live: '<circle cx="12" cy="12" r="2"/><path d="M8 8a6 6 0 0 0 0 8M16 8a6 6 0 0 1 0 8M5 5a10 10 0 0 0 0 14M19 5a10 10 0 0 1 0 14"/>',
    cal: '<rect x="4" y="5" width="16" height="16" rx="2"/><path d="M4 10h16M8 2v4M16 2v4M8 14h2M14 14h2M8 17h2"/>', trend: '<path d="m3 17 6-6 4 4 8-9"/><circle cx="9" cy="11" r="1.4"/><circle cx="13" cy="15" r="1.4"/>',
    walk: '<circle cx="13" cy="4" r="1.8"/><path d="m9 21 2.500-6L9 12l1.500-5 4 2 3 2M11.500 15l4 6M10.500 7 7 10v3"/>', body: '<circle cx="12" cy="4" r="1.8"/><path d="M4 9h16M9 9v12M15 9v12M9 15h6"/>', step: '<path d="M4 20h4v-4h4v-4h4V8h4"/>',
    chip: '<rect x="7" y="7" width="10" height="10" rx="2"/><path d="M10 3v4M14 3v4M10 17v4M14 17v4M3 10h4M3 14h4M17 10h4M17 14h4"/>', store: '<ellipse cx="12" cy="6" rx="7" ry="3"/><path d="M5 6v12c0 1.700 3.100 3 7 3s7-1.300 7-3V6M5 12c0 1.700 3.100 3 7 3s7-1.300 7-3"/>', chat: '<path d="M4 5h16v11h-8l-5 4v-4H4zM8 9h8M8 12h5"/>',
  };
  document.querySelectorAll('[data-i]').forEach(e => e.insertAdjacentHTML('beforeend', `<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">${ICON[e.dataset.i]}</svg>`));

  const GROUND = 560, THIGH = 212, SHIN = 196, STANCE_END = 0.62, rad = Math.PI / 180;

  // Foot pitch in degrees through the stride, toe up positive.
  const PITCH = [[0, 16], [0.1, 0], [0.4, 0], [0.54, -32], [0.62, -56], [0.76, -34], [0.9, 4], [1, 16]];
  const pitch = p => { for (let i = 1; i < PITCH.length; i++) if (p <= PITCH[i][0]) { const [a, u] = PITCH[i - 1], [b, v] = PITCH[i], k = (p - a) / (b - a); return u + (v - u) * k * k * (3 - 2 * k); } return 16; };
  const thigh = p => 8 + 20 * Math.cos(2 * Math.PI * (p - 0.94));
  const turn = (x, y, a) => [x * Math.cos(a) + y * Math.sin(a), -x * Math.sin(a) + y * Math.cos(a)];

  function raw(p) {                       // joints relative to the hip
    const knee = Gait.stride(p).knee, a = thigh(p) * rad, b = (thigh(p) - knee) * rad, f = pitch(p) * rad;
    const K = [THIGH * Math.sin(a), THIGH * Math.cos(a)], A = [K[0] + SHIN * Math.sin(b), K[1] + SHIN * Math.cos(b)];
    const low = Math.max(...[[-34, 40], [62, 40], [92, 36]].map(c => A[1] + turn(...c, f)[1]));
    return { knee, a, b, f, K, A, low };
  }
  // Keep the foot on the floor while it carries weight, and carry the hip smoothly through the swing.
  const from = GROUND - raw(STANCE_END).low, to = GROUND - raw(0).low;
  const hipY = p => { if (p <= STANCE_END) return GROUND - raw(p).low; const k = (p - STANCE_END) / (1 - STANCE_END); return from + (to - from) * k * k * (3 - 2 * k); };
  const deg = v => (-v / rad).toFixed(2);

  leg.innerHTML = `
    <path d="M0 ${GROUND + 2}H560" stroke="#1D1C1A" stroke-width="2"/>
    <g id="load" fill="none" stroke="#1D1C1A" stroke-width="3"></g>
    <g id="gThigh"><path d="M-46-30C-50 40-38 130-25 ${THIGH}A25 25 0 0 0 25 ${THIGH}C40 130 56 50 50-30Z" fill="#1D1C1A"/>
      <path d="M-44 78 50 78 47 106-41 106Z" fill="#8C7E69"/><rect x="18" y="66" width="44" height="52" rx="6" fill="#FBF8F2" stroke="#1D1C1A" stroke-width="3"/></g>
    <g id="gShin"><path d="M-25 0C-40 50-36 100-15 ${SHIN}H17C20 120 27 60 25 0A25 25 0 0 0-25 0Z" fill="#3A3733"/>
      <path d="M-35 72 24 72 22 96-32 96Z" fill="#8C7E69"/><rect x="2" y="62" width="36" height="44" rx="6" fill="#FBF8F2" stroke="#1D1C1A" stroke-width="3"/></g>
    <g id="gFoot"><path d="M-18-10C-22 8-36 14-36 28V34H94C98 18 76 12 52 6 34 0 24-4 20-12Z" fill="#1D1C1A"/><path d="M-37 34H95V40H-37Z" fill="#FBF8F2" stroke="#1D1C1A" stroke-width="2"/></g>
    <circle id="gKnee" r="10" fill="#E4D8C3"/>
    <text id="tKnee"></text><text x="14" y="${GROUND + 28}" id="tLoad"></text>`;
  const el = id => document.getElementById(id);

  const PHASES = [[0.06, 'Heel lands'], [0.3, 'Foot flat, knee softens the landing'], [0.48, 'Weight rolls onto the ball'], [0.62, 'Toe pushes off'], [0.86, 'Knee bends and the leg swings through'], [1.01, 'Leg straightens for the next step']];
  const ZONES = [['heel', -26], ['ball', 48], ['toe', 78]];
  let p = 0.72, running = true;

  function draw() {
    const r = raw(p), s = Gait.stride(p), hx = 235, hy = hipY(p), kx = hx + r.K[0], ky = hy + r.K[1], ax = hx + r.A[0], ay = hy + r.A[1];
    el('gThigh').setAttribute('transform', `translate(${hx} ${hy}) rotate(${deg(r.a)})`);
    el('gShin').setAttribute('transform', `translate(${kx} ${ky}) rotate(${deg(r.b)})`);
    el('gFoot').setAttribute('transform', `translate(${ax} ${ay}) rotate(${deg(r.f)})`);
    el('gKnee').setAttribute('transform', `translate(${kx} ${ky})`);
    const t = el('tKnee'); t.textContent = `Knee ${Math.round(r.knee)}°`; t.setAttribute('x', kx + 42); t.setAttribute('y', ky + 6);
    // Pressure shows as rings spreading through the floor under each sensor.
    el('load').innerHTML = ZONES.map(([z, x]) => {
      const v = Math.max(0, s[z] - 20) / 250, c = ax + turn(x, 40, r.f)[0];
      return v < 0.04 ? '' : [1, 2, 3].map(i => { const w = (14 + 15 * i) * Math.min(1.1, v), h = w * 0.42; return `<path d="M${c - w} ${GROUND + 3}A${w} ${h} 0 0 0 ${c + w} ${GROUND + 3}" opacity="${1.1 - i * 0.28}"/>`; }).join('');
    }).join('');
    const top = ZONES.map(([z]) => [s[z], z]).sort((a, b) => b[0] - a[0])[0];
    el('tLoad').textContent = p < STANCE_END && top[0] > 40 ? `${top[1][0].toUpperCase() + top[1].slice(1)} ${Math.round(top[0])} kPa` : 'Foot off the floor';
    $('#phase').textContent = PHASES.find(q => p < q[0])[1];
    scrub.value = Math.round(p * 1000);
    scrub.setAttribute('aria-valuetext', `${$('#phase').textContent}, knee ${Math.round(r.knee)} degrees`);
    const head = el('head'); if (head) { const x = p * trace.clientWidth; head.setAttribute('transform', `translate(${x} 0)`); el('dot').setAttribute('cy', ky_(r.knee)); }
  }
  const H = 118, ky_ = v => 92 - v * 1.15;
  function drawTrace() {
    const W = trace.clientWidth; if (!W) return;
    const line = f => Array.from({ length: 201 }, (_, i) => `${(i / 200 * W).toFixed(1)} ${f(Gait.stride(i / 200)).toFixed(1)}`).join('L');
    const hump = (z, o) => `<path d="M0 96L${line(s => 96 - s[z] * 0.17)}L${W} 96Z" fill="#E4D8C3" opacity="${o}"/>`;
    const at = (x, t) => `<text x="${x * W}" y="114" text-anchor="middle">${t}</text>`;
    trace.innerHTML = hump('heel', .34) + hump('ball', .26) + hump('toe', .34) + `<path d="M${line(s => ky_(s.knee))}" fill="none" stroke="#F6F1E8" stroke-width="3"/>` +
      at(.1, 'Heel') + at(.36, 'Ball') + at(.53, 'Toe') + at(.75, 'Knee bend') + `<g id="head"><path d="M0 0V98" stroke="#F6F1E8" stroke-width="1.5"/><circle id="dot" r="7" fill="#F6F1E8" stroke="#1D1C1A" stroke-width="2"/></g>`;
    draw();
  }
  function setRun(on) { running = on; play.textContent = on ? 'Pause' : 'Play'; if (on) { last = 0; requestAnimationFrame(tick); } }
  let last = 0;
  function tick(now) {
    if (!running || $('#site').hidden) return;
    if (last && visible) { p = (p + Math.min(60, now - last) / 2600) % 1; draw(); }   // slower than real walking, so it can be followed
    last = now; requestAnimationFrame(tick);
  }
  let visible = true;
  const seen = new IntersectionObserver(e => { visible = e.at(-1).isIntersecting; }); seen.observe($('#sense'));
  play.onclick = () => setRun(!running);
  scrub.oninput = () => { setRun(false); p = Math.min(0.999, scrub.value / 1000); draw(); };
  const size = new ResizeObserver(drawTrace); size.observe(trace);
  drawTrace();

  /* ---------- hero cards and live samples: one demo walk drives all of them ---------- */
  const calm = matchMedia('(prefers-reduced-motion: reduce)').matches, zones = ['heel', 'ball', 'toe'], history = [];
  $('#artBars').innerHTML = zones.map(z => `<div class="bar"><div class="row"><span class="soft sm">${z[0].toUpperCase() + z.slice(1)}</span></div><div class="track"><b id="art-${z}"></b></div></div>`).join('');
  const REST = { heel: 210, ball: 165, toe: 95, knee: 58 };
  function sample(s) {
    for (const z of zones) el('art-' + z).style.width = `${Math.min(100, s[z] / 3)}%`;
    el('artKnee').textContent = `${Math.round(s.knee)}°`; el('artShin').setAttribute('transform', `rotate(${(s.knee - 58) * 0.9} 32 24)`);
    el('siteKnee').textContent = `${Math.round(s.knee)}°`;
    document.querySelectorAll('#siteFoot [data-z]').forEach(c => c.setAttribute('opacity', Math.min(1, s[c.dataset.z] / 230)));
    el('siteLine').innerHTML = `<path d="M${history.map((k, i) => `${(i * 400 / 139).toFixed(1)} ${(225 - k * 3.1).toFixed(1)}`).join('L')}" fill="none" stroke="#1D1C1A" stroke-width="3" vector-effect="non-scaling-stroke"/>`;
  }
  for (let i = 0; i < 140; i++) history.push(Gait.stride((i / 34) % 1).knee);
  let beat = 140; sample(REST);
  if (!calm) setInterval(() => {
    if ($('#site').hidden || document.hidden) return;
    const s = Gait.stride((++beat / 34) % 1); history.push(s.knee); history.shift(); sample(s);
  }, 60);

  /* ---------- panels settle into place once, as they arrive ---------- */
  if (!calm) {
    const arrive = new IntersectionObserver(es => es.forEach(e => { if (e.isIntersecting) { e.target.classList.remove('wait'); arrive.unobserve(e.target); } }), { rootMargin: '0px 0px -12% 0px' });
    document.querySelectorAll('.tilt').forEach(e => { if (e.getBoundingClientRect().top > innerHeight * 0.9) { e.classList.add('wait'); arrive.observe(e); } });
  }
  const flow = $('.flow li'), run = new ResizeObserver(() => flow.parentElement.style.setProperty('--run', `${Math.max(40, flow.clientWidth - 66)}px`)); run.observe(flow);
  const links = [...document.querySelectorAll('.top nav a')], here = new IntersectionObserver(es => es.forEach(e => { if (e.isIntersecting) links.forEach(a => a.classList.toggle('here', a.hash === '#' + e.target.id)); }), { rootMargin: '-45% 0px -50% 0px' });
  here.observe($('#top')); here.observe($('#how')); links.forEach(a => here.observe($(a.hash)));

  window.Showcase = { resume() { if (running) { last = 0; requestAnimationFrame(tick); } } };
  setRun(!calm);
})();
