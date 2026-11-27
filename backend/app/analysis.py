"""Rule-based analysis of the three FSR signals (heel, ball, toe) and, when the
device has them, the two MPU6050s on the thigh and shank (knee motion).

No trained model and no diagnosis: it only describes what the sensors recorded.
"""
import math
from datetime import datetime
from typing import NamedTuple

ADC_MAX = 4095
LOAD_THRESHOLD = 300        # summed ADC below this = foot not loading the insole
SATURATION = 4000
PERIOD_DAYS = {"day": 1, "week": 7, "month": 30}
PERIOD_LABEL = {"day": "last 24 hours", "week": "last 7 days", "month": "last 30 days"}

DISCLAIMER = (
    "These observations come from rule-based analysis of three foot-pressure sensors and, "
    "where fitted, two motion sensors on the thigh and shank. "
    "They are not a medical diagnosis and not a direct measure of knee force. "
    "Thresholds are prototype screening values, not clinical norms. "
    "Talk to a qualified clinician about any pain or symptoms."
)

# ---- knee-motion thresholds (prototype screening values) ----
MIN_MOTION_SAMPLES = 50
LOW_ROM_DEG = 30           # normal walking bends the knee roughly 60 degrees in swing
DEEP_FLEXION_DEG = 110     # sustained very deep bending (deep squats, kneeling)
STIFF_LOADING_DEG = 5      # knee bends ~10-20 degrees just after heel strike to absorb shock
HARD_IMPACT_G = 3.0        # shank acceleration peaks above this = hard landings
WOBBLE_DPS = 30            # side-to-side (off-axis) shank rotation, RMS
IMPACT_EVENT_G = 2.0


class MotionSample(NamedTuple):
    """One reading with knee-motion values. Accel in g, gyro in deg/s, knee in degrees."""
    t: datetime
    heel: int
    knee: float | None
    thigh: tuple[float | None, ...]   # ax, ay, az, gx, gy, gz
    shank: tuple[float | None, ...]   # ax, ay, az, gx, gy, gz
    single_mpu: bool | None


def _pct(values: list[int], q: float) -> float:
    if not values:
        return 0.0
    s = sorted(values)
    return float(s[min(len(s) - 1, int(q * (len(s) - 1)))])


def heel_strike_indices(times: list[datetime], heel: list[int]) -> list[int]:
    """Index of each heel strike: rises of the heel signal with hysteresis, >= 250 ms apart."""
    peak = _pct(heel, 0.95)
    if peak < LOAD_THRESHOLD:
        return []
    high, low = 0.5 * peak, 0.25 * peak
    armed, idx, last = True, [], None
    for i, (t, h) in enumerate(zip(times, heel)):
        if armed and h >= high:
            if last is None or (t - last).total_seconds() >= 0.25:
                idx.append(i)
                last = t
            armed = False
        elif not armed and h <= low:
            armed = True
    return idx


def count_heel_strikes(times: list[datetime], heel: list[int]) -> int:
    """Counts rises of the heel signal with hysteresis; ignores strikes < 250 ms apart."""
    return len(heel_strike_indices(times, heel))


def _pctf(values: list[float], q: float) -> float:
    if not values:
        return 0.0
    s = sorted(values)
    return float(s[min(len(s) - 1, int(q * (len(s) - 1)))])


def _rms(values: list[float]) -> float:
    return math.sqrt(sum(v * v for v in values) / len(values)) if values else 0.0


def analyse_motion(motion: list[MotionSample]) -> tuple[dict | None, list[str], list[str]]:
    """Knee-motion metrics + observations + recommendations. motion is oldest first."""
    m = [s for s in motion if s.knee is not None]
    if not m:
        return None, [], []
    obs: list[str] = []
    recs: list[str] = []
    if len(m) < MIN_MOTION_SAMPLES:
        obs.append(
            f"Only {len(m)} knee-motion samples were recorded, too few for a reliable knee analysis."
        )
        return {"samples": len(m)}, obs, recs

    knee = [s.knee for s in m]
    single = sum(1 for s in m if s.single_mpu) / len(m) > 0.5
    p5, p95 = _pctf(knee, 0.05), _pctf(knee, 0.95)
    rom = round(p95 - p5, 1)

    # Knee angular velocity from consecutive samples (ignore gaps > 1 s)
    vel = []
    for a, b in zip(m, m[1:]):
        dt = (b.t - a.t).total_seconds()
        if 0 < dt <= 1.0:
            vel.append(abs(b.knee - a.knee) / dt)

    # Shank acceleration magnitude: impacts / hard landings
    acc = [math.sqrt(sum((v or 0.0) ** 2 for v in s.shank[:3])) for s in m if s.shank[0] is not None]
    impacts, last_t = 0, None
    for s, a in zip([s for s in m if s.shank[0] is not None], acc):
        if a >= IMPACT_EVENT_G and (last_t is None or (s.t - last_t).total_seconds() >= 0.25):
            impacts += 1
            last_t = s.t

    # Side-to-side wobble: shank rotation about the axes the knee should NOT bend around
    # (Y is the bending axis when the board is worn with X along the leg).
    off_axis = [v for s in m for v in (s.shank[3], s.shank[5]) if v is not None]
    wobble = _rms(off_axis)

    # Loading response: how much the knee bends in the 150 ms after each heel strike
    strikes = heel_strike_indices([s.t for s in m], [s.heel for s in m])
    loading = []
    for i in strikes:
        window = [s.knee for s in m[i:] if (s.t - m[i].t).total_seconds() <= 0.15]
        if len(window) >= 2:
            loading.append(max(window) - window[0])
    loading_avg = round(sum(loading) / len(loading), 1) if loading else None

    metrics = {
        "samples": len(m),
        "single_mpu": single,
        "knee_angle_mean_deg": round(sum(knee) / len(knee), 1),
        "knee_flexion_p95_deg": round(p95, 1),
        "knee_angle_max_deg": round(max(knee), 1),
        "knee_rom_deg": rom,
        "knee_velocity_p95_dps": round(_pctf(vel, 0.95), 1) if vel else None,
        "shank_accel_peak_g": round(_pctf(acc, 0.99), 2) if acc else None,
        "impacts_over_2g": impacts,
        "shank_wobble_rms_dps": round(wobble, 1),
        "heel_strikes_with_motion": len(strikes),
        "loading_flexion_deg": loading_avg,
    }

    if single:
        obs.append(
            "Only one motion sensor (on the shank) was working, so knee angles are estimated from the "
            "shank's tilt and assume the thigh stayed fairly still."
        )
    obs.append(
        f"The knee moved through about {rom} degrees (typical range of the recording), "
        f"reaching up to {metrics['knee_angle_max_deg']} degrees of bend."
    )

    walking = len(strikes) >= 10
    if walking and rom < LOW_ROM_DEG:
        obs.append(
            f"While walking, the knee bent through only about {rom} degrees; "
            "normal walking usually bends it around 60 degrees during each swing."
        )
        recs.append(
            "Try gentle knee-bending exercises (heel slides, seated knee bends) and warm up before walking. "
            "See a physiotherapist if the knee feels stiff or painful."
        )
    if p95 >= DEEP_FLEXION_DEG:
        obs.append(f"The knee spent time very deeply bent (above {DEEP_FLEXION_DEG} degrees).")
        recs.append(
            "Limit long periods of deep squatting or kneeling; use a stool or bend at the hips instead."
        )
    if loading_avg is not None and walking:
        if loading_avg < STIFF_LOADING_DEG:
            obs.append(
                f"Right after heel strike the knee bent only {loading_avg} degrees on average, "
                "so landings were fairly stiff-legged and more shock travels up to the knee."
            )
            recs.append(
                "Land with a slightly softer, bent knee and take shorter steps; cushioned shoes help absorb shock."
            )
        else:
            obs.append(
                f"After each heel strike the knee bent about {loading_avg} degrees, which helps absorb landing shock."
            )
    if metrics["shank_accel_peak_g"] and metrics["shank_accel_peak_g"] >= HARD_IMPACT_G:
        obs.append(
            f"The shank recorded sharp impacts (peaks around {metrics['shank_accel_peak_g']} g, "
            f"{impacts} jolts above 2 g)."
        )
        recs.append("Avoid stamping or jumping down from heights; walk on softer surfaces when you can.")
    if wobble >= WOBBLE_DPS:
        obs.append(
            f"The lower leg showed noticeable side-to-side wobble ({metrics['shank_wobble_rms_dps']} deg/s RMS)."
        )
        recs.append(
            "Add simple balance and hip-strength work (single-leg stands, side-lying leg raises) "
            "to keep the knee tracking straight."
        )
    elif walking:
        obs.append("The knee tracked steadily with little side-to-side wobble.")
    return metrics, obs, recs


def _shares(rows) -> dict[str, float]:
    totals = [0, 0, 0]
    for _, h, b, t in rows:
        totals[0] += h
        totals[1] += b
        totals[2] += t
    s = sum(totals) or 1
    return {k: round(v / s * 100, 1) for k, v in zip(("heel", "ball", "toe"), totals)}


def analyse(
    rows: list[tuple[datetime, int, int, int]],
    *,
    device_id: str,
    period: str,
    truncated: bool,
    sessions: list[tuple[datetime, datetime]],
    daily_goal: int,
    motion: list[MotionSample] | None = None,
) -> dict:
    """rows: (timestamp, heel, ball, toe), oldest first. motion: optional MPU samples, oldest first."""
    if not rows:
        raise ValueError("No sensor readings in this period yet. Walk with your insole, then try again.")

    loaded = [r for r in rows if r[1] + r[2] + r[3] >= LOAD_THRESHOLD]
    active_minutes = len({r[0].replace(second=0, microsecond=0) for r in loaded})
    shares = _shares(loaded) if loaded else {"heel": 0.0, "ball": 0.0, "toe": 0.0}
    means = {
        k: round(sum(r[i] for r in rows) / len(rows))
        for i, k in ((1, "heel"), (2, "ball"), (3, "toe"))
    }
    steps = count_heel_strikes([r[0] for r in rows], [r[1] for r in rows])
    session_minutes = round(sum((e - s).total_seconds() for s, e in sessions) / 60, 1)

    obs: list[str] = []
    recs: list[str] = []
    label = PERIOD_LABEL[period]

    obs.append(
        f"{len(rows):,} sensor samples were recorded in the {label}, "
        f"with the foot loading the insole during about {active_minutes} minute(s)."
    )
    if not loaded:
        obs.append("The pressure signals stayed very low, so the insole was probably not being worn.")
        recs.append("Wear the insole and walk for a few minutes so the sensors can record your steps.")
    else:
        obs.append(
            f"Of the measured pressure signal, the heel carried {shares['heel']}%, "
            f"the ball of the foot {shares['ball']}% and the toe {shares['toe']}% on average."
        )
        if steps:
            obs.append(f"About {steps:,} heel strikes were detected (an estimate from the heel sensor).")
        if shares["heel"] >= 55:
            obs.append("Most of the signal was at the heel, so your weight tended to land and stay on the heel.")
            recs.append("Check that your footwear has good heel cushioning and fits well.")
        elif shares["ball"] >= 55:
            obs.append("Most of the signal was at the ball of the foot, a forefoot-heavy pattern.")
            recs.append("Notice whether you lean forward when walking, and choose footwear with forefoot support.")
        elif shares["toe"] >= 40:
            obs.append("The toe sensor carried an unusually large share of the signal.")
            recs.append("Check that the insole sits flat and the toe sensor is not pressed by a tight shoe.")
        else:
            obs.append("Pressure was spread across heel, ball and toe without one zone dominating.")

        if len(loaded) >= 200:
            half = len(loaded) // 2
            first, second = _shares(loaded[:half]), _shares(loaded[half:])
            shift = round(second["heel"] - first["heel"], 1)
            if abs(shift) >= 10:
                direction = "rose" if shift > 0 else "fell"
                obs.append(
                    f"The heel's share {direction} by {abs(shift)} percentage points from the first to the "
                    f"second half of the period."
                )

    # Sensor health checks
    for i, zone in ((1, "heel"), (2, "ball"), (3, "toe")):
        zone_vals = [r[i] for r in loaded]
        if loaded and _pct(zone_vals, 0.95) < 50:
            recs.append(f"The {zone} sensor stayed near zero while you walked. Check its wiring and placement.")
        if rows and sum(1 for r in rows if r[i] >= SATURATION) / len(rows) > 0.2:
            recs.append(
                f"The {zone} sensor often hit its maximum reading. A larger pull-down resistor may help."
            )

    motion_metrics, motion_obs, motion_recs = analyse_motion(motion or [])
    obs.extend(motion_obs)
    recs.extend(motion_recs)

    days = PERIOD_DAYS[period]
    if sessions:
        obs.append(f"You completed {len(sessions)} walking session(s), {session_minutes} minutes in total.")
    goal_total = daily_goal * days
    if session_minutes < goal_total:
        recs.append(
            f"Your personal goal is {daily_goal} min/day ({goal_total} min for this period). "
            "Build up gradually at a comfortable pace."
        )
    recs.append("Stop and rest if walking causes pain, and talk to a doctor or physiotherapist about persistent discomfort.")

    return {
        "device_id": device_id,
        "period": period,
        "samples": len(rows),
        "truncated": truncated,
        "from": rows[0][0].isoformat(),
        "to": rows[-1][0].isoformat(),
        "active_minutes": active_minutes,
        "steps_estimate": steps,
        "zone_share_percent": shares,
        "mean_adc": means,
        "sessions": len(sessions),
        "session_minutes": session_minutes,
        "motion": motion_metrics,
        "observations": obs,
        "recommendations": recs,
        "disclaimer": DISCLAIMER,
    }
