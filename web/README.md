# Genu Lead AI web page

Project page plus dashboard. Plain HTML, CSS and JavaScript: no build step and no libraries.
The ESP32 serves it at `http://192.168.4.1`. You can also open `index.html` in a browser.

| File | What it is |
|---|---|
| `index.html` | The project page (`#site`) and the dashboard (`#app`), switched by the address: `#home`, `#live`, `#history`, `#insights` open the dashboard |
| `style.css` | First part is the OsteoCare web template's own stylesheet, then the additions |
| `gait.js` | Steps, metrics, the seven checks and the demo walk. Started as a port of `app/lib/analysis/gait.dart`, see below |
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

Advice is built-in tips by default. To use the `ai-recommend` function, fill in `ai` in `config.js`;
it only works when the phone or laptop also has internet.

## Differences from the Android app

- Pressure is 0 to 30,000, not kPa, so the heel-strike and high-pressure limits differ.
- One landing counts as one hard impact, not one per reading.
- The knee angle and knee checks need both motion sensors. There is no estimate from one sensor.

## Known limits

- Tested with the sketch running on a PC with made-up sensor signals, and compiled for the ESP32.
  Not yet run on the real device.
- A page opened over https cannot talk to the ESP32. Use `http://192.168.4.1`.
- Anyone who knows the Wi-Fi password can see the readings. Change `WIFI_PASSWORD` for real use.
- The sketch fills 87% (ESP32 core 3.3.13) to 91% (core 4.0.0) of the default app space. Large additions need another partition scheme.
