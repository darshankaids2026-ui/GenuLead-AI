# Project documents

| Folder | What it is |
|---|---|
| `wiring/` | How the sensors connect to the ESP32 now, with no multiplexer. Assumes a 30-pin ESP32 board |
| `flowcharts/` | Flowcharts of the earlier version that used Supabase and the Android app. The current sketch talks to the dashboard directly |
| `hardware-redesign/` | A proposed new build. **Designed on paper only, not built or tested.** Have someone qualified check the battery wiring first |
| `screenshots/` | The web dashboard and the Android app, with simulated data |
| `template/` | The page design the web dashboard is based on |

In `hardware-redesign/`, `schematic-no-multiplexer.png` and `circuit-hand-drawn-style.png` match the current no-multiplexer wiring.
`schematic-with-multiplexer`, `perfboard` and the 3D-print parts are for the version with a TCA9548A multiplexer.
The redesign uses 2.2k resistors, so set `FSR_RESISTOR` to `2200.0` in the current sketch if you build it.
