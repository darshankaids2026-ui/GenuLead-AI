/*
  GENU LEAD AI : foot pressure + leg movement, with a Wi-Fi dashboard
  Board   : ESP32 Dev Module
  Sensors : 3 x FSR (heel, ball, toe)  +  2 x MPU6050 (thigh, shank)
  Library : none to install (Wi-Fi and the web server come with the ESP32 boards package)

  ---------------- DASHBOARD ----------------
    1. Upload this sketch. Keep web_files.h in the same folder.
    2. On your phone or laptop, join the Wi-Fi network
         name: genu lead ai      password: genulead
       If it warns that there is no internet, choose to stay connected.
    3. Open  http://192.168.4.1  in the browser.

  ---------------- GEMMA AI (optional, needs internet) ----------------
    Put a hotspot's name and password in INTERNET_WIFI_NAME below (2.4 GHz).
    The ESP32 joins it and shares its internet with the dashboard.
    Then open Insights in the dashboard and add your Google AI key there.

  ---------------- FSR WIRING (same for all three) ----------------
    3.3V ---- [ FSR ] ----+---- GPIO pin
                          |
                      [resistor]
                          |
                         GND
    Heel = GPIO 34     Ball = GPIO 35     Toe = GPIO 32

  ---------------- MPU6050 WIRING ----------------
    With the TCA9548A multiplexer (found automatically):
      mux SDA -> GPIO 21, mux SCL -> GPIO 22
      Thigh MPU on SD0/SC0,  Shank MPU on SD1/SC1
    Without the multiplexer:
      both MPUs SDA -> GPIO 21, SCL -> GPIO 22
      Thigh AD0 -> GND,  Shank AD0 -> 3.3V

  ---------------- MOUNTING ----------------
    Fix both MPUs on the front of the leg, facing the same way,
    X arrow pointing along the leg, Y arrow pointing sideways.

  ---------------- SERIAL MONITOR : 115200 baud ----------------
    t = set pressure to 0      (lift the foot first)
    z = set knee angle to 0    (stand straight first)
    r = restart the step count
    c = switch between the table and CSV lines (for Excel)
    w = try to join the internet hotspot again
    The dashboard has buttons for t, z and r.
*/

#include <Wire.h>
#include <WiFi.h>
#include <esp_http_server.h>
#include "web_files.h"                  // the dashboard pages, made by web/tools/build_esp32.py

// ===================== SETTINGS YOU MAY CHANGE =====================
const char *WIFI_NAME     = "genu lead ai";
const char *WIFI_PASSWORD = "genulead"; // 8 characters is the shortest Wi-Fi allows

// Internet for Gemma AI: a phone hotspot or home Wi-Fi. Leave empty for no internet.
// Do not share or upload this file to GitHub with your own password in it.
const char *INTERNET_WIFI_NAME     = "";
const char *INTERNET_WIFI_PASSWORD = "";

const float FSR_RESISTOR     = 10000.0; // fixed resistor in ohms. Use 3333.0
                                        // after making it three 10k in parallel
const int   FSR_MAX_VALUE    = 30000;   // highest pressure value
const int   FSR_IGNORE_BELOW = 300;     // values below this are shown as 0.
                                        // Make it bigger to ignore more touches
const int   FOOT_DOWN_VALUE  = 1500;    // above this, that part is on the ground
const int   FOOT_UP_VALUE    = 800;     // below this, that part is off the ground

const int SDA_PIN = 21;
const int SCL_PIN = 22;
const int THIGH_CHANNEL = 0;            // multiplexer channels
const int SHANK_CHANNEL = 1;

const unsigned long READ_EVERY_MS  = 10;    // read sensors 100 times a second
const unsigned long SEND_EVERY_MS  = 20;    // keep 50 readings a second for the dashboard
const unsigned long TABLE_EVERY_MS = 500;   // print the table 2 times a second
const unsigned long CSV_EVERY_MS   = 20;    // print CSV 50 times a second

// ===================== DATA =====================
struct Fsr {
  const char *name;
  int   pin;
  int   raw;          // ESP32 reading, 0 to 4095
  float zero;         // conductance with no load
  float value;        // pressure value, 0 to FSR_MAX_VALUE
  bool  full;         // true when the ESP32 pin has reached its limit
  bool  down;         // true when this part of the foot is on the ground
  float peak;         // highest value in the current step
  float restMv;       // millivolts measured with no load
};

struct Mpu {
  const char *name;
  uint8_t address;
  uint8_t channel;
  bool  ok;
  float ax, ay, az;            // accelerometer, g
  float gx, gy, gz;            // gyroscope, degrees per second
  float biasX, biasY, biasZ;   // gyro error when still
  float angle;                 // forward/backward tilt, degrees
  float zeroAngle;             // tilt when standing straight
};

enum Phase { SWING, HEEL_STRIKE, FOOT_FLAT, HEEL_OFF, TOE_OFF };
const char *PHASE_NAME[5] = {"Swing (foot in air)", "Heel strike", "Foot flat",
                             "Heel off", "Toe off"};

Fsr fsr[3] = {{"Heel", 34}, {"Ball", 35}, {"Toe", 32}};
Mpu thigh  = {"Thigh", 0x68, THIGH_CHANNEL};
Mpu shank  = {"Shank", 0x69, SHANK_CHANNEL};

const uint8_t MUX_ADDRESS = 0x70;
const float   REST_LIMIT_MV = 1000;  // an untouched FSR above this has a wiring problem
bool muxFound = false;
bool csvMode  = false;

// Gait data
Phase phase = SWING;                 // current phase
Phase newPhase = SWING;              // phase waiting to be confirmed
unsigned long newPhaseTime = 0;
unsigned long landTime = 0;          // when the foot last touched the ground
unsigned long liftTime = 0;          // when the foot last left the ground
bool  haveLanding = false;
const char *firstContact = "-";      // part of the foot that landed first
int   stepCount = 0;
float kneeMin = 0, kneeMax = 0;      // knee angle limits in the current step
float shankSpeedMax = 0;             // fastest shank rotation in the step

unsigned long lastRead = 0, lastPrint = 0, lastRetry = 0;

// ---- what the dashboard reads ----
struct Sample {                      // one reading of every sensor
  uint32_t n;                        // counts up from 1, so the page can spot gaps
  uint32_t ms;
  float fsr[3];
  float thigh[6], shank[6];          // ax ay az gx gy gz
  float knee;
  uint8_t phase;
  bool thighOk, shankOk;
};
struct Status {                      // the newest state of the device
  float tiltThigh, tiltShank;
  float restMv[3];
  bool  full[3];
  int   steps;
  float readsPerSecond;
  // the last finished step
  int   stepMs;                      // 0 = no step finished yet
  float stance, kneeMin, kneeMax, peak[3], shankSpeed;
  bool  kneeKnown;
  const char *contact;
};
const int KEEP = 300;                // 6 seconds of readings, covers a short Wi-Fi drop
Sample   kept[KEEP];
uint32_t sampleCount = 0;
Status   status = {};
uint32_t bootId = 0;
portMUX_TYPE dataLock = portMUX_INITIALIZER_UNLOCKED;  // the web server runs on the other core
volatile int internet = 0;           // 0 not set up, 1 joining, 2 joined, 3 could not join
unsigned long joinStart = 0;
volatile char webCommand = 0;        // t, z or r, sent from the dashboard
unsigned long lastKeep = 0, rateStart = 0;
int rateReads = 0;

// ===================== FSR =====================
// The raw reading shoots up with a light touch and then flattens near 4095.
// Conductance (1 / resistance) of an FSR grows almost evenly with force,
// so it is used here instead of the raw reading.
float conductance(float millivolts) {
  if (millivolts > 3290) millivolts = 3290;
  return 1000000.0 * millivolts / ((3300.0 - millivolts) * FSR_RESISTOR);
}

// Conductance that gives FSR_MAX_VALUE (the pin stops rising near 3.1 V)
float fullConductance() {
  return conductance(3100);
}

float readFsrMillivolts(Fsr &f) {
  long rawTotal = 0, mvTotal = 0;
  for (int i = 0; i < 8; i++) {
    rawTotal += analogRead(f.pin);
    mvTotal  += analogReadMilliVolts(f.pin);
  }
  f.raw = rawTotal / 8;
  return mvTotal / 8.0;
}

void updateFsr(Fsr &f) {
  float c = conductance(readFsrMillivolts(f));
  float v = (c - f.zero) / (fullConductance() - f.zero) * FSR_MAX_VALUE;

  f.full = (f.raw >= 4085);
  if (f.full) v = FSR_MAX_VALUE;
  v = constrain(v, 0.0f, (float)FSR_MAX_VALUE);

  f.value = 0.5 * f.value + 0.5 * v;               // light smoothing
  if (f.value < FSR_IGNORE_BELOW && v < FSR_IGNORE_BELOW) f.value = 0;

  if (f.value > FOOT_DOWN_VALUE) f.down = true;
  if (f.value < FOOT_UP_VALUE)   f.down = false;
  if (f.value > f.peak) f.peak = f.value;
}

void zeroFsr() {
  for (int i = 0; i < 3; i++) {
    float total = 0;
    for (int n = 0; n < 50; n++) {
      total += readFsrMillivolts(fsr[i]);
      delay(2);
    }
    float mv = total / 50;
    fsr[i].restMv = mv;
    fsr[i].value = 0;
    fsr[i].down = false;
    if (mv > REST_LIMIT_MV) {
      // Too high for an untouched FSR, so do not accept it as the zero level
      fsr[i].zero = 0;
      Serial.printf("  %-5s FSR: %4.0f mV with no load  <-- TOO HIGH, check its resistor to GND\n",
                    fsr[i].name, mv);
    } else {
      fsr[i].zero = conductance(mv);
      Serial.printf("  %-5s FSR: %4.0f mV with no load  OK\n", fsr[i].name, mv);
    }
  }
}

// ===================== MPU6050 =====================
bool devicePresent(uint8_t address) {
  Wire.beginTransmission(address);
  return Wire.endTransmission() == 0;
}

void selectChannel(uint8_t channel) {
  if (!muxFound) return;
  Wire.beginTransmission(MUX_ADDRESS);
  Wire.write(1 << channel);
  Wire.endTransmission();
}

bool writeRegister(uint8_t address, uint8_t reg, uint8_t value) {
  Wire.beginTransmission(address);
  Wire.write(reg);
  Wire.write(value);
  return Wire.endTransmission() == 0;
}

// Shows which multiplexer channels have an MPU6050 on them
void scanChannels() {
  for (int ch = 0; ch < 8; ch++) {
    selectChannel(ch);
    if (devicePresent(0x68) || devicePresent(0x69)) {
      Serial.printf("  MPU6050 seen on channel %d\n", ch);
    }
  }
}

float wrapAngle(float a) {               // keeps an angle within -180 to 180
  while (a > 180)  a -= 360;
  while (a < -180) a += 360;
  return a;
}

float gravityAngle(Mpu &m) {             // tilt worked out from gravity
  return atan2(m.az, m.ax) * 180.0 / PI;
}

bool readMpu(Mpu &m) {
  selectChannel(m.channel);
  Wire.beginTransmission(m.address);
  Wire.write(0x3B);                                // first data register
  if (Wire.endTransmission(false) != 0) return false;
  if (Wire.requestFrom(m.address, (uint8_t)14) != 14) return false;

  int16_t v[7];                                    // ax ay az temp gx gy gz
  for (int i = 0; i < 7; i++) {
    uint8_t high = Wire.read();
    uint8_t low  = Wire.read();
    v[i] = (int16_t)((high << 8) | low);
  }
  // Gravity is always there, so three exact zeros mean the sensor is asleep
  if (v[0] == 0 && v[1] == 0 && v[2] == 0) return false;

  m.ax = v[0] / 4096.0;                            // range +-8 g
  m.ay = v[1] / 4096.0;
  m.az = v[2] / 4096.0;
  m.gx = v[4] / 32.8 - m.biasX;                    // range +-1000 deg/s
  m.gy = v[5] / 32.8 - m.biasY;
  m.gz = v[6] / 32.8 - m.biasZ;
  return true;
}

bool startMpu(Mpu &m) {
  selectChannel(m.channel);
  if (muxFound) m.address = devicePresent(0x68) ? 0x68 : 0x69;
  m.ok = false;
  if (!devicePresent(m.address)) return false;

  writeRegister(m.address, 0x6B, 0x01);            // wake up
  delay(50);
  writeRegister(m.address, 0x1A, 0x03);            // noise filter 44 Hz
  writeRegister(m.address, 0x1B, 0x10);            // gyro range  +-1000 deg/s
  writeRegister(m.address, 0x1C, 0x10);            // accel range +-8 g
  delay(50);
  m.ok = readMpu(m);
  if (m.ok) m.angle = gravityAngle(m);
  return m.ok;
}

// A gyro shows a small value even when still. Measure it and remove it.
void calibrateGyro(Mpu &m) {
  if (!m.ok) return;
  m.biasX = m.biasY = m.biasZ = 0;
  float sx = 0, sy = 0, sz = 0;
  int good = 0;
  for (int i = 0; i < 300; i++) {
    if (readMpu(m)) {
      sx += m.gx;  sy += m.gy;  sz += m.gz;
      good++;
    }
    delay(3);
  }
  if (good == 0) { m.ok = false; return; }
  m.biasX = sx / good;
  m.biasY = sy / good;
  m.biasZ = sz / good;
  m.angle = gravityAngle(m);
}

// The gyro follows fast movement. Gravity slowly corrects its drift, but only
// when the leg is not being shaken (total acceleration close to 1 g).
void updateMpu(Mpu &m, float dt) {
  if (!m.ok) return;
  if (!readMpu(m)) { m.ok = false; return; }
  m.angle += m.gy * dt;
  float g = sqrt(m.ax * m.ax + m.ay * m.ay + m.az * m.az);
  if (g > 0.85 && g < 1.15) m.angle += 0.02 * wrapAngle(gravityAngle(m) - m.angle);
  m.angle = wrapAngle(m.angle);
}

float tilt(Mpu &m) {
  return wrapAngle(m.angle - m.zeroAngle);
}

bool kneeReady() {
  return thigh.ok && shank.ok;
}

float kneeAngle() {
  return fabs(wrapAngle(tilt(thigh) - tilt(shank)));
}

void zeroKnee() {
  thigh.zeroAngle = thigh.angle;
  shank.zeroAngle = shank.angle;
}

// ===================== GAIT =====================
Phase findPhase() {
  bool heel = fsr[0].down, ball = fsr[1].down, toe = fsr[2].down;
  if (heel && (ball || toe)) return FOOT_FLAT;
  if (heel) return HEEL_STRIKE;
  if (ball) return HEEL_OFF;
  if (toe)  return TOE_OFF;
  return SWING;
}

void startNewStep(unsigned long now) {
  landTime = now;
  haveLanding = true;
  firstContact = fsr[0].down ? (fsr[1].down ? "Flat foot" : "Heel")
                             : (fsr[1].down ? "Ball" : "Toe");
  for (int i = 0; i < 3; i++) fsr[i].peak = fsr[i].value;
  kneeMin = kneeMax = kneeAngle();
  shankSpeedMax = 0;
}

void printStep(unsigned long stepMs) {
  unsigned long stanceMs = liftTime - landTime;
  float stance = 100.0 * stanceMs / stepMs;
  Serial.printf("\n>>> STEP %d   First contact: %s   Time: %.2f s   Cadence: %.0f steps/min\n",
                stepCount, firstContact, stepMs / 1000.0, 120000.0 / stepMs);
  Serial.printf("    On ground: %.0f %%   In air: %.0f %%\n", stance, 100 - stance);
  Serial.printf("    Peak pressure  Heel: %.0f%s  Ball: %.0f%s  Toe: %.0f%s\n",
                fsr[0].peak, fsr[0].peak > FSR_MAX_VALUE * 0.99 ? " (MAX)" : "",
                fsr[1].peak, fsr[1].peak > FSR_MAX_VALUE * 0.99 ? " (MAX)" : "",
                fsr[2].peak, fsr[2].peak > FSR_MAX_VALUE * 0.99 ? " (MAX)" : "");
  if (kneeReady()) {
    Serial.printf("    Knee angle: %.0f to %.0f deg (range %.0f)\n",
                  kneeMin, kneeMax, kneeMax - kneeMin);
  }
  if (shank.ok) Serial.printf("    Fastest shank swing: %.0f deg/s\n", shankSpeedMax);
}

// Keeps the numbers of the finished step for the dashboard
void saveStep(unsigned long stepMs) {
  portENTER_CRITICAL(&dataLock);
  status.stepMs     = stepMs;
  status.stance     = 100.0 * (liftTime - landTime) / stepMs;
  status.contact    = firstContact;
  status.kneeKnown  = kneeReady();
  status.kneeMin    = kneeMin;
  status.kneeMax    = kneeMax;
  status.shankSpeed = shankSpeedMax;
  for (int i = 0; i < 3; i++) status.peak[i] = fsr[i].peak;
  portEXIT_CRITICAL(&dataLock);
}

void updateGait(unsigned long now) {
  if (kneeReady()) {
    float k = kneeAngle();
    if (k < kneeMin) kneeMin = k;
    if (k > kneeMax) kneeMax = k;
  }
  if (shank.ok && fabs(shank.gy) > shankSpeedMax) shankSpeedMax = fabs(shank.gy);

  // A new phase must stay for 30 ms before it is accepted
  Phase p = findPhase();
  if (p != newPhase) { newPhase = p; newPhaseTime = now; }
  if (newPhase == phase || now - newPhaseTime < 30) return;

  bool landed = (phase == SWING);
  bool lifted = (newPhase == SWING);
  phase = newPhase;

  if (lifted) liftTime = now;

  // Less than 0.1 s in the air is a flicker, not a step
  if (landed && (!haveLanding || now - liftTime >= 100)) {
    unsigned long stepMs = now - landTime;
    if (haveLanding && stepMs >= 400 && stepMs <= 3000) {
      stepCount++;
      saveStep(stepMs);
      if (!csvMode) printStep(stepMs);
    }
    startNewStep(now);
  }
}

// ===================== PRINTING =====================
void printMpu(Mpu &m) {
  if (!m.ok) {
    Serial.printf("%-5s  NOT RESPONDING - check its wires\n", m.name);
    return;
  }
  Serial.printf("%-5s %7.2f %7.2f %7.2f   | %7.1f %7.1f %7.1f   | %7.1f\n",
                m.name, m.ax, m.ay, m.az, m.gx, m.gy, m.gz, tilt(m));
}

void printTable() {
  float total = fsr[0].value + fsr[1].value + fsr[2].value;
  Serial.printf("\n==================== %.1f s ====================\n", millis() / 1000.0);
  Serial.printf("FSR      Raw   Pressure(0-%d)   Share of load\n", FSR_MAX_VALUE);
  for (int i = 0; i < 3; i++) {
    float share = total > 0 ? 100.0 * fsr[i].value / total : 0;
    Serial.printf("%-5s  %5d   %17.0f   %11.0f %%%s\n", fsr[i].name, fsr[i].raw,
                  fsr[i].value, share, fsr[i].full ? "   <-- MAX" : "");
  }
  Serial.println("MPU      AccX    AccY    AccZ (g) |   GyroX   GyroY   GyroZ (deg/s) | Tilt(deg)");
  printMpu(thigh);
  printMpu(shank);
  if (kneeReady()) Serial.printf("Knee angle: %.1f deg", kneeAngle());
  else             Serial.print("Knee angle: needs both MPUs");
  Serial.printf("   Phase: %s   Steps: %d\n", PHASE_NAME[phase], stepCount);
}

void printCsvHeader() {
  Serial.println("time_ms,heel,ball,toe,"
                 "thigh_ax,thigh_ay,thigh_az,thigh_gx,thigh_gy,thigh_gz,"
                 "shank_ax,shank_ay,shank_az,shank_gx,shank_gy,shank_gz,"
                 "knee_deg,phase,steps");
}

void printCsvMpu(Mpu &m) {
  if (m.ok) Serial.printf("%.2f,%.2f,%.2f,%.1f,%.1f,%.1f,", m.ax, m.ay, m.az, m.gx, m.gy, m.gz);
  else      Serial.print(",,,,,,");                // empty cells, not fake zeros
}

void printCsv() {
  Serial.printf("%lu,%.0f,%.0f,%.0f,", millis(), fsr[0].value, fsr[1].value, fsr[2].value);
  printCsvMpu(thigh);
  printCsvMpu(shank);
  if (kneeReady()) Serial.printf("%.1f", kneeAngle());
  Serial.printf(",%d,%d\n", (int)phase, stepCount);
}

// ===================== INTERNET HOTSPOT (only for Gemma AI) =====================
void joinInternet() {
  if (!INTERNET_WIFI_NAME[0]) return;
  Serial.printf("\nJoining \"%s\" for internet...\n", INTERNET_WIFI_NAME);
  WiFi.begin(INTERNET_WIFI_NAME, INTERNET_WIFI_PASSWORD);
  internet = 1;
  joinStart = millis();
}

// Searching for a hotspot disturbs the ESP32's own Wi-Fi, so it stops after 20 seconds.
void checkInternet(unsigned long now) {
  if (internet == 0) return;
  bool joined = WiFi.status() == WL_CONNECTED;
  if (internet != 2 && joined) {
    internet = 2;
    WiFi.AP.enableNAPT(true);            // pass the dashboard's internet traffic on
    Serial.printf("\nInternet joined. On that same hotspot the dashboard is also at http://%s\n",
                  WiFi.localIP().toString().c_str());
  } else if (internet == 2 && !joined) {
    WiFi.AP.enableNAPT(false);
    joinInternet();
  } else if (internet == 1 && now - joinStart > 20000) {
    WiFi.STA.disconnect();
    internet = 3;
    Serial.println("\nCould not join the hotspot. Check its name and password, then send w.");
  }
}

// ===================== COMMANDS (keyboard and dashboard) =====================
void runCommand(char c) {
  if (c == 't') {
    Serial.println("\nSetting pressure to 0, keep the foot lifted...");
    zeroFsr();
    lastRead = millis();
  }
  if (c == 'z') {
    zeroKnee();
    Serial.println("\nKnee angle set to 0");
  }
  if (c == 'r') {
    stepCount = 0;
    haveLanding = false;
    Serial.println("\nStep count restarted");
  }
  if (c == 'c') {
    csvMode = !csvMode;
    Serial.println();
    if (csvMode) printCsvHeader();
  }
  if (c == 'w') joinInternet();
}

void checkCommands() {
  if (Serial.available()) runCommand(Serial.read());
  if (webCommand) {
    char c = webCommand;
    webCommand = 0;
    runCommand(c);
  }
}

// ===================== WI-FI DASHBOARD =====================
// The sensors run on one core of the ESP32 and the web server on the other,
// so an open dashboard does not slow the readings down.

void copyMpu(float *to, Mpu &m) {
  to[0] = m.ax;  to[1] = m.ay;  to[2] = m.az;
  to[3] = m.gx;  to[4] = m.gy;  to[5] = m.gz;
}

void keepSample(unsigned long now) {
  Sample s;
  s.ms = now;
  for (int i = 0; i < 3; i++) s.fsr[i] = fsr[i].value;
  copyMpu(s.thigh, thigh);
  copyMpu(s.shank, shank);
  s.thighOk = thigh.ok;
  s.shankOk = shank.ok;
  s.knee  = kneeAngle();
  s.phase = phase;

  portENTER_CRITICAL(&dataLock);
  s.n = ++sampleCount;
  kept[s.n % KEEP] = s;
  status.steps = stepCount;
  status.tiltThigh = tilt(thigh);
  status.tiltShank = tilt(shank);
  for (int i = 0; i < 3; i++) {
    status.restMv[i] = fsr[i].restMv;
    status.full[i]   = fsr[i].full;
  }
  portEXIT_CRITICAL(&dataLock);
}

int addMpu(char *out, int room, float *v, bool ok) {
  if (!ok) return snprintf(out, room, ",null,null,null,null,null,null");   // not fake zeros
  return snprintf(out, room, ",%.3f,%.3f,%.3f,%.1f,%.1f,%.1f", v[0], v[1], v[2], v[3], v[4], v[5]);
}

// GET /data?since=N : every reading after number N, plus the state of the device
esp_err_t sendData(httpd_req_t *req) {
  char query[40] = "", value[16] = "0", line[320];
  if (httpd_req_get_url_query_str(req, query, sizeof query) == ESP_OK)
    httpd_query_key_value(query, "since", value, sizeof value);
  uint32_t since = strtoul(value, NULL, 10);

  portENTER_CRITICAL(&dataLock);
  uint32_t last = sampleCount;
  Status st = status;
  portEXIT_CRITICAL(&dataLock);

  if (since > last) since = 0;                       // the ESP32 has restarted
  uint32_t first = since + 1;
  if (last >= KEEP && first < last - KEEP + 20) first = last - KEEP + 20;   // the oldest are about to be replaced

  httpd_resp_set_type(req, "application/json");
  httpd_resp_set_hdr(req, "Cache-Control", "no-store");
  httpd_resp_set_hdr(req, "Access-Control-Allow-Origin", "*");

  snprintf(line, sizeof line,
           "{\"boot\":%lu,\"last\":%lu,\"ms\":%lu,\"max\":%d,\"reads\":%.0f,\"steps\":%d,"
           "\"rest\":[%.0f,%.0f,%.0f],\"restLimit\":%.0f,\"full\":[%d,%d,%d],\"mux\":%d,\"net\":%d,",
           (unsigned long)bootId, (unsigned long)last, millis(), FSR_MAX_VALUE, st.readsPerSecond, st.steps,
           st.restMv[0], st.restMv[1], st.restMv[2], REST_LIMIT_MV, st.full[0], st.full[1], st.full[2], muxFound, internet);
  if (httpd_resp_sendstr_chunk(req, line) != ESP_OK) return ESP_FAIL;

  if (st.stepMs > 0) {
    int at = snprintf(line, sizeof line,
             "\"step\":{\"ms\":%d,\"stance\":%.0f,\"contact\":\"%s\",\"peak\":[%.0f,%.0f,%.0f],\"swing\":%.0f",
             st.stepMs, st.stance, st.contact, st.peak[0], st.peak[1], st.peak[2], st.shankSpeed);
    if (st.kneeKnown) at += snprintf(line + at, sizeof line - at, ",\"knee\":[%.0f,%.0f]", st.kneeMin, st.kneeMax);
    snprintf(line + at, sizeof line - at, "},");
    if (httpd_resp_sendstr_chunk(req, line) != ESP_OK) return ESP_FAIL;
  }
  snprintf(line, sizeof line, "\"tilt\":[%.1f,%.1f],\"rows\":[", st.tiltThigh, st.tiltShank);
  if (httpd_resp_sendstr_chunk(req, line) != ESP_OK) return ESP_FAIL;

  // Each row: number, ms, heel, ball, toe, thigh x6, shank x6, knee, phase
  bool comma = false;
  for (uint32_t n = first; n <= last; n++) {
    portENTER_CRITICAL(&dataLock);
    Sample s = kept[n % KEEP];
    portEXIT_CRITICAL(&dataLock);
    if (s.n != n) continue;
    int at = snprintf(line, sizeof line, "%s[%lu,%lu,%.0f,%.0f,%.0f", comma ? "," : "",
                      (unsigned long)s.n, (unsigned long)s.ms, s.fsr[0], s.fsr[1], s.fsr[2]);
    at += addMpu(line + at, sizeof line - at, s.thigh, s.thighOk);
    at += addMpu(line + at, sizeof line - at, s.shank, s.shankOk);
    if (s.thighOk && s.shankOk) at += snprintf(line + at, sizeof line - at, ",%.1f", s.knee);
    else                        at += snprintf(line + at, sizeof line - at, ",null");
    snprintf(line + at, sizeof line - at, ",%d]", s.phase);
    if (httpd_resp_sendstr_chunk(req, line) != ESP_OK) return ESP_FAIL;
    comma = true;
  }
  httpd_resp_sendstr_chunk(req, "]}");
  return httpd_resp_sendstr_chunk(req, NULL);
}

// POST /command?do=t : the dashboard buttons
esp_err_t takeCommand(httpd_req_t *req) {
  char query[24] = "", value[4] = "";
  if (httpd_req_get_url_query_str(req, query, sizeof query) == ESP_OK)
    httpd_query_key_value(query, "do", value, sizeof value);
  httpd_resp_set_hdr(req, "Access-Control-Allow-Origin", "*");
  if (value[0] != 't' && value[0] != 'z' && value[0] != 'r') {
    httpd_resp_set_status(req, "400 Bad Request");
    return httpd_resp_sendstr(req, "Use t, z or r");
  }
  webCommand = value[0];                             // the sensor loop runs it
  return httpd_resp_sendstr(req, "ok");
}

// Everything else: the web page and its files, stored in web_files.h
esp_err_t sendPage(httpd_req_t *req) {
  const char *query = strchr(req->uri, '?');
  size_t length = query ? query - req->uri : strlen(req->uri);
  for (const WebFile &f : WEB_FILES) {
    bool match = strlen(f.path) == length && strncmp(f.path, req->uri, length) == 0;
    if (!match && !(length == 1 && strcmp(f.path, "/index.html") == 0)) continue;
    httpd_resp_set_type(req, f.type);
    if (f.gzip) httpd_resp_set_hdr(req, "Content-Encoding", "gzip");
    httpd_resp_set_hdr(req, "Cache-Control", "no-cache");
    return httpd_resp_send(req, (const char *)f.data, f.size);
  }
  httpd_resp_set_status(req, "404 Not Found");
  return httpd_resp_sendstr(req, "Not found");
}

void startDashboard() {
  bootId = esp_random();
  bool wantInternet = INTERNET_WIFI_NAME[0] != 0;
  WiFi.mode(wantInternet ? WIFI_AP_STA : WIFI_AP);
  if (wantInternet) {
    WiFi.setAutoReconnect(false);                    // checkInternet() does this
    IPAddress self(192, 168, 4, 1);
    WiFi.softAPConfig(self, self, IPAddress(255, 255, 255, 0), IPAddress(192, 168, 4, 2), IPAddress(8, 8, 8, 8));
  }
  if (!WiFi.softAP(WIFI_NAME, WIFI_PASSWORD)) {
    Serial.println("Wi-Fi could not start. The password must have at least 8 characters.");
    return;
  }
  httpd_config_t config = HTTPD_DEFAULT_CONFIG();
  config.core_id          = 0;                       // the sensor loop uses core 1
  config.stack_size       = 8192;
  config.lru_purge_enable = true;                    // drop the oldest connection when full
  config.uri_match_fn     = httpd_uri_match_wildcard;
  httpd_handle_t server = NULL;
  if (httpd_start(&server, &config) != ESP_OK) {
    Serial.println("The web server could not start.");
    return;
  }
  httpd_uri_t data = {}, command = {}, page = {};
  data.uri    = "/data";     data.method    = HTTP_GET;   data.handler    = sendData;
  command.uri = "/command";  command.method = HTTP_POST;  command.handler = takeCommand;
  page.uri    = "/*";        page.method    = HTTP_GET;   page.handler    = sendPage;
  httpd_register_uri_handler(server, &data);
  httpd_register_uri_handler(server, &command);
  httpd_register_uri_handler(server, &page);
  Serial.printf("Dashboard: join Wi-Fi \"%s\" (password %s), then open http://%s\n",
                WIFI_NAME, WIFI_PASSWORD, WiFi.softAPIP().toString().c_str());
}

// ===================== SETUP =====================
void setup() {
  Serial.setTxBufferSize(2048);          // printing will not slow the readings
  Serial.begin(115200);
  delay(1000);
  Serial.println("\nGenu Lead AI starting...");

  analogReadResolution(12);
  for (int i = 0; i < 3; i++) analogSetPinAttenuation(fsr[i].pin, ADC_11db);

  Wire.begin(SDA_PIN, SCL_PIN);
  Wire.setClock(100000);
  Wire.setTimeOut(20);

  muxFound = devicePresent(MUX_ADDRESS);
  if (muxFound) {
    Serial.println("TCA9548A multiplexer found");
    scanChannels();
  } else {
    Serial.println("No multiplexer, using addresses 0x68 and 0x69");
  }
  Serial.printf("  Thigh MPU6050: %s\n", startMpu(thigh) ? "OK" : "NOT FOUND");
  Serial.printf("  Shank MPU6050: %s\n", startMpu(shank) ? "OK" : "NOT FOUND");

  startDashboard();
  joinInternet();                        // before the zero levels are measured, so they
                                         // include any noise the Wi-Fi adds

  Serial.println("Calibrating: keep the leg still and the foot OFF the sensors...");
  calibrateGyro(thigh);
  calibrateGyro(shank);
  zeroFsr();
  zeroKnee();

  Serial.println("Ready. Stand straight and send z, then walk.");
  lastRead = lastPrint = lastKeep = rateStart = millis();
}

// ===================== LOOP =====================
void loop() {
  unsigned long now = millis();

  if (now - lastRead >= READ_EVERY_MS) {
    float dt = (now - lastRead) / 1000.0;
    lastRead = now;
    updateMpu(thigh, dt);
    updateMpu(shank, dt);
    for (int i = 0; i < 3; i++) updateFsr(fsr[i]);
    updateGait(now);
    rateReads++;
    if (now - lastKeep >= SEND_EVERY_MS) {
      lastKeep = now;
      keepSample(now);
    }
    if (now - rateStart >= 2000) {       // how often the sensors were really read
      float rate = rateReads * 1000.0 / (now - rateStart);
      portENTER_CRITICAL(&dataLock);
      status.readsPerSecond = rate;
      portEXIT_CRITICAL(&dataLock);
      rateReads = 0;
      rateStart = now;
    }
  }

  // If an MPU wire came loose, try that MPU again every 3 seconds
  if (now - lastRetry >= 3000) {
    lastRetry = now;
    if (!thigh.ok && startMpu(thigh)) Serial.println("\nThigh MPU is back. Stand straight and send z.");
    if (!shank.ok && startMpu(shank)) Serial.println("\nShank MPU is back. Stand straight and send z.");
  }

  if (now - lastPrint >= (csvMode ? CSV_EVERY_MS : TABLE_EVERY_MS)) {
    lastPrint = now;
    if (csvMode) printCsv();
    else         printTable();
  }

  checkInternet(now);
  checkCommands();
}
