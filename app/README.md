# OsteoCare AI (Flutter, Android)

Companion app for the OsteoCare wearable (ESP32 + 3 FSRs heel/ball/toe + MPU6050 on thigh and shank).
**A screening and awareness tool, not a medical device.** It never diagnoses; when readings look
concerning it suggests seeing a physiotherapist or doctor.

The previous app (50 Hz `sensor_batches` pipeline) is kept in `../app_v1/`.

## Data it uses (nothing renamed)

| What | Where |
|---|---|
| Live + raw rows | `public.sensor_readings` (Realtime INSERT, filtered by `device_id`) |
| History charts | RPC `public.readings_buckets(p_device, p_from, p_to, p_bucket_seconds)` |
| AI advice | Edge Function `ai-recommend`: `POST {window, metrics, flags}` → `{summary, risk_level, recommendations[{title,detail}], see_professional}` |
| Steps per day (optional) | RPC `public.daily_steps(...)` from `../supabase/app_setup.sql`. Without it, only today's steps are shown. |

Only summary numbers and flags are sent to the AI, never raw rows.

## Screens

Onboarding (name + device ID, saved on the phone) → Home, Live, History, Insights (bottom nav) and
Profile (tap the avatar). Profile has a **Demo data** switch that generates realistic walking data on
the phone so the UI can be shown without hardware.

## Run / build

Keys come from `--dart-define`; they are never in the source. Use the **publishable** key only
(`sb_publishable_…`). The app refuses a `sb_secret_…` / service_role key.

```bash
flutter pub get
flutter run \
  --dart-define=SUPABASE_URL=https://nyroexkfqcgvwzyzkpaq.supabase.co \
  --dart-define=SUPABASE_PUBLISHABLE_KEY=sb_publishable_xxx

flutter analyze
flutter test

flutter build apk --release \
  --dart-define=SUPABASE_URL=https://nyroexkfqcgvwzyzkpaq.supabase.co \
  --dart-define=SUPABASE_PUBLISHABLE_KEY=sb_publishable_xxx
# -> build/app/outputs/flutter-apk/app-release.apk
```

Built without the defines, the app starts in demo mode.

### Release signing

Create a keystore **outside the repo** once:

```bash
keytool -genkey -v -keystore ~/keys/osteocare-release.jks -keyalg RSA -keysize 2048 -validity 10000 -alias osteocare
```

Copy `android/key.properties.example` to `android/key.properties` (gitignored) and fill in the
passwords and the keystore path. Without `key.properties`, release builds are signed with the debug key.

### GitHub Actions

`.github/workflows/app-apk.yml` analyzes, tests and builds the APK on every push to `main` and
publishes it as a GitHub Release. Newest APK:
`https://github.com/darshankaids2026-ui/GenuLead-AI/releases/latest/download/OsteoCare-AI.apk` Secrets it reads are listed at the top of the workflow;
only `SUPABASE_PUBLISHABLE_KEY` is required.

## Code layout

```
lib/core       theme (colours, fonts), config (dart-defines), router (go_router)
lib/data       models, sensor_repository (Supabase + demo), ai_repository, synthetic demo data
lib/analysis   gait.dart: step counting, metrics and rule-based screening flags (pure Dart, tested)
lib/state      Riverpod providers (settings, live replay controller, history, insights, AI advice)
lib/features   onboarding, home, live, history, insights, profile, shell (bottom nav)
lib/widgets    cards, states (loading/empty/error), charts, footprint + leg graphics
```

## Notes and limits

- **Live replay:** the ESP32 sends rows in ~2 s batches (or 1 s groups via the migration trigger).
  The app queues them and plays them back at 5 rows/s; if it falls >3 s behind it skips ahead.
- **One motion sensor:** when `single_mpu` is true the knee angle is labelled
  "estimate (one motion sensor)" and the thigh column is marked as mirrored.
- **Heel preload:** the prototype heel FSR reads high with no load. Step counting uses the signal's
  own floor/top so a constant offset is not counted, but the "heel-heavy loading" flag carries a note.
- **5 rows/s:** stiff-landing and hard-impact checks are rough at this rate.
- Thresholds are prototype values in `lib/analysis/gait.dart`, matched to `backend/app/analysis.py`.
- Fonts: Newsreader and Manrope (SIL OFL, licences in `assets/fonts/`), bundled, not downloaded.
