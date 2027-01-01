# Genu Lead AI web page

Project page plus dashboard. Plain HTML, CSS and JavaScript: no build step and no libraries.
Open `index.html` in a browser, or host this folder on any static host.

| File | What it is |
|---|---|
| `index.html` | The project page (`#site`) and the dashboard (`#app`), switched by the address: `#home`, `#live`, `#history`, `#insights` open the dashboard |
| `style.css` | First part is the OsteoCare web template's own stylesheet, then the additions |
| `gait.js` | Steps, metrics, the seven checks and the demo walk. Ported from `app/lib/analysis/gait.dart`; change both together |
| `showcase.js` | Animations on the project page |
| `dashboard.js` | Demo data, Supabase readings, charts, AI advice |
| `config.js` | Defaults for "Connect device". Never put a secret key here |

Run the tests from the repository root: `node --test web/test/*.test.js`

## Real readings

The dashboard starts on demo data. **Connect device** takes the Supabase project URL, the
publishable key and the device ID, and keeps them in that browser only. It uses:

- table `sensor_readings`, asked for new rows every second
- `readings_buckets` (`supabase/website_setup.sql`) for history
- `daily_steps` (`supabase/app_setup.sql`, optional) for the steps card
- the `ai-recommend` function for advice. Only summary numbers and flags are sent

## Known limits

- With the 50 Hz upload (`CLOUD_TARGET 2`) the database stores no `knee_angle`. Live view shows a
  rough angle from sensor tilt, marked as an estimate. History has no knee line in that case.
- Knee checks are skipped when only one motion sensor works, because in our simulations that
  flagged every normal walk as stiff.
- The current database rules let anyone holding the publishable key read and add sensor readings.
  Tighten them before real people use the device.
- Steps are estimates. Stored rows are 5 a second, so a short heel contact can fall between two rows.
  In a simulated check, shifting the sampling moment cut the count from 1,244 to 764.
