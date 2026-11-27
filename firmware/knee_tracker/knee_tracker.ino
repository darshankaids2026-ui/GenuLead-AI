/*
 * Knee / Ligament Health Tracker - ESP32
 * 2x MPU6050 (thigh + shank) via TCA9548A mux + 3x FSR (heel, ball, toe)
 *
 * Serial Monitor / Plotter @ 115200 baud
 *
 * Serial commands (type in Serial Monitor and press Enter):
 *   t  -> re-tare FSRs (keep foot OFF the sensors)
 *   v  -> switch VIEW (slow readable table) / PLOT (fast single line)
 *   r  -> reset peak pressure values
 *   z  -> re-zero knee angle (stand straight, keep still)
 *   d  -> re-run I2C diagnostics
 *   p  -> pause / resume the data stream (to read messages)
 *   c  -> show cloud (WiFi / Supabase) status
 *
 * CLOUD (default CLOUD_TARGET 2): samples are taken at 50 Hz and uploaded in
 * ~1 s BATCHES to the Supabase table "sensor_batches" (run
 * supabase/migrations/20261127_001_gait_pipeline.sql first). One row per batch:
 *   {device_id, seq, recorded_at, t0_ms, sample_hz, n, thigh_ok, shank_ok,
 *    fsr_sat:[h,b,t], dropped, samples:[[t_ms, heel, ball, toe,
 *      thigh ax ay az gx gy gz, shank ax ay az gx gy gz], ...]}
 * heel/ball/toe = untared FSR force estimate (N); the app applies its own
 * calibration (zero offset + body-weight reference). Gyro = bias-removed deg/s.
 * Fill in WiFi + key below.
 *
 * SINGLE-MPU MODE: if only one MPU6050 responds, it is treated as the SHANK
 * sensor and its values are shown in BOTH the Thigh and Shank rows.
 * Knee angle is then estimated from the shank tilt alone (approximate).
 *
 * Output line:
 *   Heel,Ball,Toe            -> force (N) and pressure (kPa)
 *   ThighAX/AY/AZ            -> thigh accelerometer X/Y/Z  (g)
 *   ThighGX/GY/GZ            -> thigh gyroscope X/Y/Z      (deg/s)
 *   ShankAX/AY/AZ, ShankGX/GY/GZ -> same for shank
 *   Knee                     -> knee flexion angle (deg)
 */

#include <Wire.h>
#include <math.h>
#include <WiFi.h>
#include <HTTPClient.h>
#include <WiFiClientSecure.h>
#include <time.h>
#include <sys/time.h>

// ======================= PINS (edit to match your wiring) ===================
#define I2C_SDA       21
#define I2C_SCL       22
#define TCA_ADDR      0x70     // A0,A1,A2 all to GND -> 0x70
#define I2C_CLOCK_HZ  50000    // slow & reliable for long wires to the shank

// Use ADC1 pins only (32-39). ADC2 pins stop working when WiFi is on.
#define FSR_HEEL_PIN  34
#define FSR_BALL_PIN  35
#define FSR_TOE_PIN   32

// Mux channels for the MPUs. -1 = auto-detect (lower channel = thigh, next = shank)
// Once 'd' shows which channel each sensor is on, you can fix them here.
int THIGH_CH = -1;
int SHANK_CH = -1;

// When only ONE MPU works:
const bool SINGLE_MPU_ON_SHANK = true;  // the working sensor is on the shank
const bool MIRROR_SINGLE_MPU   = true;  // show its values in both Thigh and Shank rows

// ======================= FSR -> FORCE / PRESSURE ============================
// Wiring assumed: 3.3V -> FSR -> ADC pin -> R_FIXED -> GND
//   R_FIXED = 10k : good sensitivity, saturates early under body weight
//   R_FIXED = 4.7k or 5k (two 10k in parallel) : more range for standing/walking
const float VCC_MV          = 3300.0;  // supply to the FSRs (mV)
const float R_FIXED_OHM     = 10000.0; // value of the pull-down resistor you used
// FSR402 (round 0.5") active area: 14.7 mm diameter -> 1.70e-4 m^2
// For square FSR406 use 0.038*0.038 = 1.44e-3
const float FSR_AREA_M2     = 1.70e-4;

// SENSITIVITY / CALIBRATION
float FSR_FORCE_GAIN   = 1.0;   // multiply force: >1 more sensitive, <1 less sensitive
float FSR_DEADBAND_N   = 0.5;   // forces below this (Newtons) read as 0 (kills noise)
const int   FSR_OVERSAMPLE = 8;  // ADC reads averaged per sample (kept low so the loop runs > 50 Hz)
const float FSR_SMOOTH     = 0.15;// EMA smoothing 0..1 (lower = smoother, slower)

// ======================= MPU / ANGLE SETTINGS ==============================
// Assumes MPU mounted on the front of the leg, X axis pointing along the leg,
// Y axis sideways (knee bends around Y). Change if your mounting differs.
const float COMP_ALPHA = 0.98;   // complementary filter weight on gyro
const int   GYRO_CAL_SAMPLES = 1000;   // more samples = more accurate zero

// NOISE CONTROL (raise these if values still jitter when the board is still)
const uint8_t MPU_DLPF       = 0x05;   // on-chip low-pass: 0x03=44Hz 0x04=21Hz 0x05=10Hz 0x06=5Hz
const float   GYRO_DEADBAND  = 1.5;    // deg/s: smaller rotation is treated as 0 (still)
const float   ACC_DEADBAND   = 0.02;   // g: changes smaller than this are ignored
const float   MPU_SMOOTH     = 0.2;    // EMA 0..1 (lower = smoother, slower)

// Output modes (send 'v' to switch)
//   VIEW mode : readable block every 500 ms (for checking values by eye)
//   PLOT mode : one line every 50 ms (for Serial Plotter / sending to app)
bool viewMode = true;
const uint32_t VIEW_INTERVAL_MS = 500;
const uint32_t PLOT_INTERVAL_MS = 50;

// ======================= CLOUD (SUPABASE) ==================================
#define ENABLE_CLOUD 1                      // 0 = no WiFi, Serial only
// Where to send:
//   2 = Supabase "sensor_batches" (50 Hz, 1 s batches)  <- used by the Flutter app (default)
//   1 = OsteoCare FastAPI backend (/api/ingest, 5 Hz rows -> reports)
//   0 = Supabase "sensor_readings" directly (old 5 Hz rows)
#define CLOUD_TARGET 2
const char* BACKEND_URL    = "https://osteocare-api.onrender.com";
const char* DEVICE_KEY     = "PASTE_DEVICE_KEY_FROM_MANAGE_PAGE";  // oc_... from /manage
const char* WIFI_SSID      = "YOUR_WIFI_NAME";      // 2.4 GHz WiFi or phone hotspot
const char* WIFI_PASSWORD  = "YOUR_WIFI_PASSWORD";
const char* SUPABASE_URL   = "https://nyroexkfqcgvwzyzkpaq.supabase.co";
const char* SUPABASE_KEY   = "PASTE_PUBLISHABLE_OR_ANON_KEY_HERE";  // NEVER the secret/service_role key
const char* SUPABASE_TABLE = "sensor_readings";
const char* DEVICE_ID      = "esp32-leg-01";
const uint32_t CLOUD_SAMPLE_MS = 200;   // one row every 200 ms  (5 rows per second)
const int      CLOUD_BATCH     = 10;    // rows per upload       (one upload every ~2 s)
// CLOUD_TARGET 2 (batched high-rate stream)
const uint32_t SAMPLE_PERIOD_US = 20000; // 50 Hz
const uint32_t BATCH_MS         = 1000;  // upload one batch per second
const int      BATCH_MAX        = 100;   // samples per upload at most (catch-up after a slow POST)
const int      SAMPLE_QUEUE_LEN = 400;   // ~8 s of buffering while WiFi is slow
const char*    BATCH_TABLE      = "sensor_batches";

// ======================= MPU6050 REGISTERS =================================
#define MPU_PWR_MGMT_1   0x6B
#define MPU_CONFIG       0x1A
#define MPU_GYRO_CONFIG  0x1B
#define MPU_ACCEL_CONFIG 0x1C
#define MPU_ACCEL_XOUT_H 0x3B
#define MPU_WHO_AM_I     0x75

struct Mpu {
  const char* name;
  int   ch   = -1;
  uint8_t addr = 0x68;
  bool  ok   = false;
  float ax = 0, ay = 0, az = 0;     // g        (filtered, shown)
  float gx = 0, gy = 0, gz = 0;     // deg/s    (filtered, bias removed, shown)
  float rgx = 0, rgy = 0, rgz = 0;  // deg/s    raw minus bias (for angle math)
  bool  primed = false;             // first sample seeds the filters
  float biasX = 0, biasY = 0, biasZ = 0;
  float angle = 0;                  // deg, filtered segment angle
  float zero  = 0;                  // standing reference
  uint16_t errCount = 0;
};

struct Fsr {
  const char* name;
  int   pin;
  float zeroN   = 0;     // force reading with nothing on it (tare)
  float mV      = 0;     // last pin voltage
  float rOhm    = 0;     // last FSR resistance
  float forceN  = 0;     // filtered force, Newtons
  float rawN    = 0;     // untared, unfiltered force estimate (sent in batches)
  float kPa     = 0;     // pressure, kilopascal
  float peakKPa = 0;     // highest pressure since last reset
};

Mpu thigh{"Thigh"};
Mpu shank{"Shank"};
Fsr fsrs[3] = {
  {"Heel", FSR_HEEL_PIN},
  {"Ball", FSR_BALL_PIN},
  {"Toe",  FSR_TOE_PIN}
};

uint32_t lastMicros = 0;
uint32_t lastPrint  = 0;
uint32_t lastRetry  = 0;
uint32_t lastWarn   = 0;
uint32_t lastCloud  = 0;
uint32_t lastSampleUs = 0;
bool     streaming  = true;

// ============================================================================
//                              I2C / MUX HELPERS
// ============================================================================
#define CH_DIRECT 99           // MPU wired straight to ESP32 (no mux)
bool muxPresent = false;

// Frees the bus if an MPU is holding SDA low (happens after a reset mid-read)
void i2cBusRecover() {
  pinMode(I2C_SDA, INPUT_PULLUP);
  pinMode(I2C_SCL, INPUT_PULLUP);
  delay(5);
  if (digitalRead(I2C_SDA) == LOW) {
    Serial.println(F("I2C bus stuck (SDA low) - recovering..."));
    pinMode(I2C_SCL, OUTPUT);
    for (int i = 0; i < 16 && digitalRead(I2C_SDA) == LOW; i++) {
      digitalWrite(I2C_SCL, LOW);  delayMicroseconds(10);
      digitalWrite(I2C_SCL, HIGH); delayMicroseconds(10);
    }
    pinMode(I2C_SCL, INPUT_PULLUP);
    Serial.println(digitalRead(I2C_SDA) == HIGH ? F("  bus freed") : F("  SDA STILL LOW -> check SDA wiring / short to GND"));
  }
  if (digitalRead(I2C_SCL) == LOW)
    Serial.println(F("  SCL is LOW -> SCL wire shorted or a device is powered off"));
}

bool tcaSelect(int ch) {
  if (ch == CH_DIRECT) {                 // direct device: just close the mux
    if (muxPresent) { Wire.beginTransmission(TCA_ADDR); Wire.write(0); Wire.endTransmission(); }
    return true;
  }
  if (!muxPresent) return false;
  Wire.beginTransmission(TCA_ADDR);
  Wire.write(ch < 0 ? 0 : (1 << ch));   // ch < 0 -> disable all channels
  return Wire.endTransmission() == 0;
}

bool i2cPresent(uint8_t addr) {
  Wire.beginTransmission(addr);
  return Wire.endTransmission() == 0;
}

bool mpuWrite(uint8_t addr, uint8_t reg, uint8_t val) {
  Wire.beginTransmission(addr);
  Wire.write(reg);
  Wire.write(val);
  return Wire.endTransmission() == 0;
}

bool mpuReadBytes(uint8_t addr, uint8_t reg, uint8_t* buf, uint8_t len) {
  Wire.beginTransmission(addr);
  Wire.write(reg);
  if (Wire.endTransmission(false) != 0) return false;   // repeated start
  if (Wire.requestFrom((int)addr, (int)len) != len) return false;
  for (uint8_t i = 0; i < len; i++) buf[i] = Wire.read();
  return true;
}

// ============================================================================
//                                 DIAGNOSTICS
// ============================================================================
// Scans the bus + every mux channel. verbose=true prints a full report.
// Returns number of MPUs found. Fills foundCh/foundAddr.
int foundCh[10]; uint8_t foundAddr[10]; int foundN = 0;

int scanMpus(bool verbose) {
  foundN = 0;
  muxPresent = true;                       // allow probing the mux
  bool muxFound = i2cPresent(TCA_ADDR);
  muxPresent = muxFound;

  if (verbose) {
    Serial.printf("SDA=%d SCL=%d  clock=%lu Hz\n", I2C_SDA, I2C_SCL, (unsigned long)I2C_CLOCK_HZ);
    Serial.printf("TCA9548A at 0x%02X: %s\n", TCA_ADDR, muxFound ? "FOUND" : "NOT FOUND");
    if (!muxFound) {
      for (uint8_t x = 0x70; x <= 0x77; x++)
        if (i2cPresent(x)) Serial.printf("  -> something answers at 0x%02X (set TCA_ADDR to this)\n", x);
      Serial.println(F("  Check: mux VIN->3.3V, GND, SDA/SCL, RST pin tied to 3.3V, A0-A2 to GND"));
    }
  }

  // Main bus with all mux channels closed
  if (muxFound) tcaSelect(-1);
  if (verbose) Serial.print(F("Main bus (mux closed): "));
  int mainCount = 0;
  for (uint8_t x = (verbose ? 1 : 0x68); x < (verbose ? 127 : 0x6A); x++) {
    if (!i2cPresent(x)) continue;
    mainCount++;
    if (verbose) Serial.printf("0x%02X ", x);
    if ((x == 0x68 || x == 0x69) && foundN < 10) { foundCh[foundN] = CH_DIRECT; foundAddr[foundN] = x; foundN++; }
  }
  if (verbose) Serial.println(mainCount ? "" : "NONE -> check 3.3V/GND and SDA/SCL");

  // Every mux channel: list EVERYTHING that answers
  if (muxFound) {
    for (int ch = 0; ch < 8; ch++) {
      if (!tcaSelect(ch)) continue;
      if (verbose) Serial.printf("  Channel %d: ", ch);
      int cnt = 0;
      for (uint8_t x = (verbose ? 1 : 0x68); x < (verbose ? 127 : 0x6A); x++) {
        if (x == TCA_ADDR) continue;
        if (!i2cPresent(x)) continue;
        // skip devices that are really on the main bus (seen with mux closed)
        bool onMain = false;
        for (int i = 0; i < foundN; i++) if (foundCh[i] == CH_DIRECT && foundAddr[i] == x) onMain = true;
        if (onMain) continue;
        cnt++;
        if (x == 0x68 || x == 0x69) {
          uint8_t who = 0;
          mpuReadBytes(x, MPU_WHO_AM_I, &who, 1);
          if (verbose) Serial.printf("MPU@0x%02X (WHO_AM_I=0x%02X) ", x, who);
          if (foundN < 10) { foundCh[foundN] = ch; foundAddr[foundN] = x; foundN++; }
        } else if (verbose) {
          Serial.printf("0x%02X ", x);
        }
      }
      if (verbose) Serial.println(cnt ? "" : "empty");
    }
    tcaSelect(-1);
  }
  return foundN;
}

bool isUsedBy(const Mpu& m, int ch, uint8_t addr) {
  return m.ch == ch && m.addr == addr;
}

// Give an MPU a found device that the other MPU isn't already using
void assignMpu(Mpu& m, const Mpu& other, int forcedCh) {
  m.ch = -1;
  for (int i = 0; i < foundN; i++) {
    if (forcedCh >= 0 && foundCh[i] != forcedCh) continue;
    if (isUsedBy(other, foundCh[i], foundAddr[i])) continue;
    m.ch = foundCh[i]; m.addr = foundAddr[i];
    return;
  }
}

// Assign found sensors to thigh/shank. With one sensor -> it is the shank.
void assignAll() {
  thigh.ch = -1; shank.ch = -1;
  thigh.ok = false; shank.ok = false;     // must be re-initialised after reassignment
  if (foundN == 1 && THIGH_CH < 0 && SHANK_CH < 0) {
    Mpu& m = SINGLE_MPU_ON_SHANK ? shank : thigh;
    m.ch = foundCh[0]; m.addr = foundAddr[0];
    return;
  }
  assignMpu(thigh, shank, THIGH_CH);
  assignMpu(shank, thigh, SHANK_CH);
}

void printAssignment(const Mpu& m) {
  if (m.ch < 0)               Serial.printf("%s -> NOT FOUND\n", m.name);
  else if (m.ch == CH_DIRECT) Serial.printf("%s -> direct on bus, addr 0x%02X\n", m.name, m.addr);
  else                        Serial.printf("%s -> mux channel %d, addr 0x%02X\n", m.name, m.ch, m.addr);
}

void runDiagnostics() {
  Serial.println(F("\n================ I2C DIAGNOSTICS ================"));
  int n = scanMpus(true);
  Serial.printf("MPU6050s found: %d (need 2)\n", n);
  assignAll();
  printAssignment(thigh);
  printAssignment(shank);
  if (n == 1) {
    Serial.println(F("\nOnly ONE MPU found -> SINGLE-MPU MODE (Thigh row mirrors Shank)."));
    Serial.println(F("To get the 2nd MPU working check its VCC/GND, SDA->SDx, SCL->SCx on the mux,"));
    Serial.println(F("solder joints, or swap modules to see if the chip itself is dead."));
  } else if (n == 0) {
    Serial.println(F("\nNO MPU found. Check mux power/wiring and MPU VCC/GND/SDA/SCL."));
  }
  Serial.println(F("=================================================\n"));
}

// ============================================================================
//                                   MPU6050
// ============================================================================
bool mpuInit(Mpu& m) {
  m.ok = false;
  if (m.ch < 0 || !tcaSelect(m.ch)) return false;
  bool ok = mpuWrite(m.addr, MPU_PWR_MGMT_1, 0x00);  // wake up (no reset - clones dislike it)
  delay(50);
  ok &= mpuWrite(m.addr, MPU_CONFIG,       MPU_DLPF); // on-chip low-pass filter
  ok &= mpuWrite(m.addr, MPU_GYRO_CONFIG,  0x00);    // +-250 deg/s
  ok &= mpuWrite(m.addr, MPU_ACCEL_CONFIG, 0x00);    // +-2 g
  m.ok = ok;
  m.errCount = 0;
  m.primed = false;
  if (ok) {                                          // verify with a real read
    delay(20);
    uint8_t b[6];
    ok = mpuReadBytes(m.addr, MPU_ACCEL_XOUT_H, b, 6);
    if (ok && (b[0] | b[1] | b[2] | b[3] | b[4] | b[5]) == 0) {
      Serial.printf("%s returns all-zero data -> chip asleep or faulty\n", m.name);
      ok = false;
    }
    m.ok = ok;
  }
  Serial.printf("%s MPU init: %s\n", m.name, ok ? "OK" : "FAILED");
  return ok;
}

bool mpuRead(Mpu& m) {
  if (!m.ok) return false;
  uint8_t b[14];
  if (!tcaSelect(m.ch) || !mpuReadBytes(m.addr, MPU_ACCEL_XOUT_H, b, 14)) {
    if (++m.errCount > 20) m.ok = false;   // will be re-initialised later
    return false;
  }
  m.errCount = 0;
  int16_t rax = (b[0] << 8) | b[1];
  int16_t ray = (b[2] << 8) | b[3];
  int16_t raz = (b[4] << 8) | b[5];
  int16_t rgx = (b[8] << 8) | b[9];
  int16_t rgy = (b[10] << 8) | b[11];
  int16_t rgz = (b[12] << 8) | b[13];

  float ax = rax / 16384.0f;             // +-2 g
  float ay = ray / 16384.0f;
  float az = raz / 16384.0f;
  m.rgx = rgx / 131.0f - m.biasX;        // +-250 deg/s
  m.rgy = rgy / 131.0f - m.biasY;
  m.rgz = rgz / 131.0f - m.biasZ;

  if (!m.primed) {                       // seed filters with first reading
    m.ax = ax; m.ay = ay; m.az = az; m.gx = m.gy = m.gz = 0; m.primed = true;
    return true;
  }
  // Accel: smooth, then ignore tiny changes (hold value when still)
  auto accFilt = [](float cur, float in) {
    float f = MPU_SMOOTH * in + (1.0f - MPU_SMOOTH) * cur;
    return (fabsf(f - cur) < ACC_DEADBAND * MPU_SMOOTH) ? cur : f;
  };
  m.ax = accFilt(m.ax, ax);
  m.ay = accFilt(m.ay, ay);
  m.az = accFilt(m.az, az);
  // Gyro: deadband (still = 0), then smooth
  auto gyroFilt = [](float cur, float in) {
    if (fabsf(in) < GYRO_DEADBAND) in = 0;
    float f = MPU_SMOOTH * in + (1.0f - MPU_SMOOTH) * cur;
    return (fabsf(f) < 0.05f) ? 0.0f : f;
  };
  m.gx = gyroFilt(m.gx, m.rgx);
  m.gy = gyroFilt(m.gy, m.rgy);
  m.gz = gyroFilt(m.gz, m.rgz);
  return true;
}

void mpuCalibrateGyro(Mpu& m) {
  if (!m.ok) return;
  for (int attempt = 0; attempt < 3; attempt++) {
    float sx = 0, sy = 0, sz = 0, sq = 0; int good = 0;
    m.biasX = m.biasY = m.biasZ = 0;
    for (int i = 0; i < GYRO_CAL_SAMPLES; i++) {
      if (mpuRead(m)) {
        sx += m.rgx; sy += m.rgy; sz += m.rgz;
        sq += m.rgx * m.rgx + m.rgy * m.rgy + m.rgz * m.rgz;
        good++;
      }
      delay(2);
    }
    if (good == 0) return;
    float mx = sx / good, my = sy / good, mz = sz / good;
    float spread = sqrtf(fmaxf(0, sq / good - (mx * mx + my * my + mz * mz)));
    m.biasX = mx; m.biasY = my; m.biasZ = mz;
    m.gx = m.gy = m.gz = 0;
    Serial.printf("%s gyro bias: X=%.2f Y=%.2f Z=%.2f  noise=%.2f deg/s\n",
                  m.name, mx, my, mz, spread);
    if (spread < 2.0f) return;              // board was still -> good calibration
    Serial.printf("  %s moved during calibration - keep it STILL, retrying...\n", m.name);
    delay(1000);
  }
}

float accelAngle(const Mpu& m) {
  // Segment tilt in the sagittal plane (rotation about Y axis)
  return atan2f(m.az, m.ax) * 180.0f / PI;
}

void mpuUpdateAngle(Mpu& m, float dt) {
  if (!m.ok) return;
  float acc = accelAngle(m);
  m.angle = COMP_ALPHA * (m.angle + m.rgy * dt) + (1.0f - COMP_ALPHA) * acc;
}

void zeroAngles() {
  Serial.println(F("Zeroing angles - stand straight and still..."));
  for (Mpu* m : {&thigh, &shank}) {
    if (!m->ok) continue;
    float s = 0; int good = 0;
    for (int i = 0; i < 100; i++) { if (mpuRead(*m)) { s += accelAngle(*m); good++; } delay(5); }
    if (good) { m->angle = s / good; m->zero = m->angle; }
  }
  Serial.println(F("Angles zeroed."));
}

// ============================================================================
//                                     FSR
// ============================================================================
// Average many readings, returned in millivolts (ESP32 factory-calibrated ADC)
float fsrReadMilliVolts(int pin) {
  uint32_t sum = 0;
  for (int i = 0; i < FSR_OVERSAMPLE; i++) sum += analogReadMilliVolts(pin);
  return (float)sum / FSR_OVERSAMPLE;
}

// Voltage divider -> FSR resistance (ohms)
float fsrResistance(float mV) {
  if (mV < 5) return 1e9;                         // basically open (no touch)
  if (mV >= VCC_MV - 1) mV = VCC_MV - 1;
  return R_FIXED_OHM * (VCC_MV - mV) / mV;
}

// FSR resistance -> force (Newtons). Interlink FSR 402 force curve:
// conductance (micro-siemens) is roughly proportional to force.
float fsrForceFromR(float rOhm) {
  float g = 1e6f / rOhm;                          // conductance in uS
  if (g <= 1000.0f) return g / 80.0f;             // light loads  (< ~12 N)
  return (g - 1000.0f) / 30.0f + 12.5f;           // heavier loads
}

float fsrRawForce(Fsr& f) {
  f.mV   = fsrReadMilliVolts(f.pin);
  f.rOhm = fsrResistance(f.mV);
  f.rawN = fsrForceFromR(f.rOhm) * FSR_FORCE_GAIN;
  return f.rawN / FSR_FORCE_GAIN;
}

bool fsrSaturated(const Fsr& f) { return f.mV > 3050; }   // ESP32 ADC tops out ~3.1 V

void fsrTare() {
  Serial.println(F("Taring FSRs - keep foot OFF the sensors..."));
  delay(1000);
  for (Fsr& f : fsrs) {
    float s = 0;
    for (int i = 0; i < 50; i++) { s += fsrRawForce(f); delay(5); }
    f.zeroN = s / 50.0f;
    f.forceN = 0; f.kPa = 0; f.peakKPa = 0;
    Serial.printf("  %-4s no-load: %.0f mV, offset %.2f N\n", f.name, f.mV, f.zeroN);
    if (f.mV > 1000)
      Serial.printf("  WARNING: %s shows %.0f mV with nothing on it -> check its pull-down resistor to GND\n",
                    f.name, f.mV);
  }
}

void fsrUpdate() {
  for (Fsr& f : fsrs) {
    float n = (fsrRawForce(f) - f.zeroN) * FSR_FORCE_GAIN;
    if (n < FSR_DEADBAND_N) n = 0;
    f.forceN = FSR_SMOOTH * n + (1.0f - FSR_SMOOTH) * f.forceN;
    f.kPa    = f.forceN / FSR_AREA_M2 / 1000.0f;
    if (f.kPa > f.peakKPa) f.peakKPa = f.kPa;
  }
}

// ============================================================================
//                              CLOUD UPLOAD (core 0)
// ============================================================================
struct Row {
  char  ts[32];                 // ISO time, empty if clock not synced yet
  uint32_t ms;                  // millis() when taken (backend uses age_ms)
  uint16_t heelAdc, ballAdc, toeAdc;   // raw 0-4095 for the backend
  float heelKpa, ballKpa, toeKpa, heelN, ballN, toeN;
  float t[6], sh[6];            // ax ay az gx gy gz
  float knee;
  bool  single;
};

QueueHandle_t rowQueue = nullptr;
volatile uint32_t rowsSent = 0, rowsDropped = 0;
volatile int      lastHttpCode = 0;
volatile bool     wifiUp = false;

void makeTimestamp(char* out, size_t n) {
  struct timeval tv; gettimeofday(&tv, nullptr);
  if (tv.tv_sec < 1700000000) { out[0] = 0; return; }   // NTP not synced yet
  struct tm tmv; gmtime_r(&tv.tv_sec, &tmv);
  snprintf(out, n, "%04d-%02d-%02dT%02d:%02d:%02d.%03ldZ",
           tmv.tm_year + 1900, tmv.tm_mon + 1, tmv.tm_mday,
           tmv.tm_hour, tmv.tm_min, tmv.tm_sec, (long)(tv.tv_usec / 1000));
}

void appendRowJson(String& body, const Row& r) {
  char buf[640];
  int n = snprintf(buf, sizeof(buf),
    "{%s%s%s\"device_id\":\"%s\","
    "\"heel_kpa\":%.1f,\"ball_kpa\":%.1f,\"toe_kpa\":%.1f,"
    "\"heel_n\":%.2f,\"ball_n\":%.2f,\"toe_n\":%.2f,"
    "\"thigh_ax\":%.3f,\"thigh_ay\":%.3f,\"thigh_az\":%.3f,"
    "\"thigh_gx\":%.2f,\"thigh_gy\":%.2f,\"thigh_gz\":%.2f,"
    "\"shank_ax\":%.3f,\"shank_ay\":%.3f,\"shank_az\":%.3f,"
    "\"shank_gx\":%.2f,\"shank_gy\":%.2f,\"shank_gz\":%.2f,"
    "\"knee_angle\":%.1f,\"single_mpu\":%s}",
    r.ts[0] ? "\"recorded_at\":\"" : "", r.ts, r.ts[0] ? "\"," : "", DEVICE_ID,
    r.heelKpa, r.ballKpa, r.toeKpa, r.heelN, r.ballN, r.toeN,
    r.t[0], r.t[1], r.t[2], r.t[3], r.t[4], r.t[5],
    r.sh[0], r.sh[1], r.sh[2], r.sh[3], r.sh[4], r.sh[5],
    r.knee, r.single ? "true" : "false");
  if (n > 0) body += buf;
}

// Backend format: one sample of {"readings":[...]} (raw ADC + motion)
void appendBackendJson(String& body, const Row& r) {
  uint32_t age = millis() - r.ms;
  if (age > 600000) age = 600000;
  char buf[600];
  int n = snprintf(buf, sizeof(buf),
    "{\"heel\":%u,\"ball\":%u,\"toe\":%u,\"age_ms\":%lu,"
    "\"thigh_ax\":%.3f,\"thigh_ay\":%.3f,\"thigh_az\":%.3f,"
    "\"thigh_gx\":%.2f,\"thigh_gy\":%.2f,\"thigh_gz\":%.2f,"
    "\"shank_ax\":%.3f,\"shank_ay\":%.3f,\"shank_az\":%.3f,"
    "\"shank_gx\":%.2f,\"shank_gy\":%.2f,\"shank_gz\":%.2f,"
    "\"knee_angle\":%.1f,\"single_mpu\":%s}",
    r.heelAdc, r.ballAdc, r.toeAdc, (unsigned long)age,
    r.t[0], r.t[1], r.t[2], r.t[3], r.t[4], r.t[5],
    r.sh[0], r.sh[1], r.sh[2], r.sh[3], r.sh[4], r.sh[5],
    r.knee, r.single ? "true" : "false");
  if (n > 0) body += buf;
}

void cloudTask(void*) {
  WiFi.mode(WIFI_STA);
  WiFi.setAutoReconnect(true);
  WiFi.begin(WIFI_SSID, WIFI_PASSWORD);
  configTime(0, 0, "pool.ntp.org", "time.google.com");   // UTC clock for timestamps

  WiFiClientSecure client;
  client.setInsecure();              // prototype: skip certificate check
#if CLOUD_TARGET == 1
  String url = String(BACKEND_URL) + "/api/ingest";
#else
  String url = String(SUPABASE_URL) + "/rest/v1/" + SUPABASE_TABLE;
#endif
  Row batch[CLOUD_BATCH];
  uint32_t lastBegin = millis();
  int lastPrintedCode = 0;

  for (;;) {
    wifiUp = (WiFi.status() == WL_CONNECTED);
    if (!wifiUp) {
      if (millis() - lastBegin > 15000) {          // kick WiFi if stuck
        lastBegin = millis();
        WiFi.disconnect(); WiFi.begin(WIFI_SSID, WIFI_PASSWORD);
      }
      vTaskDelay(pdMS_TO_TICKS(500));
      continue;
    }

    // Collect a batch (wait for the first row, then gather the rest)
    if (xQueueReceive(rowQueue, &batch[0], pdMS_TO_TICKS(3000)) != pdTRUE) continue;
    int n = 1;
    while (n < CLOUD_BATCH &&
           xQueueReceive(rowQueue, &batch[n], pdMS_TO_TICKS(CLOUD_SAMPLE_MS * 2)) == pdTRUE) n++;

    String body; body.reserve(n * 560 + 20);
#if CLOUD_TARGET == 1
    body += "{\"readings\":[";
    for (int i = 0; i < n; i++) { if (i) body += ","; appendBackendJson(body, batch[i]); }
    body += "]}";
#else
    body += "[";
    for (int i = 0; i < n; i++) { if (i) body += ","; appendRowJson(body, batch[i]); }
    body += "]";
#endif

    HTTPClient http;
    http.setTimeout(20000);            // Render free plan can take ~30 s to wake up
    int code = -1;
    if (http.begin(client, url)) {
      http.addHeader("Content-Type", "application/json");
#if CLOUD_TARGET == 1
      http.addHeader("X-Device-Key", DEVICE_KEY);
#else
      http.addHeader("apikey", SUPABASE_KEY);      // new keys go ONLY in apikey header
      http.addHeader("Prefer", "return=minimal");
#endif
      code = http.POST(body);
      if (code == 201 || code == 200 || code == 204) {
        rowsSent += n;
      } else if (code != lastPrintedCode) {
        Serial.printf("\n[CLOUD] Upload failed HTTP %d: %s\n", code,
                      code > 0 ? http.getString().c_str() : http.errorToString(code).c_str());
#if CLOUD_TARGET == 1
        if (code == 401) Serial.println(F("[CLOUD] -> wrong DEVICE_KEY: copy it from the backend's /manage page"));
        if (code == 422) Serial.println(F("[CLOUD] -> backend rejected a value (out of range)"));
#else
        if (code == 401) Serial.println(F("[CLOUD] -> wrong SUPABASE_KEY or missing insert policy"));
        if (code == 404) Serial.println(F("[CLOUD] -> table not found: run supabase_setup.sql"));
        if (code == 400) Serial.println(F("[CLOUD] -> column names don't match the table"));
#endif
      }
      http.end();
    }
    lastPrintedCode = code;
    lastHttpCode = code;
  }
}

// ---------------------------------------------------------------------------
//  CLOUD_TARGET 2: 50 Hz samples, uploaded as one JSON row per ~1 s batch
// ---------------------------------------------------------------------------
struct Sample {
  uint32_t ms;                  // millis() when taken
  float fsr[3];                 // untared force estimate N (heel, ball, toe)
  float t[6], sh[6];            // ax ay az (g), gx gy gz (deg/s, bias removed)
  uint8_t sat;                  // bit0 heel, bit1 ball, bit2 toe saturated
  uint8_t mpuState;             // bit0 thigh ok, bit1 shank ok
};
QueueHandle_t sampleQueue = nullptr;
volatile uint32_t samplesDropped = 0;
uint32_t batchSeq = 0;

// ISO time of a past millis() value, empty if NTP is not synced yet
void timestampAt(uint32_t msThen, char* out, size_t n) {
  struct timeval tv; gettimeofday(&tv, nullptr);
  if (tv.tv_sec < 1700000000) { out[0] = 0; return; }
  int64_t nowMs = (int64_t)tv.tv_sec * 1000 + tv.tv_usec / 1000;
  int64_t thenMs = nowMs - (int64_t)(millis() - msThen);
  time_t sec = thenMs / 1000;
  struct tm tmv; gmtime_r(&sec, &tmv);
  snprintf(out, n, "%04d-%02d-%02dT%02d:%02d:%02d.%03dZ",
           tmv.tm_year + 1900, tmv.tm_mon + 1, tmv.tm_mday,
           tmv.tm_hour, tmv.tm_min, tmv.tm_sec, (int)(thenMs % 1000));
}

void batchTask(void*) {
  WiFi.mode(WIFI_STA);
  WiFi.setAutoReconnect(true);
  WiFi.begin(WIFI_SSID, WIFI_PASSWORD);
  configTime(0, 0, "pool.ntp.org", "time.google.com");

  WiFiClientSecure client;
  client.setInsecure();                       // prototype: skip certificate check
  HTTPClient http;
  http.setReuse(true);                        // keep the TLS connection open between batches
  http.setTimeout(8000);
  String url = String(SUPABASE_URL) + "/rest/v1/" + BATCH_TABLE;
  static Sample buf[BATCH_MAX];
  uint32_t lastBegin = millis();
  int lastPrintedCode = 0;
  String body; body.reserve(BATCH_MAX * 140 + 400);

  for (;;) {
    wifiUp = (WiFi.status() == WL_CONNECTED);
    if (!wifiUp) {
      if (millis() - lastBegin > 15000) { lastBegin = millis(); WiFi.disconnect(); WiFi.begin(WIFI_SSID, WIFI_PASSWORD); }
      vTaskDelay(pdMS_TO_TICKS(500));
      continue;
    }
    // Gather ~1 s of samples (more if we fell behind, up to BATCH_MAX)
    if (xQueueReceive(sampleQueue, &buf[0], pdMS_TO_TICKS(3000)) != pdTRUE) continue;
    int n = 1;
    uint32_t start = millis();
    while (n < BATCH_MAX) {
      int32_t left = (int32_t)BATCH_MS - (int32_t)(millis() - start);
      bool backlog = uxQueueMessagesWaiting(sampleQueue) > 0 && (buf[n - 1].ms - buf[0].ms) < BATCH_MS;
      if (left <= 0 && !backlog) break;
      if (xQueueReceive(sampleQueue, &buf[n], pdMS_TO_TICKS(left > 0 ? left : 0)) != pdTRUE) {
        if (left <= 0) break; else continue;
      }
      n++;
    }

    int sat[3] = {0, 0, 0};
    uint8_t mpuAnd = 0x03;
    for (int i = 0; i < n; i++) {
      for (int k = 0; k < 3; k++) if (buf[i].sat & (1 << k)) sat[k]++;
      mpuAnd &= buf[i].mpuState;
    }
    char ts[32]; timestampAt(buf[0].ms, ts, sizeof(ts));
    uint32_t dropped = samplesDropped; samplesDropped = 0;

    body = "";
    char head[360];
    snprintf(head, sizeof(head),
      "{\"device_id\":\"%s\",\"seq\":%lu,%s%s%s\"t0_ms\":%lu,\"sample_hz\":%.1f,\"n\":%d,"
      "\"thigh_ok\":%s,\"shank_ok\":%s,\"fsr_sat\":[%d,%d,%d],\"dropped\":%lu,\"samples\":[",
      DEVICE_ID, (unsigned long)batchSeq,
      ts[0] ? "\"recorded_at\":\"" : "", ts, ts[0] ? "\"," : "",
      (unsigned long)buf[0].ms, 1e6f / SAMPLE_PERIOD_US, n,
      (mpuAnd & 1) ? "true" : "false", (mpuAnd & 2) ? "true" : "false",
      sat[0], sat[1], sat[2], (unsigned long)dropped);
    body += head;
    char row[200];
    for (int i = 0; i < n; i++) {
      const Sample& s = buf[i];
      snprintf(row, sizeof(row),
        "%s[%lu,%.2f,%.2f,%.2f,%.3f,%.3f,%.3f,%.1f,%.1f,%.1f,%.3f,%.3f,%.3f,%.1f,%.1f,%.1f]",
        i ? "," : "", (unsigned long)s.ms, s.fsr[0], s.fsr[1], s.fsr[2],
        s.t[0], s.t[1], s.t[2], s.t[3], s.t[4], s.t[5],
        s.sh[0], s.sh[1], s.sh[2], s.sh[3], s.sh[4], s.sh[5]);
      body += row;
    }
    body += "]}";

    int code = -1;
    if (http.begin(client, url)) {
      http.addHeader("Content-Type", "application/json");
      http.addHeader("apikey", SUPABASE_KEY);
      http.addHeader("Prefer", "return=minimal");
      code = http.POST(body);
      if (code == 201 || code == 200 || code == 204) {
        rowsSent += n;
        batchSeq++;
      } else {
        samplesDropped += n;                      // counted so the app's quality meter shows it
        batchSeq++;                               // the gap in seq marks the lost batch
        if (code != lastPrintedCode) {
          Serial.printf("\n[CLOUD] Batch upload failed HTTP %d: %s\n", code,
                        code > 0 ? http.getString().c_str() : http.errorToString(code).c_str());
          if (code == 401) Serial.println(F("[CLOUD] -> wrong SUPABASE_KEY or missing insert policy"));
          if (code == 404) Serial.println(F("[CLOUD] -> table not found: run the gait_pipeline migration"));
          if (code == 400) Serial.println(F("[CLOUD] -> JSON does not match sensor_batches columns"));
        }
      }
      if (code <= 0) http.end();                  // connection broken -> reopen next time
    }
    lastPrintedCode = code;
    lastHttpCode = code;
  }
}

void sampleBatchPush(const Mpu& T, const Mpu& S, bool thighOk, bool shankOk) {
  if (!sampleQueue) return;
  Sample s;
  s.ms = millis();
  s.sat = 0;
  for (int k = 0; k < 3; k++) {
    s.fsr[k] = fsrs[k].rawN;
    if (fsrSaturated(fsrs[k])) s.sat |= (1 << k);
  }
  float tv[6] = {T.ax, T.ay, T.az, T.rgx, T.rgy, T.rgz};
  float sv[6] = {S.ax, S.ay, S.az, S.rgx, S.rgy, S.rgz};
  memcpy(s.t, tv, sizeof(tv)); memcpy(s.sh, sv, sizeof(sv));
  s.mpuState = (thighOk ? 1 : 0) | (shankOk ? 2 : 0);
  if (xQueueSend(sampleQueue, &s, 0) != pdTRUE) samplesDropped++;   // never block sensors
}

void cloudStart() {
#if ENABLE_CLOUD
#if CLOUD_TARGET == 2
  sampleQueue = xQueueCreate(SAMPLE_QUEUE_LEN, sizeof(Sample));
  xTaskCreatePinnedToCore(batchTask, "batch", 16384, nullptr, 1, nullptr, 0);   // core 0
  Serial.printf("Cloud: connecting to WiFi \"%s\" -> %s (50 Hz batches)\n", WIFI_SSID, SUPABASE_URL);
  return;
#endif
  rowQueue = xQueueCreate(60, sizeof(Row));
  xTaskCreatePinnedToCore(cloudTask, "cloud", 12288, nullptr, 1, nullptr, 0);  // core 0
  Serial.printf("Cloud: connecting to WiFi \"%s\" -> %s\n", WIFI_SSID,
                CLOUD_TARGET == 1 ? BACKEND_URL : SUPABASE_URL);
#endif
}

void cloudPush(const Mpu& T, const Mpu& S, float knee, bool single) {
  if (!rowQueue) return;
  Row r;
  makeTimestamp(r.ts, sizeof(r.ts));
  r.ms = millis();
  auto adc = [](float mV) -> uint16_t {                   // millivolts -> 0-4095
    float v = mV / VCC_MV * 4095.0f;
    return (uint16_t)constrain(v, 0.0f, 4095.0f);
  };
  r.heelAdc = adc(fsrs[0].mV); r.ballAdc = adc(fsrs[1].mV); r.toeAdc = adc(fsrs[2].mV);
  r.heelKpa = fsrs[0].kPa; r.ballKpa = fsrs[1].kPa; r.toeKpa = fsrs[2].kPa;
  r.heelN = fsrs[0].forceN; r.ballN = fsrs[1].forceN; r.toeN = fsrs[2].forceN;
  float tv[6] = {T.ax, T.ay, T.az, T.gx, T.gy, T.gz};
  float sv[6] = {S.ax, S.ay, S.az, S.gx, S.gy, S.gz};
  memcpy(r.t, tv, sizeof(tv)); memcpy(r.sh, sv, sizeof(sv));
  r.knee = knee; r.single = single;
  if (xQueueSend(rowQueue, &r, 0) != pdTRUE) rowsDropped++;   // never block sensors
}

void printCloudStatus() {
#if ENABLE_CLOUD
  Serial.printf("Cloud: WiFi %s | rows sent %lu | dropped %lu | last HTTP %d%s\n",
                wifiUp ? "OK" : "connecting...", (unsigned long)rowsSent,
                (unsigned long)(rowsDropped + samplesDropped), lastHttpCode,
                (lastHttpCode == 201 || lastHttpCode == 200) ? " (OK)" : "");
#else
  Serial.println(F("Cloud: disabled (ENABLE_CLOUD 0)"));
#endif
}

// ============================================================================
//                                SERIAL COMMANDS
// ============================================================================
void handleSerial() {
  while (Serial.available()) {
    char c = Serial.read();
    switch (c) {
      case 't': fsrTare(); break;
      case 'r': for (Fsr& f : fsrs) f.peakKPa = 0; Serial.println(F("Peaks reset")); break;
      case 'v': viewMode = !viewMode;
                Serial.println(viewMode ? F("VIEW mode (slow, readable)") : F("PLOT mode (fast, one line)")); break;
      case 'z': zeroAngles(); break;
      case 'c': printCloudStatus(); break;
      case 'p': streaming = !streaming;
                Serial.println(streaming ? F("Stream ON") : F("Stream PAUSED")); break;
      case 'd':
        streaming = false;                 // pause so the report stays on screen
        runDiagnostics();
        if (thigh.ch >= 0) mpuInit(thigh);
        if (shank.ch >= 0) mpuInit(shank);
        mpuCalibrateGyro(thigh); mpuCalibrateGyro(shank);
        zeroAngles();
        Serial.println(F("Stream PAUSED so you can read this. Send 'p' to resume."));
        break;
    }
  }
}

// ============================================================================
//                                  SETUP / LOOP
// ============================================================================
void setup() {
  Serial.begin(115200);
  delay(3000);                         // time to open Serial Monitor and read diagnostics
  Serial.println(F("\nKnee Tracker starting..."));

  // ADC: 12-bit (0-4095), full 0-3.3 V range
  analogReadResolution(12);
  analogSetAttenuation(ADC_11db);
  pinMode(FSR_HEEL_PIN, INPUT);
  pinMode(FSR_BALL_PIN, INPUT);
  pinMode(FSR_TOE_PIN,  INPUT);

  // I2C: low clock is safer with long wires to the knee perfboards
  i2cBusRecover();
  Wire.begin(I2C_SDA, I2C_SCL);
  Wire.setClock(I2C_CLOCK_HZ);
  Wire.setTimeOut(50);

  runDiagnostics();
  if (thigh.ch >= 0) mpuInit(thigh);
  if (shank.ch >= 0) mpuInit(shank);

  Serial.println(F("Keep the leg still for gyro calibration..."));
  mpuCalibrateGyro(thigh);
  mpuCalibrateGyro(shank);
  zeroAngles();

  fsrTare();
  cloudStart();

  if (!thigh.ok && !shank.ok) {
    Serial.println(F("\n!!! NO MPU6050 working - read the diagnostics above !!!"));
    Serial.println(F("Data stream starts in 10 s (send 'p' to pause/resume the stream)."));
    delay(10000);
  } else if (!thigh.ok || !shank.ok) {
    Serial.println(F("\nRunning in SINGLE-MPU MODE. Stream starts in 3 s."));
    delay(3000);
  }
  Serial.println(F("Ready. Commands: v=view/plot  t=tare  r=reset peaks  z=zero knee  d=diagnostics  p=pause\n"));

  lastMicros = micros();
  lastSampleUs = micros();
}

void loop() {
  handleSerial();

  uint32_t now = micros();
  float dt = (now - lastMicros) / 1e6f;
  lastMicros = now;

  mpuRead(thigh);
  mpuRead(shank);
  mpuUpdateAngle(thigh, dt);
  mpuUpdateAngle(shank, dt);
  fsrUpdate();

  // Every 5 s: re-init a dropped MPU, or quickly look for one that was never found
  if (millis() - lastRetry > 5000) {
    lastRetry = millis();
    for (Mpu* m : {&thigh, &shank}) {
      if (m->ok) continue;
      Mpu& other = (m == &thigh) ? shank : thigh;
      if (m->ch < 0) {                       // never found -> quick rescan
        scanMpus(false);
        assignMpu(*m, other, (m == &thigh) ? THIGH_CH : SHANK_CH);
        if (m->ch < 0) continue;
        Serial.print(F("New MPU detected: "));
        printAssignment(*m);
      }
      if (mpuInit(*m)) { mpuCalibrateGyro(*m); m->angle = accelAngle(*m); m->zero = m->angle; }
      else m->ch = -1;                       // init failed -> look again next time
    }
  }

  // Make a missing sensor obvious instead of silently printing zeros
  if (!thigh.ok && !shank.ok && millis() - lastWarn > 5000) {
    lastWarn = millis();
    Serial.println(F("WARNING: no MPU6050 responding (send 'd' to rescan, 'p' to pause)"));
  }

  // Pick what to show in each row. In single-MPU mode both rows use the working sensor.
  bool single = (thigh.ok != shank.ok);
  const Mpu& working = thigh.ok ? thigh : shank;
  const Mpu& T = (single && MIRROR_SINGLE_MPU) ? working : thigh;
  const Mpu& S = (single && MIRROR_SINGLE_MPU) ? working : shank;

  float knee = 0;
  if (thigh.ok && shank.ok)
    knee = fabsf((thigh.angle - thigh.zero) - (shank.angle - shank.zero));
  else if (single)   // estimate from one segment's tilt (assumes other segment stays still)
    knee = fabsf(working.angle - working.zero);

#if CLOUD_TARGET == 2
  // 50 Hz fixed-rate sample for the batch uploader (handled on the other CPU core).
  // In single-MPU mode the working sensor is the shank (SINGLE_MPU_ON_SHANK); the app
  // reads thigh_ok/shank_ok and falls back to a shank-only knee estimate.
  if (micros() - lastSampleUs >= SAMPLE_PERIOD_US) {
    lastSampleUs += SAMPLE_PERIOD_US;
    if (micros() - lastSampleUs > 5 * SAMPLE_PERIOD_US) lastSampleUs = micros();  // resync after a stall
    bool both = thigh.ok && shank.ok;
    bool thighOk = both || (single && !SINGLE_MPU_ON_SHANK);
    bool shankOk = both || (single && SINGLE_MPU_ON_SHANK);
    sampleBatchPush(T, S, thighOk, shankOk);
  }
#else
  // Send a row every CLOUD_SAMPLE_MS (handled on the other CPU core)
  if (millis() - lastCloud >= CLOUD_SAMPLE_MS) {
    lastCloud = millis();
    cloudPush(T, S, knee, single);
  }
#endif

  uint32_t interval = viewMode ? VIEW_INTERVAL_MS : PLOT_INTERVAL_MS;
  if (streaming && millis() - lastPrint >= interval) {
    lastPrint = millis();

    if (viewMode) {
      Serial.println(F("------------------------------------------------------------"));
      Serial.println(F("FOOT     Force(N)  ~kg    Pressure(kPa)  Peak(kPa)  Pin(mV)"));
      for (Fsr& f : fsrs) {
        Serial.printf("%-6s %8.1f %6.2f %12.1f %10.1f %8.0f %s\n",
                      f.name, f.forceN, f.forceN / 9.81f, f.kPa, f.peakKPa, f.mV,
                      fsrSaturated(f) ? "<- MAX (sensor saturated)" : "");
      }
      Serial.println(F("MOTION   Acc X    Acc Y    Acc Z  (g)  |  Gyro X   Gyro Y   Gyro Z (deg/s)"));
      Serial.printf("Thigh  %7.2f  %7.2f  %7.2f       | %7.1f  %7.1f  %7.1f\n",
                    T.ax, T.ay, T.az, T.gx, T.gy, T.gz);
      Serial.printf("Shank  %7.2f  %7.2f  %7.2f       | %7.1f  %7.1f  %7.1f\n",
                    S.ax, S.ay, S.az, S.gx, S.gy, S.gz);
      Serial.printf("Knee angle: %.1f deg%s\n", knee, single ? "  (single-MPU estimate)" : "");
#if ENABLE_CLOUD
      printCloudStatus();
#endif
    } else {
      Serial.printf("Heel_kPa:%.1f,Ball_kPa:%.1f,Toe_kPa:%.1f,", fsrs[0].kPa, fsrs[1].kPa, fsrs[2].kPa);
      Serial.printf("ThighX:%.2f,ThighY:%.2f,ThighZ:%.2f,ThighGX:%.1f,ThighGY:%.1f,ThighGZ:%.1f,",
                    T.ax, T.ay, T.az, T.gx, T.gy, T.gz);
      Serial.printf("ShankX:%.2f,ShankY:%.2f,ShankZ:%.2f,ShankGX:%.1f,ShankGY:%.1f,ShankGZ:%.1f,",
                    S.ax, S.ay, S.az, S.gx, S.gy, S.gz);
      Serial.printf("Knee:%.1f\n", knee);
    }
  }
}
