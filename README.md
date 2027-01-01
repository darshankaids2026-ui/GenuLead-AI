# Genu Lead AI

A student-built wearable that shows how your knee bends and how your foot loads as you walk.
Two motion sensors and three pressure sensors on one leg feed an ESP32, which shows everything in a web dashboard.

**[Open the web page](https://darshankaids2026-ui.github.io/GenuLead-AI/)** (starts with demo data)

> This is a screening and awareness prototype, not a medical device. It does not diagnose anything.
> If your knee hurts, swells, locks or gives way, see a physiotherapist or doctor.

![Live view of the dashboard, with simulated sensor signals](docs/screenshots/web-live-simulated.png)

## How it works

1. The ESP32 reads 3 pressure sensors (heel, ball, toe) and 2 MPU6050 motion sensors (thigh, shin) 100 times a second.
2. It makes its own Wi-Fi network and serves the dashboard at `http://192.168.4.1`. No internet is needed.
3. The dashboard shows live pressure, knee angle, steps and walking phase, and runs seven simple checks on the walk.
4. With internet and a Google AI key, Gemma explains the walk in plain words. Without them you get built-in tips.

## Try it

**Without hardware:** open the [web page](https://darshankaids2026-ui.github.io/GenuLead-AI/) and press "Open dashboard".

**With the ESP32**
1. Wire the sensors as in [the wiring picture](docs/wiring/current-wiring.png). Without a multiplexer, the thigh MPU6050's AD0 pin goes
   to GND and the shin's AD0 goes to 3.3V, which the picture does not show. If the shin's AD0 cannot be changed, move only
   its SDA to GPIO 18 and its SCL to GPIO 19. The sketch finds it either way.
2. Open [`firmware/genu_lead_wifi/genu_lead_wifi.ino`](firmware/genu_lead_wifi) in Arduino IDE. Keep `web_files.h` beside it. No libraries to install.
3. Choose the board "ESP32 Dev Module" and upload.
4. Join the Wi-Fi network named in the sketch and open `http://192.168.4.1`.

For Gemma AI, see [web/README.md](web/README.md#gemma-ai).

## What is in this repository

| Folder | What it is |
|---|---|
| [`firmware/genu_lead_wifi`](firmware/genu_lead_wifi) | **Current ESP32 sketch.** Own Wi-Fi network, serves the dashboard |
| [`web`](web) | **Current web page and dashboard.** Plain HTML, CSS and JavaScript |
| [`docs`](docs) | Wiring, flowcharts, screenshots, and a hardware redesign with 3D-print files |
| [`app`](app) | OsteoCare AI, the Android app (Flutter), which reads from Supabase |
| [`app_v1`](app_v1) | Earlier research app: guided tests, gait score, clinician view, report simulations |
| [`firmware/knee_tracker`](firmware/knee_tracker) | Earlier sketch that uploads to Supabase |
| [`supabase`](supabase) | Database setup and the AI advice function for the Android app |
| [`backend`](backend) | Earlier FastAPI server with PDF reports |

OsteoCare AI is the project's earlier name.

## Where it stands

- The sketch compiles, and it was tested on a PC with made-up sensor signals. It has not been confirmed on the real device yet.
- All walking results so far come from simulations. It has not been tested on people, so we claim no accuracy.
- On our test build only the shin motion sensor responded, and the heel sensor read high with no load. The knee angle needs both motion sensors.
- The Android app's automatic APK build has not succeeded yet, so there is no download.

Tests for the web page: `node --test web/test/*.test.js`

## Team

S Dharshan, Darshan K, Vishal Raj P and Hari Prakash, guided by Manisha M.
Department of Artificial Intelligence and Data Science, Chennai Institute of Technology.
