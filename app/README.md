# OsteoCare AI · Flutter app

Android companion app for the OsteoCare knee / foot-pressure wearable.
ESP32 (50 Hz, 1 s batches) → Supabase `sensor_batches` (realtime) → this app.
All analysis runs on the phone in `lib/analysis/` (pure Dart, unit-tested).

Screening aid only. No diagnosis wording anywhere.

## Run it

```bash
flutter pub get
flutter test            # analysis unit tests (synthetic normal + stiff-knee walks)
flutter analyze

# Demo mode works with no hardware and no Supabase:
flutter run

# Live mode: pass the Supabase project URL + publishable/anon key
flutter run --dart-define=SUPABASE_URL=https://xxxx.supabase.co \
            --dart-define=SUPABASE_ANON_KEY=sb_publishable_xxx
```

The URL and key can also be typed in **Settings** (restart the app after saving).
Never put the service_role / secret key in the app or firmware.

## What's in the app

| Tab | Simple view | Doctor view |
|---|---|---|
| **Live** | Gait score ring (last minute), foot heatmap, knee gauge, dominant zone, steps, cadence, activity, plain-language alerts, **Record walk**, **AI advice** | same |
| **Tests** | Guided 30-s chair stand, Timed Up-and-Go, knee ROM, single-leg balance, with countdowns, auto-measured, saved with history | same |
| **History** | Today vs step goal, weekly steps + score chart, session list | session detail adds: all metrics with reference ranges (out-of-range highlighted), knee gait-cycle mean ± SD, pressure-time curves, CoP path, clinical flags, fatigue, baseline vs follow-up |
| **AI Advice** | Cards: summary, concerns, exercises, habits, footwear, see-a-doctor, disclaimer | same |
| **Profile** | Simple / Doctor switch, calibration, patient details (PDF), data source, Supabase, sign-in | same |

Every session has **PDF report** and **CSV data** (computed metrics + raw 50 Hz samples) export.

## AI advice

The app calls the `ai-recommend` Edge Function with `schema: "v2"` and **only summary
metrics + flags** (never raw samples). It replies with
`{summary, concerns[], exercises[], lifestyle_tips[], footwear_tips[], see_doctor, reason}`.
The system prompt says: screening tool, never diagnose, recommend a doctor when red flags
persist (the app sends how many of the last 5 sessions had each flag).
Deploy: `supabase functions deploy ai-recommend --no-verify-jwt` and set the
`ANTHROPIC_API_KEY` (or `OPENAI_API_KEY`) secret. Without it, the app shows built-in tips
labelled "AI not connected".

## Build an APK without installing anything

`.github/workflows/app-apk.yml` builds, tests and uploads an installable APK on every push
that touches `app/`. Add `SUPABASE_URL` and `SUPABASE_ANON_KEY` as repository secrets.

## One-time Supabase setup

1. SQL Editor: run `supabase/supabase_setup.sql`, `supabase/website_setup.sql` (if not done),
   then `supabase/migrations/20261127_001_gait_pipeline.sql`.
2. Authentication → enable Email sign-in (the app's Settings has sign in / create account).

New tables: `sensor_batches` (realtime), `gait_sessions`, `session_metrics`, `calibration`.
`gait_sessions` is not called `sessions` because the FastAPI backend already owns a
`sessions` table in the same database. A trigger copies every 10th batch sample into the
old `sensor_readings` table so `live_view.html` and `readings_buckets()` keep working.

## Firmware

`firmware/knee_tracker/knee_tracker.ino`, `#define CLOUD_TARGET 2` (default now):
fill in `WIFI_SSID`, `WIFI_PASSWORD`, `SUPABASE_URL`, `SUPABASE_KEY` (publishable key)
and `DEVICE_ID` (must match the Device ID in the app's Settings).
`CLOUD_TARGET 1` (FastAPI backend) and `0` (old per-row table) still work.

## Code map

| Path | What |
|---|---|
| `lib/analysis/constants.dart` | Every threshold, normal range, axis mapping and CoP coordinate |
| `lib/analysis/models.dart` | Sample / batch / calibration types, firmware row parsing |
| `lib/analysis/signal.dart` | Moving average, FSR → % body weight, complementary filter, CoP |
| `lib/analysis/live_analyzer.dart` | Streaming analysis: knee angle, contact, steps, cadence, dominant zone, overload |
| `lib/analysis/session_analysis.dart` | Gait events, per-stride metrics, gait-cycle curves, balance, fatigue, activity, flags, Gait Quality Score |
| `lib/analysis/guided_tests.dart` | Chair-stand count, TUG timing, ROM, single-leg balance |
| `lib/analysis/reference_ranges.dart` | Doctor table rows + reference ranges |
| `lib/analysis/calibration.dart` | 4-step calibration capture + validation |
| `lib/analysis/quality.dart` | Packet loss, real sample rate, saturation, sensor health |
| `lib/analysis/synthetic.dart` | Synthetic gait generator (tests + demo CSVs) |
| `lib/data/` | Demo replay, Supabase realtime, calibration + session storage, AI service, PDF/CSV export |
| `lib/state/providers.dart` | Riverpod state; plays each 1 s batch out at 50 Hz for smooth UI |
| `lib/ui/` | "Clinical Calm" black + beige theme, screens, heatmap, knee gauge |
| `assets/demo/` | Demo recordings (regenerate: `dart run tool/gen_demo.dart`) |

## Known limits

- Thigh MPU6050 is not responding on the current board. The firmware reports
  `thigh_ok=false`, and the app shows the knee angle as a shank-only **estimate**.
- Check the IMU axis mapping on real hardware (see `AxisMapping` in `constants.dart`).
- Pressure values are relative (% of the calibrated body-weight reference), not newtons.
