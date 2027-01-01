/*
 * Gait maths shared by the showcase and the dashboard. No page code here.
 * computeMetrics / computeFlags are ported from app/lib/analysis/gait.dart, so the
 * website and the Android app use the same thresholds. Change both together.
 * Screening patterns only. Nothing here names a condition.
 */
(function (root) {
  'use strict';

  const T = {
    minSamples: 50, minStrikesForGait: 8, strikeMinGapS: 0.25, walkingGapS: 2.5, minHeelSwingKpa: 15,
    heelDominantShare: 0.60, toeDominantShare: 0.40, highPeakKpa: 400, veryHighPeakKpa: 600,
    lowRomDeg: 30, veryLowRomDeg: 20, stiffLoadingDeg: 5, loadingWindowS: 0.4,
    wobbleDps: 30, strongWobbleDps: 45, hardImpactG: 3, hardImpactsWatch: 3, hardImpactsAttention: 10,
  };

  const isNum = v => typeof v === 'number' && Number.isFinite(v);
  const mean = a => a.length ? a.reduce((x, y) => x + y, 0) / a.length : null;
  function percentile(v, p) {
    if (!v.length) return null;
    const s = [...v].sort((a, b) => a - b), i = Math.min(1, Math.max(0, p)) * (s.length - 1);
    const lo = Math.floor(i), hi = Math.ceil(i);
    return s[lo] + (s[hi] - s[lo]) * (i - lo);
  }

  /** One sensor_readings row (snake_case, as stored) -> a reading. */
  function fromRow(r) {
    const n = k => r[k] === null || r[k] === undefined || r[k] === '' ? null : (isNum(+r[k]) ? +r[k] : null);
    const out = {
      t: Date.parse(r.recorded_at), heel: n('heel_kpa'), ball: n('ball_kpa'), toe: n('toe_kpa'),
      knee: n('knee_angle'), single: r.single_mpu === true, kneeFromTilt: false,
    };
    for (const s of ['thigh', 'shank']) for (const a of ['ax', 'ay', 'az', 'gx', 'gy', 'gz']) out[`${s}_${a}`] = n(`${s}_${a}`);
    // The 50 Hz upload leaves knee_angle empty, so show a rough angle from sensor tilt.
    // Same geometry as accelAngle() in the firmware, but without its standing zero.
    if (out.knee === null && out.shank_ax !== null && out.shank_az !== null) {
      const tilt = s => Math.atan2(out[`${s}_az`], out[`${s}_ax`]) * 180 / Math.PI;
      let d = out.single || out.thigh_ax === null || out.thigh_az === null ? tilt('shank') : tilt('thigh') - tilt('shank');
      d = Math.abs(d); if (d > 180) d = 360 - d;
      out.knee = Math.min(d, 140);
      out.kneeFromTilt = true;
    }
    return out;
  }

  /**
   * Heel strikes: rises of the heel signal with hysteresis, measured against the signal's
   * own floor and top so a heel sensor that reads high at rest does not count as steps.
   */
  function heelStrikes(rows) {
    const valid = rows.map(r => r.heel).filter(isNum);
    if (valid.length < 10) return [];
    const floor = percentile(valid, 0.05), swing = percentile(valid, 0.95) - floor;
    if (swing < T.minHeelSwingKpa) return [];
    const high = floor + 0.5 * swing, low = floor + 0.25 * swing, out = [];
    let armed = true, last = null;
    rows.forEach((r, i) => {
      if (!isNum(r.heel)) return;
      if (armed && r.heel >= high) {
        if (last === null || r.t - last >= T.strikeMinGapS * 1000) { out.push(i); last = r.t; }
        armed = false;
      } else if (!armed && r.heel <= low) armed = true;
    });
    return out;
  }

  function computeMetrics(input) {
    const rows = [...input].sort((a, b) => a.t - b.t);
    const m = {
      samples: rows.length, durationMin: 0, walkingMin: 0, strikes: 0, steps: 0, cadence: null,
      heelShare: null, ballShare: null, toeShare: null, peakKpa: null, kneeRom: null,
      loadingFlexion: null, wobbleRms: null, hardImpacts: 0, impactPeakG: null, single: false, kneeReliable: false,
    };
    if (!rows.length) return m;
    const strikes = heelStrikes(rows), walking = new Array(rows.length).fill(false);
    let walkingMs = 0;
    for (let k = 1; k < strikes.length; k++) {
      const a = strikes[k - 1], b = strikes[k], gap = rows[b].t - rows[a].t;
      if (gap <= T.walkingGapS * 1000) { walkingMs += gap; walking.fill(true, a, b + 1); }
    }
    const walk = rows.filter((_, i) => walking[i]), basis = walk.length >= T.minSamples ? walk : rows;
    const h = mean(basis.map(r => r.heel ?? 0)), b = mean(basis.map(r => r.ball ?? 0)), t = mean(basis.map(r => r.toe ?? 0));
    const tot = h + b + t, hasPressure = rows.some(r => isNum(r.heel) || isNum(r.ball) || isNum(r.toe));

    m.durationMin = (rows.at(-1).t - rows[0].t) / 60000;
    m.walkingMin = walkingMs / 60000;
    m.strikes = strikes.length;
    m.steps = strikes.length * 2;              // the insole is on one foot only
    if (walkingMs > 0) m.cadence = m.steps / (walkingMs / 60000);
    if (hasPressure) {
      if (tot > 0) { m.heelShare = h / tot; m.ballShare = b / tot; m.toeShare = t / tot; }
      m.peakKpa = percentile(rows.map(r => Math.max(0, r.heel ?? 0, r.ball ?? 0, r.toe ?? 0)), 0.99);
    }
    m.single = rows.some(r => r.single);
    // One sensor, or an angle guessed from tilt, makes normal walks look stiff in our
    // simulations. Those angles are shown live but never used for the knee checks.
    const knee = r => r.kneeFromTilt ? null : r.knee;
    m.kneeReliable = !m.single && rows.some(r => isNum(knee(r)));

    const kw = walk.map(knee).filter(isNum);
    if (kw.length >= T.minSamples / 2) m.kneeRom = percentile(kw, 0.95) - percentile(kw, 0.05);
    if (strikes.length >= T.minStrikesForGait) {
      const per = [];
      for (const s of strikes) {
        const t0 = rows[s].t; let before = null, after = null;
        for (let i = s; i >= 0 && t0 - rows[i].t <= 300; i--) { const k = knee(rows[i]); if (isNum(k) && (before === null || k < before)) before = k; }
        for (let i = s; i < rows.length && rows[i].t - t0 <= T.loadingWindowS * 1000; i++) { const k = knee(rows[i]); if (isNum(k) && (after === null || k > after)) after = k; }
        if (before !== null && after !== null) per.push(after - before);
      }
      m.loadingFlexion = percentile(per, 0.75);
    }
    const off = walk.flatMap(r => [r.shank_gx, r.shank_gz]).filter(isNum);
    if (off.length) m.wobbleRms = Math.sqrt(mean(off.map(v => v * v)));
    const g = rows.filter(r => isNum(r.shank_ax) && isNum(r.shank_ay) && isNum(r.shank_az)).map(r => Math.hypot(r.shank_ax, r.shank_ay, r.shank_az));
    m.hardImpacts = g.filter(v => v >= T.hardImpactG).length;
    if (g.length) m.impactPeakG = g.reduce((x, y) => Math.max(x, y));
    return m;
  }

  function computeFlags(m) {
    if (m.samples < T.minSamples) return [];
    const out = [], pct = v => `${Math.round(v * 100)}%`, walked = m.strikes >= T.minStrikesForGait;
    const add = (code, title, severity, value, message, note) => out.push({ code, title, severity, value: Math.round(value * 100) / 100, message, note });
    if (m.heelShare > T.heelDominantShare) add('heel_dominant_load', 'Heel-heavy loading', 'watch', m.heelShare,
      `About ${pct(m.heelShare)} of foot pressure was on the heel. A more even roll from heel to toe spreads the load.`,
      'The prototype heel sensor reads high even with no load, so treat this one with care.');
    if (m.toeShare > T.toeDominantShare) add('toe_dominant_load', 'Toe-heavy loading', 'watch', m.toeShare,
      `About ${pct(m.toeShare)} of foot pressure was on the toes, more than usual for relaxed walking.`);
    if (m.peakKpa > T.highPeakKpa) add('high_peak_pressure', 'High peak pressure', m.peakKpa > T.veryHighPeakKpa ? 'attention' : 'watch', m.peakKpa,
      `Peak pressure reached ${Math.round(m.peakKpa)} kPa. Cushioned footwear and softer landings can lower peaks.`);
    if (m.kneeReliable && walked && m.kneeRom !== null && m.kneeRom < T.lowRomDeg) add('low_knee_rom_walking', 'Limited knee bend while walking', m.kneeRom < T.veryLowRomDeg ? 'attention' : 'watch', m.kneeRom,
      `The knee moved through about ${Math.round(m.kneeRom)}° while walking. Relaxed walking usually bends it around 60°.`);
    if (m.kneeReliable && walked && m.loadingFlexion !== null && m.loadingFlexion < T.stiffLoadingDeg) add('stiff_landing', 'Stiff landing', 'watch', m.loadingFlexion,
      `After heel strike the knee bent only about ${Math.round(m.loadingFlexion)}°. A small bend (10–20°) helps absorb each step.`);
    if (m.wobbleRms !== null && m.wobbleRms >= T.wobbleDps) add('side_to_side_wobble', 'Side-to-side wobble', m.wobbleRms >= T.strongWobbleDps ? 'attention' : 'watch', m.wobbleRms,
      `The lower leg rotated sideways at ${Math.round(m.wobbleRms)}°/s (RMS) while walking. Balance and hip-strength work can steady it.`);
    if (m.hardImpacts >= T.hardImpactsWatch) add('hard_impacts', 'Hard impacts', m.hardImpacts >= T.hardImpactsAttention ? 'attention' : 'watch', m.hardImpacts,
      `${m.hardImpacts} jolts above ${T.hardImpactG} g were recorded at the shin. Softer, shorter steps reduce them.`);
    return out;
  }

  function overall(m, flags) {
    if (m.samples < T.minSamples) return 'none';
    if (flags.length >= 3 || flags.some(f => f.severity === 'attention')) return 'attention';
    return flags.length ? 'watch' : 'good';
  }

  /** What the AI function receives: summary numbers only, never raw rows. */
  function metricsForAi(m) {
    const r = (v, d = 1) => v === null ? null : +v.toFixed(d);
    return {
      samples: m.samples, duration_min: r(m.durationMin), walking_min: r(m.walkingMin), steps_estimate: m.steps,
      cadence_steps_per_min: r(m.cadence), heel_share: r(m.heelShare, 2), ball_share: r(m.ballShare, 2), toe_share: r(m.toeShare, 2),
      peak_kpa: r(m.peakKpa, 0), knee_rom_walking_deg: m.kneeReliable ? r(m.kneeRom) : null,
      loading_flexion_deg: m.kneeReliable ? r(m.loadingFlexion) : null, side_to_side_wobble_rms_dps: r(m.wobbleRms),
      hard_impacts_over_3g: m.hardImpacts, impact_peak_g: r(m.impactPeakG, 2), single_mpu: m.single,
    };
  }

  /* ---------- demo data: a made-up walk, normal or stiff ---------- */
  const STRIDE_S = 1.1;
  function bump(p, c, w) { let d = Math.abs(p - c); if (d > 0.5) d = 1 - d; return Math.exp(-(d * d) / (2 * w * w)); }
  /** Knee bend (degrees) and pressures (kPa) at phase p (0..1) of a stride. */
  function stride(p, stiff = false) {
    return {
      knee: 4 + (stiff ? 2 : 15) * bump(p, 0.18, 0.09) + (stiff ? 24 : 60) * bump(p, 0.73, 0.09),
      heel: 10 + (stiff ? 330 : 260) * bump(p, 0.10, 0.07), ball: 6 + 250 * bump(p, 0.38, 0.09), toe: 3 + 150 * bump(p, 0.52, 0.05),
    };
  }
  function noise(ms, ch) { const x = Math.sin(Math.floor(ms / 50) % 100003 * 12.9898 + ch * 78.233) * 43758.5453; return (x - Math.floor(x)) * 2 - 1; }

  /** Walks for 40 s, stands for 12 s, and repeats. The same time always gives the same reading. */
  function demoReading(ms, stiff = false) {
    const n = (ch, a) => noise(ms, ch) * a, walking = Math.floor(ms / 1000) % 52 < 40;
    const r = { t: ms, single: false, kneeFromTilt: false };
    if (walking) {
      const p = (ms / 1000 / STRIDE_S) % 1, s = stride(p, stiff), jitter = stiff ? 3 : 1, w = 2 * Math.PI;
      const tilt = (s.knee - 10) * Math.PI / 180;
      Object.assign(r, {
        heel: s.heel + n(1, 6), ball: s.ball + n(2, 6), toe: s.toe + n(3, 5), knee: s.knee + n(4, 1.5),
        shank_gx: 14 * Math.sin(w * p * 2) + n(6, 6) * jitter, shank_gy: 260 * Math.sin(w * (p - 0.6)) * (stiff ? 0.5 : 1) + n(5, 10), shank_gz: 10 * Math.cos(w * p) + n(7, 6) * jitter,
        shank_ax: Math.cos(tilt) + (stiff ? 2.6 : 1.1) * bump(p, 0.04, 0.06) + n(8, 0.05), shank_ay: n(9, 0.06), shank_az: Math.sin(tilt) + n(10, 0.05),
      });
    } else {
      Object.assign(r, {
        heel: 70 + n(1, 4), ball: 55 + n(2, 4), toe: 18 + n(3, 3), knee: 3 + n(4, 0.8),
        shank_gx: n(6, 1.2), shank_gy: n(5, 1.5), shank_gz: n(7, 1.2), shank_ax: 1 + n(8, 0.01), shank_ay: n(9, 0.01), shank_az: 0.05 + n(10, 0.01),
      });
    }
    for (const k of ['heel', 'ball', 'toe']) r[k] = Math.max(0, r[k]);
    Object.assign(r, {
      thigh_ax: r.shank_ax * 0.9, thigh_ay: r.shank_ay, thigh_az: r.shank_az * 0.5,
      thigh_gx: r.shank_gx * 0.7, thigh_gy: r.shank_gy * 0.6, thigh_gz: r.shank_gz * 0.7,
    });
    return r;
  }
  function demoRange(from, to, stiff) { const out = []; for (let t = Math.ceil(from / 200) * 200; t < to; t += 200) out.push(demoReading(t, stiff)); return out; }

  /** 0..1 activity by local hour: awake 7 to 22, busiest around 9 and 18. */
  function activity(ms) {
    const d = new Date(ms), h = d.getHours() + d.getMinutes() / 60;
    if (h < 7 || h >= 22) return 0;
    const day = d.getFullYear() * 400 + d.getMonth() * 32 + d.getDate(), daily = 0.6 + 0.4 * ((Math.sin(day * 1.7) + 1) / 2);
    return Math.min(1, daily * (0.25 + 0.55 * Math.exp(-((h - 9) ** 2) / 2) + 0.6 * Math.exp(-((h - 18) ** 2) / 3)));
  }
  function demoBuckets(from, to, seconds, stiff = false) {
    const out = [];
    for (let t = from; t < to; t += seconds * 1000) {
      const a = activity(t + seconds * 500), w = a * 0.7, n = (ch, amp) => noise(t, ch) * amp;
      if (!a) continue;
      out.push({
        t, heel: 40 + 55 * w + n(1, 6), ball: 35 + 50 * w + n(2, 6), toe: 12 + 25 * w + n(3, 4),
        peak: 70 + (stiff ? 300 : 240) * w + n(4, 20), kneeAvg: 6 + 14 * w + n(7, 2),
        kneeMin: 2 + Math.abs(n(8, 1)), kneeMax: 6 + (stiff ? 22 : 56) * Math.min(1, w * 2.2) + n(9, 3),
      });
    }
    return out;
  }
  function demoSteps(dayStart, now) { let s = 0; for (let t = dayStart; t < Math.min(now, dayStart + 864e5); t += 6e5) s += activity(t) * 220; return Math.round(s); }

  const api = { T, STRIDE_S, percentile, mean, fromRow, heelStrikes, computeMetrics, computeFlags, overall, metricsForAi, stride, demoReading, demoRange, demoBuckets, demoSteps };
  if (typeof module !== 'undefined' && module.exports) module.exports = api; else root.Gait = api;
})(typeof self !== 'undefined' ? self : this);
