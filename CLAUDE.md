# OsteoCare AI – project handoff

Wearable knee / ligament-health **screening** prototype (one leg). Student project, Chennai Institute of Technology.
It is NOT a medical device: no diagnosis wording anywhere in code, UI or AI output.

## Folders

| Folder | What it is |
|---|---|
| `docs/` | Wiring, flowcharts, screenshots, hardware redesign (see `docs/README.md`). The public `README.md` is the front page. |
| `backend/` | FastAPI backend (deployed on Render as `osteocare-api`, repo github.com/HariPrakashCIT/OA). **Live code is in `backend/app/`**. The root-level `.py` / `.ino` files in `backend/` are older duplicate uploads – don't edit them. |
| `web/` | **Project web page + dashboard** (plain HTML/CSS/JS, no build; see `web/README.md`). Served by the ESP32 itself; reads it directly over Wi-Fi, no Supabase. Insights can call Google's Gemma (`web/ai.js`, key typed in the page). After any change run `python3 web/tools/build_esp32.py`. `web/gait.js` started as a port of `app/lib/analysis/gait.dart`; differences are listed in the README. |
| `firmware/genu_lead_wifi/` | **Current ESP32 sketch (2027-01-01)**: own Wi-Fi network, serves the dashboard and live data at http://192.168.4.1. No multiplexer needed. `web_files.h` is generated. |
| `firmware/knee_tracker/` | Earlier ESP32 sketch, Supabase/backend upload (Arduino IDE): 3 FSRs + 2 MPU6050 via TCA9548A + Wi-Fi upload. |
| `app/` | **Flutter Android app "OsteoCare AI"** (2026-11-28, see `app/README.md`). Reads `sensor_readings` (Realtime) + `readings_buckets` RPC + `ai-recommend` default schema. Beige/black theme, Riverpod + go_router + fl_chart. Keys only via `--dart-define` (publishable key). Demo-data switch in Profile. |
| `app_v1/` | Previous Flutter app (50 Hz `sensor_batches` pipeline, gait sessions, doctor view). Kept for reference. |
| `supabase/migrations/` | `20261127_001_gait_pipeline.sql`: `sensor_batches`, `gait_sessions`, `session_metrics`, `calibration`. |
| `supabase/` | Direct-to-Supabase path: `supabase_setup.sql` (table `sensor_readings`), `website_setup.sql` (history RPC), `app_setup.sql` (optional `daily_steps` RPC for the app), `functions/ai-recommend` (Edge Function, Claude/OpenAI key in secrets), `live_view.html` (local live dashboard). |

## Hardware (final perfboard build)
- ESP32 (CP2102). FSRs: heel GPIO34, ball GPIO35, toe GPIO32 (ADC1), 10k pull-downs. I2C SDA 21 / SCL 22 @ 50 kHz.
- TCA9548A @ 0x70; thigh MPU6050 should be ch0, shank ch1 (both 0x68).
- **Known issue:** only ONE MPU responds (the one on the shank). Firmware runs in single-MPU mode: the thigh row mirrors the shank, knee angle is estimated from shank tilt (`single_mpu=true`).
- Heel FSR reads ~2.2 V with no load (wiring/preload problem) – inflates "loaded" time in backend reports.

## Firmware (`firmware/knee_tracker/knee_tracker.ino`)
- FSR -> force (N) via FSR402 conductance curve -> pressure kPa (area 1.70e-4 m²). Tare at boot (`t`). `FSR_FORCE_GAIN` = sensitivity.
- MPU: DLPF 10 Hz, gyro deadband 1.5 dps, EMA smoothing, 1000-sample gyro calibration with stillness check, complementary filter for knee angle.
- Serial @115200: VIEW mode (table every 500 ms) / PLOT mode (`v`). Commands: t, v, r, z, d (I2C diagnostics), p, c (cloud status).
- **`CLOUD_TARGET 2` (default since 2026-11-27)**: 50 Hz samples, 1 s batches to Supabase `sensor_batches` (compact arrays, seq numbers, thigh_ok/shank_ok, saturation counts). FSR values are untared newtons; the app calibrates.
- Older modes, rows every 200 ms, batches of 10:
  - `CLOUD_TARGET 1` -> backend `POST /api/ingest` with `X-Device-Key` (raw ADC heel/ball/toe + motion).
  - `CLOUD_TARGET 0` -> Supabase REST `sensor_readings` with `apikey` header (publishable key only).
- Fill in: WIFI_SSID, WIFI_PASSWORD, DEVICE_KEY (from backend `/manage`, board = esp32) or SUPABASE_KEY.

## Backend changes made (not yet pushed – see `backend/CHANGES-motion.patch`)
Files: `app/db.py`, `app/main.py`, `app/analysis.py`, `app/pdf.py`, `tests/test_api.py`, `README.md`.
- `readings` table: nullable columns thigh_/shank_ ax ay az (g), gx gy gz (deg/s), knee_angle, single_mpu. Auto-migrated in `init_db()`.
- `/api/ingest` accepts those optional fields per sample (validated ranges). Insole-only devices unchanged.
- `/api/readings` + WebSocket: readings with MPU data get `motion: {thigh:{ax..gz}, shank:{..}, knee_angle, single_mpu}`.
- Reports: `analysis.analyse_motion()` -> `analysis.motion` metrics (knee ROM, max bend, loading flexion after heel strike, knee velocity p95, shank impact peak g, jolts >2 g, side-to-side wobble RMS) + observations/recommendations. Prototype thresholds at top of `analysis.py`.
- PDF: "Knee motion" table.
- Verified: analysis on simulated normal vs stiff/wobbly gait. **Not yet run: `pytest -q`** (FastAPI wasn't installable in the previous environment) – run it first.

## Next steps
1. `cd backend && pip install -r requirements.txt && pytest -q` – fix anything failing.
2. Push the changed files to HariPrakashCIT/OA; Render redeploys.
3. Frontend: the old site was built on ChatGPT's site builder (code not available). User will provide a new frontend design – wire it to this backend's API (Supabase Auth bearer token on `/api/*`).
4. Optional: AI advice via `supabase/functions/ai-recommend` (turn off Verify JWT; set ANTHROPIC_API_KEY or OPENAI_API_KEY secret).
