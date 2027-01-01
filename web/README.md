# Genu Lead AI web page

Project page plus dashboard. Plain HTML, CSS and JavaScript: no build step and no libraries.
The ESP32 serves it at `http://192.168.4.1`. You can also open `index.html` in a browser.

| File | What it is |
|---|---|
| `index.html` | The project page (`#site`) and the dashboard (`#app`), switched by the address: `#home`, `#live`, `#history`, `#insights` open the dashboard |
| `style.css` | First part is the OsteoCare web template's own stylesheet, then the additions |
| `gait.js` | Steps, metrics, the seven checks and the demo walk. Started as a port of `app/lib/analysis/gait.dart`, see below |
| `ai.js` | Gemma AI: what is sent, the rules it gets, and checks on its reply |
| `showcase.js` | Animations on the project page |
| `dashboard.js` | Demo data, ESP32 readings, charts, saved history, tips |
| `config.js` | Defaults. Everyone can read this file, so never put a secret key here |
| `tools/build_esp32.py` | Packs this folder into `firmware/genu_lead_wifi/web_files.h` |

Run the tests from the repository root: `node --test web/test/*.test.js`

**After any change here, run `python3 web/tools/build_esp32.py` and upload the sketch again.**
Otherwise the ESP32 keeps serving the old page.

## Real readings

1. Upload `firmware/genu_lead_wifi/genu_lead_wifi.ino` with Arduino IDE (board: ESP32 Dev Module). No libraries to install.
2. Join the Wi-Fi network `genu lead ai`, password `genulead`. Stay connected if it warns about no internet.
3. Open `http://192.168.4.1`.

The page asks `/data?since=N` about ten times a second and gets every reading after number N
(50 a second). Buttons send `POST /command?do=t`, `z` or `r`. Pressure is the sketch's own 0 to 30,000 value.

History is one summary a minute, kept in the browser for 8 days. Nothing is recorded while the page is closed.

## Online copy

`.github/workflows/web-pages.yml` puts this folder on GitHub Pages after every change on `main`.
One-time setup: repository Settings, Pages, Source: GitHub Actions. It opens with demo data.

## Gemma AI

Insights can ask Google's online Gemma (`gemma-4-26b-a4b-it`, set in `config.js`). It gets the page's totals, the
patterns found, a line for every step (timing, peaks, knee bend, impact), the average step, and raw readings from the
start, middle and end of the walk. Your name is not sent. With live data it needs at least 2 minutes of readings:
press Start walking on the Insights page and walk until the timer ends.

1. Internet: open the dashboard at http://192.168.4.1, go to Insights, press "Internet for Gemma" and choose a 2.4 GHz
   Wi-Fi or hotspot without a login page. The ESP32 remembers it, joins it and shares it with the dashboard. Devices on
   that same Wi-Fi can also open the second address shown there (the Gemma key has to be added again at that address).
   Or record the walk, switch the computer to any Wi-Fi with internet without closing the page, then ask Gemma.
2. Key: make one at https://aistudio.google.com/apikey and add it on the Insights page. It stays in that browser.

Without a key or internet the page shows built-in tips and says so. The level shown never drops below what the fixed
rules found. Google's terms: 18 or over, no clinical use or medical advice, and what is sent with a free key may be used to
improve Google's products and read by reviewers, so do not send other people's data without their consent.

## Differences from the Android app

- Pressure is 0 to 30,000, not kPa, so the heel-strike and high-pressure limits differ.
- One landing counts as one hard impact, not one per reading.
- Cadence counts full strides only, so short walks no longer read too high.
- The knee angle and knee checks need both motion sensors. There is no estimate from one sensor.

## Known limits

- Tested with the sketch running on a PC with made-up sensor signals, and compiled for the ESP32.
  The first version ran on the real device. The 2 minute walk, the Wi-Fi choice and the second pair of sensor pins have
  not been tried on it yet, and no reply from the real Gemma has been checked.
- The online copy can read the ESP32 only in browsers that ask for local network access (Chrome does), on a device
  that is on the ESP32's Wi-Fi or hotspot. Elsewhere use `http://192.168.4.1`. It never shows live data to people far away.
- Anyone who knows the Wi-Fi password can see the readings. Change `WIFI_PASSWORD` for real use.
- The sketch fills 87% (ESP32 core 3.3.13) to 91% (core 4.0.0) of the default app space. Large additions need another partition scheme.
