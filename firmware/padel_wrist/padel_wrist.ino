// Padel Wrist - firmware for M5StickS3 + M5Stack 6-Axis IMU Unit (MPU6886, U095)
// Arduino libraries: M5Unified (plus the BLE library that comes with the board package)
// Works with the "Padel Wrist" phone app over Bluetooth.
// Screen: live angles with target bands, zero guide, last swing result.
// Front button: click = zero (arm flat and level, palm down, wrist straight).

#include <M5Unified.h>
#include <BLEDevice.h>
#include <BLEServer.h>
#include <BLE2902.h>

#define SERVICE_UUID "7a1c0001-5b2e-4c1a-9d3f-2f6b8a4e1c10"
#define DATA_UUID    "7a1c0002-5b2e-4c1a-9d3f-2f6b8a4e1c10"
#define CMD_UUID     "7a1c0003-5b2e-4c1a-9d3f-2f6b8a4e1c10"

// Axis maps. Wanted on BOTH sensors: X to the fingers, Y to the left of a
// palm-down arm, Z out of the skin. 1,2,3 = sensor x,y,z; minus = reversed.
const int MAIN_MAP[3] = {2, -1, 3};
const int HAND_MAP[3] = {1, 2, 3};

const uint8_t HAND_ADDR = 0x68;
const uint32_t I2C_HZ = 400000;
const unsigned long SAMPLE_US = 5000;               // 200 per second
const int RING = 256, PRE = 120, POST = 80, COUNT = PRE + POST;

struct Quat { float w, x, y, z; };
struct Sensor {
  float a[3] = {0, 0, 1}, g[3] = {0, 0, 0}, bias[3] = {0, 0, 0};
  float aPrev[3] = {0, 0, 1}, gMean[3] = {0, 0, 0}, gDev[3] = {0, 0, 0};  // rest detection
  Quat q = {1, 0, 0, 0};
};
// flex, dev, rot (0.1 deg), pronation, forearm speed, hand speed (deg/s),
// acceleration (0.01 g), forearm elevation (0.1 deg)
struct Sample { int16_t v[8]; bool clip; };

Sensor forearm, hand;
Quat zeroRel = {1, 0, 0, 0};
float zeroRoll = 0;
bool zeroed = false, sensorError = false;

// settings sent by the app
bool leftHanded = false, shadowMode = false;
float impactJerk = 3.0f;
uint8_t fbWhat = 3, fbWhen = 2;                     // 1 mistakes, 2 good / 0 off, 1 during, 2 after
int16_t tFlex = 0, tDev = 0, tRot = 0, tSnap = 0;
uint8_t tolFlex = 15, tolDev = 15, tolRot = 20, tolSnap = 50, checkMask = 0;

Sample ring[RING], capture[COUNT];
uint32_t sampleNo = 0, contactNo = 0, lastSwing = 0, lockUntil = 0;
bool pending = false, impactContact = false;
float shadowPeak = 0;
uint32_t shadowPeakNo = 0;
float lastA[3] = {0, 0, 1};
uint16_t swingId = 0;
int txIndex = -2;                                   // -2 idle, -1 header, 0.. samples
uint8_t header[10];

unsigned long nextSample = 0, lastUs = 0, lastLive = 0, lastRaw = 0, lastTx = 0,
              lastWarn = 0, lastDraw = 0;
bool wasInRange = false;

// shown on the screen
uint8_t sportId = 255;                              // 0 padel, 1 tennis, 255 not sent yet
char strokeText[20] = "";
uint8_t resultVerdict = 255;
unsigned long resultAt = 0;

BLECharacteristic *dataChar = nullptr;
volatile bool connected = false;
uint8_t cmdBuf[20];
volatile int cmdLen = 0;

// ---------- Bluetooth ----------
class ServerEvents : public BLEServerCallbacks {
  void onConnect(BLEServer *s) { connected = true; }
  void onDisconnect(BLEServer *s) { connected = false; s->getAdvertising()->start(); }
};
class CommandEvents : public BLECharacteristicCallbacks {
  void onWrite(BLECharacteristic *c) {
    auto v = c->getValue();
    if (cmdLen != 0) return;
    int n = v.length() > 20 ? 20 : v.length();
    for (int i = 0; i < n; i++) cmdBuf[i] = v[i];
    cmdLen = n;
  }
};

void send(uint8_t *data, int len) {
  if (!connected) return;
  dataChar->setValue(data, len);
  dataChar->notify();
}

void put16(uint8_t *p, int v) { p[0] = v & 0xFF; p[1] = (v >> 8) & 0xFF; }
int get16(const uint8_t *p) { return (int16_t)(p[0] | (p[1] << 8)); }

void startBluetooth() {
  BLEDevice::init("PadelWrist");
  BLEServer *server = BLEDevice::createServer();
  server->setCallbacks(new ServerEvents());
  BLEService *service = server->createService(SERVICE_UUID);
  dataChar = service->createCharacteristic(DATA_UUID, BLECharacteristic::PROPERTY_NOTIFY);
  dataChar->addDescriptor(new BLE2902());
  BLECharacteristic *cmd = service->createCharacteristic(CMD_UUID, BLECharacteristic::PROPERTY_WRITE);
  cmd->setCallbacks(new CommandEvents());
  service->start();
  server->getAdvertising()->start();
}

// ---------- sensors ----------
void remap(const float in[3], const int map[3], float out[3]) {
  for (int i = 0; i < 3; i++) {
    int axis = abs(map[i]) - 1;
    out[i] = map[i] > 0 ? in[axis] : -in[axis];
  }
}

void readMain() {
  M5.Imu.update();
  auto d = M5.Imu.getImuData();
  float a[3] = {d.accel.x, d.accel.y, d.accel.z};
  float g[3] = {d.gyro.x, d.gyro.y, d.gyro.z};
  remap(a, MAIN_MAP, forearm.a);
  remap(g, MAIN_MAP, forearm.g);
  for (int i = 0; i < 3; i++) forearm.g[i] -= forearm.bias[i];
}

bool readHand() {
  uint8_t b[14];
  if (!M5.Ex_I2C.readRegister(HAND_ADDR, 0x3B, b, 14, I2C_HZ)) return false;
  float a[3], g[3];
  for (int i = 0; i < 3; i++) {
    a[i] = (int16_t)((b[2 * i] << 8) | b[2 * i + 1]) / 2048.0f;     // +/-16 g
    g[i] = (int16_t)((b[8 + 2 * i] << 8) | b[9 + 2 * i]) / 16.4f;   // +/-2000 deg/s
  }
  remap(a, HAND_MAP, hand.a);
  remap(g, HAND_MAP, hand.g);
  for (int i = 0; i < 3; i++) hand.g[i] -= hand.bias[i];
  return true;
}

bool startHand() {
  M5.Ex_I2C.begin();
  delay(100);
  if (!M5.Ex_I2C.writeRegister8(HAND_ADDR, 0x6B, 0x80, I2C_HZ)) return false;
  delay(100);
  M5.Ex_I2C.writeRegister8(HAND_ADDR, 0x6B, 0x01, I2C_HZ);
  M5.Ex_I2C.writeRegister8(HAND_ADDR, 0x1B, 0x18, I2C_HZ);
  M5.Ex_I2C.writeRegister8(HAND_ADDR, 0x1C, 0x18, I2C_HZ);
  delay(100);
  return readHand();
}

void measureBias() {
  float s1[3] = {0, 0, 0}, s2[3] = {0, 0, 0};
  for (int n = 0; n < 300; n++) {
    readMain();
    readHand();
    for (int i = 0; i < 3; i++) { s1[i] += forearm.g[i]; s2[i] += hand.g[i]; }
    delay(5);
  }
  for (int i = 0; i < 3; i++) { forearm.bias[i] = s1[i] / 300; hand.bias[i] = s2[i] / 300; }
}

// ---------- orientation ----------
Quat conj(Quat q) { return {q.w, -q.x, -q.y, -q.z}; }
Quat mul(Quat a, Quat b) {
  return { a.w*b.w - a.x*b.x - a.y*b.y - a.z*b.z,
           a.w*b.x + a.x*b.w + a.y*b.z - a.z*b.y,
           a.w*b.y - a.x*b.z + a.y*b.w + a.z*b.x,
           a.w*b.z + a.x*b.y - a.y*b.x + a.z*b.w };
}
Quat fromAccel(const float a[3]) {
  float r = atan2f(a[1], a[2]);
  float p = atan2f(-a[0], sqrtf(a[1]*a[1] + a[2]*a[2]));
  float cr = cosf(r/2), sr = sinf(r/2), cp = cosf(p/2), sp = sinf(p/2);
  return {cr*cp, sr*cp, cr*sp, -sr*sp};
}
float length3(const float v[3]) { return sqrtf(v[0]*v[0] + v[1]*v[1] + v[2]*v[2]); }

void fuse(Sensor &s, float dt) {
  Quat q = s.q;
  float gx = s.g[0] * DEG_TO_RAD, gy = s.g[1] * DEG_TO_RAD, gz = s.g[2] * DEG_TO_RAD;
  float n = length3(s.a);
  if (n > 0.85f && n < 1.15f) {                     // gravity correction when calm
    float ax = s.a[0]/n, ay = s.a[1]/n, az = s.a[2]/n;
    float vx = 2*(q.x*q.z - q.w*q.y);
    float vy = 2*(q.w*q.x + q.y*q.z);
    float vz = q.w*q.w - q.x*q.x - q.y*q.y + q.z*q.z;
    gx += ay*vz - az*vy;
    gy += az*vx - ax*vz;
    gz += ax*vy - ay*vx;
  }
  Quat d = mul(q, {0, gx, gy, gz});
  q.w += 0.5f*d.w*dt;  q.x += 0.5f*d.x*dt;
  q.y += 0.5f*d.y*dt;  q.z += 0.5f*d.z*dt;
  float m = sqrtf(q.w*q.w + q.x*q.x + q.y*q.y + q.z*q.z);
  s.q = {q.w/m, q.x/m, q.y/m, q.z/m};
}

// Rest detection and gyro zero offset. A gyro always reads a small offset (a few deg/s, and it
// changes as the stick warms up). Added up over time that offset makes the angles creep even
// when nothing moves. So: when a sensor is at rest (gravity steady, gyro reading steady),
// learn its offset from what it reads and ignore the gyro. Rest is judged from how steady the
// readings are, NOT from how close they are to zero, so a large offset is still learned.
unsigned int stillF = 0, stillH = 0;
void holdStill(Sensor &s, unsigned int &count) {
  float acc = length3(s.a);
  float jump = fabsf(s.a[0] - s.aPrev[0]) + fabsf(s.a[1] - s.aPrev[1]) + fabsf(s.a[2] - s.aPrev[2]);
  for (int i = 0; i < 3; i++) s.aPrev[i] = s.a[i];
  bool still = acc > 0.9f && acc < 1.1f && jump < 0.06f;
  for (int i = 0; i < 3; i++) {
    float raw = s.g[i] + s.bias[i];                    // reading before the offset is removed
    s.gDev[i] += (fabsf(raw - s.gMean[i]) - s.gDev[i]) * 0.05f;
    s.gMean[i] += (raw - s.gMean[i]) * 0.02f;
    if (s.gDev[i] > 2.0f || fabsf(raw) > 80.0f) still = false;
  }
  if (still) {
    if (count < 1000) count++;
  } else {
    count = 0;
  }
  if (count > 60) {                                    // about 0.3 s of rest
    for (int i = 0; i < 3; i++) {
      s.bias[i] += (s.gMean[i] - s.bias[i]) * 0.05f;
      s.g[i] = 0;
    }
  }
}

float forearmRoll() {
  Quat q = forearm.q;
  return atan2f(2*(q.w*q.x + q.y*q.z), 1 - 2*(q.x*q.x + q.y*q.y)) * RAD_TO_DEG;
}
float forearmElevation() {
  Quat q = forearm.q;
  float s = 2*(q.x*q.z - q.w*q.y);
  if (s > 1) s = 1;
  if (s < -1) s = -1;
  return asinf(s) * RAD_TO_DEG;
}

Sample makeSample() {
  float side = leftHanded ? -1 : 1;
  Quat d = mul(conj(zeroRel), mul(conj(forearm.q), hand.q));
  if (d.w < 0) d = {-d.w, -d.x, -d.y, -d.z};
  float m = sqrtf(d.x*d.x + d.y*d.y + d.z*d.z);
  float k = (m > 1e-6f) ? 2*atan2f(m, d.w)/m * RAD_TO_DEG : 0;
  float rot = forearmRoll() - zeroRoll;
  if (rot > 180) rot -= 360;
  if (rot < -180) rot += 360;

  Sample s;
  s.v[0] = d.y * k * 10;                            // + flexion
  s.v[1] = side * d.z * k * 10;                     // + radial deviation
  s.v[2] = -side * rot * 10;                        // + pronation
  s.v[3] = -side * forearm.g[0];                    // pronation speed
  s.v[4] = length3(forearm.g);
  s.v[5] = length3(hand.g);
  s.v[6] = length3(hand.a) * 100;
  s.v[7] = forearmElevation() * 10;
  s.clip = length3(forearm.a) > 7.9f || length3(hand.a) > 15.8f;
  for (int i = 0; i < 3; i++)
    if (fabsf(forearm.g[i]) > 1980 || fabsf(hand.g[i]) > 1980) s.clip = true;
  return s;
}

// ONE zero position for everybody: forearm and hand resting flat and level (on a table or
// the lap), palm down, fingers pointing straight along the forearm, nothing moving. Zero is
// refused unless gravity shows both sensors lying flat, so every session and every player starts
// from the same reference. (Gravity cannot show side tilt, so keep the fingers in line with the
// forearm, for example along a table edge.)
unsigned long zeroRefusedUntil = 0;
const char *zeroWhy1 = "", *zeroWhy2 = "";
float tiltFromLevel(const float a[3]) {
  float n = length3(a);
  if (n < 0.5f) return 90;
  float c = a[2] / n;
  if (c > 1) c = 1;
  if (c < -1) c = -1;
  return acosf(c) * RAD_TO_DEG;
}
bool zeroPoseOk() {
  const float LIMIT = 10.0f;                         // degrees from flat
  if (stillF < 30 || (!sensorError && stillH < 30)) {
    zeroWhy1 = "Hold still,"; zeroWhy2 = "then press again";
    return false;
  }
  if (tiltFromLevel(forearm.a) > LIMIT) {
    zeroWhy1 = "Forearm not flat:"; zeroWhy2 = "rest it palm down";
    return false;
  }
  if (!sensorError && tiltFromLevel(hand.a) > LIMIT) {
    zeroWhy1 = "Hand not flat:"; zeroWhy2 = "palm down, wrist straight";
    return false;
  }
  return true;
}

void doZero() {
  if (!zeroPoseOk()) {
    zeroRefusedUntil = millis() + 3000;
    M5.Speaker.tone(300, 300);
    return;
  }
  forearm.q = fromAccel(forearm.a);
  hand.q = fromAccel(hand.a);
  zeroRel = mul(conj(forearm.q), hand.q);
  zeroRoll = forearmRoll();
  zeroed = true;
  M5.Speaker.tone(1500, 150);
}

// ---------- commands from the app ----------
void handleCommand() {
  int n = cmdLen;
  if (n == 0) return;
  uint8_t *c = cmdBuf;
  if (c[0] == 'Z') doZero();
  else if (c[0] == 'H' && n >= 2) leftHanded = c[1] != 0;
  else if (c[0] == 'C' && n >= 3) { shadowMode = c[1] != 0; impactJerk = c[2] / 10.0f; }
  else if (c[0] == 'F' && n >= 3) { fbWhat = c[1]; fbWhen = c[2]; }
  else if (c[0] == 'T' && n >= 14) {
    tFlex = get16(c + 1); tDev = get16(c + 3); tRot = get16(c + 5); tSnap = get16(c + 7);
    tolFlex = c[9]; tolDev = c[10]; tolRot = c[11]; tolSnap = c[12]; checkMask = c[13];
  } else if (c[0] == 'S' && n >= 2) {
    sportId = c[1];
  } else if (c[0] == 'N') {
    int m = 0;
    for (int i = 1; i < n && m < 19; i++)
      if (c[i] >= 32 && c[i] < 127) strokeText[m++] = (char)c[i];
    strokeText[m] = 0;
  } else if (c[0] == 'B') M5.Speaker.tone(2200, 150);
  cmdLen = 0;
}

// ---------- feedback ----------
uint8_t positionMistakes(const Sample &s) {
  uint8_t bad = 0;
  if ((checkMask & 1) && abs(s.v[0] / 10 - tFlex) > tolFlex) bad |= 1;
  if ((checkMask & 2) && abs(s.v[1] / 10 - tDev) > tolDev) bad |= 2;
  if ((checkMask & 4) && abs(s.v[2] / 10 - tRot) > tolRot) bad |= 4;
  return bad;
}

void mistakeTone(uint8_t bad) {
  if (bad & 1)      M5.Speaker.tone(600, 200);      // bending
  else if (bad & 2) M5.Speaker.tone(850, 200);      // side to side
  else if (bad & 4) M5.Speaker.tone(1100, 200);     // rotation
  else if (bad & 8) M5.Speaker.tone(350, 450);      // snap timing
}

void duringFeedback(const Sample &s) {
  if (fbWhen != 1 || !zeroed || (checkMask & 7) == 0 || s.v[4] < 40) return;
  uint8_t bad = positionMistakes(s);
  if (bad && (fbWhat & 1) && millis() - lastWarn > 500) { mistakeTone(bad); lastWarn = millis(); }
  if (!bad && !wasInRange && (fbWhat & 2)) M5.Speaker.tone(2200, 80);
  wasInRange = !bad;
}

// ---------- swings ----------
void finishSwing() {
  uint32_t start = contactNo - PRE;
  bool clipped = false;
  for (int i = 0; i < COUNT; i++) {
    capture[i] = ring[(start + i) % RING];
    clipped = clipped || capture[i].clip;
  }
  int peak = 0, snapMs = 0;
  for (int i = PRE - 50; i < PRE + 36; i++)
    if (capture[i].v[3] > peak) { peak = capture[i].v[3]; snapMs = (i - PRE) * 5; }

  uint8_t verdict = 255;                            // not judged
  if (zeroed && checkMask) {
    verdict = positionMistakes(capture[PRE]);
    if ((checkMask & 8) && abs(snapMs - tSnap) > tolSnap) verdict |= 8;
  }
  if (fbWhen == 2 && verdict != 255) {
    if (verdict == 0 && (fbWhat & 2)) M5.Speaker.tone(2200, 200);
    if (verdict != 0 && (fbWhat & 1)) mistakeTone(verdict);
  }

  resultVerdict = verdict;
  resultAt = millis();
  swingId++;
  uint8_t flags = (clipped ? 1 : 0) | (impactContact ? 0 : 2) |
                  (abs(capture[PRE].v[7]) > 700 ? 4 : 0);   // arm near vertical
  header[0] = 2;
  put16(header + 1, swingId);
  header[3] = COUNT;
  header[4] = PRE;
  header[5] = flags;
  put16(header + 6, snapMs);
  header[8] = verdict;
  txIndex = connected ? -1 : -2;
  lockUntil = millis() + 800;
}

void detectSwing(const Sample &s) {
  float jerk = 0;
  for (int i = 0; i < 3; i++) {
    float d = forearm.a[i] - lastA[i];
    jerk += d * d;
    lastA[i] = forearm.a[i];
  }
  float speed = s.v[4];
  if (speed > 250) lastSwing = sampleNo;

  if (pending) {
    if (sampleNo - contactNo >= (uint32_t)POST) { pending = false; finishSwing(); }
    return;
  }
  if (txIndex != -2 || millis() < lockUntil || sampleNo < (uint32_t)RING) return;

  // Every swing is recorded. A sudden shock soon after fast movement is a ball hit and
  // becomes the contact moment. Without a shock, the fastest moment of the swing is used
  // (a practice swing). "Practice only" mode ignores shocks.
  if (!shadowMode && sampleNo - lastSwing < 30 && sqrtf(jerk) > impactJerk) {
    contactNo = sampleNo; pending = true; impactContact = true;
    shadowPeak = 0;
    return;
  }
  if (speed > shadowPeak) { shadowPeak = speed; shadowPeakNo = sampleNo; }
  if (shadowPeak > 300 && speed < 0.6f * shadowPeak && sampleNo - shadowPeakNo > 6) {
    if (sampleNo - shadowPeakNo < (uint32_t)POST) {
      contactNo = shadowPeakNo; pending = true; impactContact = false;
    }
    shadowPeak = 0;
  } else if (speed < 100) shadowPeak = 0;
}

void transmit() {
  if (txIndex == -2 || millis() - lastTx < 10) return;
  lastTx = millis();
  if (!connected) { txIndex = -2; return; }
  if (txIndex == -1) send(header, 9);
  else if (txIndex < COUNT) {
    uint8_t p[18];
    p[0] = 3;
    p[1] = txIndex;
    for (int i = 0; i < 8; i++) put16(p + 2 + 2 * i, capture[txIndex].v[i]);
    send(p, 18);
  } else {
    uint8_t p[3] = {4, 0, 0};
    put16(p + 1, swingId);
    send(p, 3);
    txIndex = -2;
    return;
  }
  txIndex++;
}

// Battery percentage from the cell voltage: averaged over ~20 s and only changed in steps,
// so it does not jump around when Bluetooth or the screen draws current.
int batteryPercent() {
  static float mv = 0;
  static unsigned long t = 0;
  static int shown = -1;
  if (shown < 0 || millis() - t >= 1000) {
    t = millis();
    float now = (float)M5.Power.getBatteryVoltage();
    if (now > 2500) mv = (mv == 0) ? now : mv * 0.95f + now * 0.05f;
    else if (shown < 0) return M5.Power.getBatteryLevel();       // no voltage reading
    static const float V[] = {3300, 3500, 3600, 3700, 3800, 3900, 4000, 4100, 4200};
    static const int P[] = {0, 10, 20, 35, 50, 65, 80, 90, 100};
    int pct = 100;
    if (mv <= V[0]) pct = 0;
    else if (mv < V[8])
      for (int i = 1; i < 9; i++)
        if (mv < V[i]) { pct = P[i - 1] + (int)((mv - V[i - 1]) * (P[i] - P[i - 1]) / (V[i] - V[i - 1])); break; }
    if (shown < 0 || abs(pct - shown) >= 3) shown = pct;
  }
  return shown;
}

void sendLive(const Sample &s) {
  if (txIndex != -2) return;
  if (millis() - lastLive >= 100) {
    lastLive = millis();
    uint8_t p[9];
    p[0] = 1;
    put16(p + 1, s.v[0]);
    put16(p + 3, s.v[1]);
    put16(p + 5, s.v[2]);
    p[7] = batteryPercent();
    p[8] = (zeroed ? 1 : 0) | (sensorError ? 2 : 0) | (millis() < zeroRefusedUntil ? 4 : 0);
    send(p, 9);
  } else if (millis() - lastRaw >= 500) {           // for checking sensor direction
    lastRaw = millis();
    uint8_t p[13];
    p[0] = 5;
    for (int i = 0; i < 3; i++) {
      put16(p + 1 + 2 * i, forearm.a[i] * 100);
      put16(p + 7 + 2 * i, hand.a[i] * 100);
    }
    send(p, 13);
  }
}

// ---------- screen ----------
// 240 x 135 landscape. All drawing goes to a memory copy first, then to the display,
// so nothing flickers. The screen is only redrawn when the arm is nearly still,
// because drawing takes a few milliseconds that the swing sampling needs.
const int SCREEN_ROTATION = 1;                      // 1 = landscape; try 3 if upside down
constexpr uint16_t rgb(uint8_t r, uint8_t g, uint8_t b) {
  return ((r & 0xF8) << 8) | ((g & 0xFC) << 3) | (b >> 3);
}
const uint16_t COL_BG = rgb(11, 18, 32), COL_PANEL = rgb(24, 35, 55),
               COL_TRACK = rgb(44, 58, 82), COL_BAND = rgb(86, 104, 140),
               COL_TEXT = rgb(240, 244, 250), COL_MUTED = rgb(138, 148, 166),
               COL_BRAND = rgb(242, 107, 29), COL_GOOD = rgb(46, 204, 113),
               COL_BAD = rgb(231, 76, 60), COL_FLEX = rgb(242, 107, 29),
               COL_DEV = rgb(45, 212, 191), COL_ROT = rgb(96, 165, 250);

M5Canvas screen(&M5.Display);
int textAlign = 0;                                  // 0 left, 1 centre, 2 right

// Draws text with its vertical middle at y.
void put(const char *t, int x, int y) {
  int w = screen.textWidth(t);
  int px = textAlign == 0 ? x : (textAlign == 1 ? x - w / 2 : x - w);
  screen.drawString(t, px, y - screen.fontHeight() / 2);
}

void drawBattery(int x, int y, int level) {
  uint16_t c = level > 30 ? COL_GOOD : (level > 15 ? COL_BRAND : COL_BAD);
  screen.drawRoundRect(x, y, 24, 12, 2, COL_TEXT);
  screen.fillRect(x + 24, y + 3, 2, 6, COL_TEXT);
  int w = level < 0 ? 0 : (level > 100 ? 100 : level);
  screen.fillRect(x + 2, y + 2, (20 * w) / 100, 8, c);
}

void drawHeader() {
  screen.fillRect(0, 0, 240, 24, COL_PANEL);
  screen.setFont(&fonts::FreeSansBold9pt7b);
  textAlign = 0;
  screen.setTextColor(COL_BRAND);
  put(sportId == 0 ? "PADEL" : (sportId == 1 ? "TENNIS" : "WRIST COACH"), 8, 12);
  textAlign = 2;
  screen.setTextColor(connected ? COL_GOOD : COL_MUTED);
  put("APP", 160, 12);
  int level = batteryPercent();
  char b[8];
  if (level < 0) snprintf(b, sizeof(b), "--");
  else snprintf(b, sizeof(b), "%d%%", level);
  screen.setFont(&fonts::FreeSans9pt7b);
  screen.setTextColor(COL_TEXT);
  put(b, 200, 12);
  drawBattery(208, 6, level);
}

void drawBar(int y, const char *label, float value, bool judged, float target, float tol,
             uint16_t idleColor) {
  const int cx = 122, half = 54, h = 25;
  auto px = [&](float deg) {
    float d = deg > 90 ? 90 : (deg < -90 ? -90 : deg);
    return cx + (int)(d / 90.0f * half);
  };
  screen.setFont(&fonts::FreeSans9pt7b);
  textAlign = 0;
  screen.setTextColor(COL_MUTED);
  put(label, 8, y + h / 2);
  screen.fillRoundRect(cx - half, y + 8, 2 * half, 9, 4, COL_TRACK);
  bool inside = true;
  if (judged) {
    int a = px(target - tol), z = px(target + tol);
    screen.fillRect(a, y + 6, z - a + 1, 13, COL_BAND);
    inside = fabsf(value - target) <= tol;
  }
  uint16_t c = judged ? (inside ? COL_GOOD : COL_BAD) : idleColor;
  int x0 = px(0), x1 = px(value);
  if (x1 < x0) { int t = x0; x0 = x1; x1 = t; }
  screen.fillRoundRect(x0 - 1, y + 8, x1 - x0 + 3, 9, 4, c);
  screen.drawFastVLine(cx, y + 4, 17, COL_TEXT);
  char b[8];
  snprintf(b, sizeof(b), "%+d", (int)lroundf(value));
  screen.setFont(&fonts::FreeSansBold12pt7b);
  textAlign = 2;
  screen.setTextColor(judged ? c : COL_TEXT);
  put(b, 232, y + h / 2);
}

void drawCard(uint16_t edge, const char *title, const char *l1, const char *l2,
              const char *l3) {
  screen.fillRoundRect(8, 30, 224, 74, 8, COL_PANEL);
  screen.drawRoundRect(8, 30, 224, 74, 8, edge);
  textAlign = 1;
  screen.setFont(&fonts::FreeSansBold9pt7b);
  screen.setTextColor(edge);
  put(title, 120, 43);
  screen.setFont(&fonts::FreeSans9pt7b);
  screen.setTextColor(COL_TEXT);
  put(l1, 120, 62);
  put(l2, 120, 78);
  put(l3, 120, 94);
}

void drawStatus() {
  const int y = 108, h = 24;
  bool fresh = resultAt != 0 && millis() - resultAt < 4000;
  uint16_t fill = COL_PANEL, fg = COL_TEXT;
  char left[40];
  char right[12] = "";
  if (fresh && resultVerdict == 0) {
    fill = COL_GOOD;
    fg = COL_BG;
    snprintf(left, sizeof(left), "IN RANGE");
  } else if (fresh && resultVerdict != 255) {
    fill = COL_BAD;
    snprintf(left, sizeof(left), "CHECK:");
    if (resultVerdict & 1) strcat(left, " BEND");
    if (resultVerdict & 2) strcat(left, " SIDE");
    if (resultVerdict & 4) strcat(left, " TWIST");
    if (resultVerdict & 8) strcat(left, " TIME");
  } else if (fresh) {
    snprintf(left, sizeof(left), "SWING RECORDED");
  } else {
    snprintf(left, sizeof(left), "%s", strokeText[0] ? strokeText : "READY");
    snprintf(right, sizeof(right), "#%u", (unsigned)swingId);
  }
  screen.fillRoundRect(8, y, 224, h, 6, fill);
  textAlign = 0;
  screen.setFont(fill == COL_PANEL ? &fonts::FreeSans9pt7b : &fonts::FreeSansBold9pt7b);
  screen.setTextColor(fg);
  put(left, 16, y + h / 2);
  if (right[0]) {
    textAlign = 2;
    screen.setTextColor(COL_MUTED);
    put(right, 224, y + h / 2);
  }
}

void drawScreen(const Sample &s) {
  screen.fillSprite(COL_BG);
  drawHeader();
  if (sensorError) {
    drawCard(COL_BAD, "HAND SENSOR LOST", "Check the cable", "between the hand unit", "and the stick");
  } else if (millis() < zeroRefusedUntil) {
    drawCard(COL_BAD, "NOT ZEROED", zeroWhy1, zeroWhy2, "Flat on a table");
  } else if (!zeroed) {
    drawCard(COL_BRAND, "ZERO THE SENSORS", "Arm flat, palm down", "Wrist straight",
             "Press the front button");
  } else {
    drawBar(28, "BEND", s.v[0] / 10.0f, (checkMask & 1) != 0, tFlex, tolFlex, COL_FLEX);
    drawBar(53, "SIDE", s.v[1] / 10.0f, (checkMask & 2) != 0, tDev, tolDev, COL_DEV);
    drawBar(78, "TWIST", s.v[2] / 10.0f, (checkMask & 4) != 0, tRot, tolRot, COL_ROT);
  }
  drawStatus();
  screen.pushSprite(0, 0);
}

void drawSplash(const char *title, const char *l1, const char *l2, uint16_t accent) {
  screen.fillSprite(COL_BG);
  screen.fillRect(0, 0, 240, 4, accent);
  textAlign = 1;
  screen.setFont(&fonts::FreeSansBold12pt7b);
  screen.setTextColor(accent);
  put(title, 120, 48);
  screen.setFont(&fonts::FreeSans9pt7b);
  screen.setTextColor(COL_TEXT);
  put(l1, 120, 82);
  screen.setTextColor(COL_MUTED);
  put(l2, 120, 104);
  screen.pushSprite(0, 0);
}

// ---------- main ----------
void setup() {
  auto cfg = M5.config();
  M5.begin(cfg);
  M5.Power.setExtOutput(true);                      // power the hand sensor
  M5.Speaker.setVolume(160);
  M5.Display.setRotation(SCREEN_ROTATION);
  if (M5.Display.width() < M5.Display.height())    // make sure it is landscape
    M5.Display.setRotation((SCREEN_ROTATION + 1) % 4);
  screen.setColorDepth(16);
  screen.createSprite(M5.Display.width(), M5.Display.height());
  drawSplash("WRIST COACH", "Keep the sensors still", "Calibrating...", COL_BRAND);
  if (!startHand()) {
    drawSplash("SENSOR ERROR", "Hand sensor not found", "Check the cable, then reset", COL_BAD);
    while (true) delay(1000);
  }
  measureBias();
  readMain();
  readHand();
  forearm.q = fromAccel(forearm.a);
  hand.q = fromAccel(hand.a);
  startBluetooth();
  M5.Speaker.tone(1500, 150);
  nextSample = lastUs = micros();
}

void loop() {
  M5.update();
  handleCommand();
  if (M5.BtnA.wasClicked()) doZero();
  transmit();

  unsigned long us = micros();
  if ((long)(us - nextSample) < 0) return;
  nextSample = us + SAMPLE_US;
  float dt = (us - lastUs) * 1e-6f;
  if (dt > 0.05f) dt = 0.05f;
  lastUs = us;

  readMain();
  sensorError = !readHand();
  holdStill(forearm, stillF);      // no drift while resting, and the gyro zero keeps adjusting
  if (!sensorError) holdStill(hand, stillH);
  fuse(forearm, dt);
  if (!sensorError) fuse(hand, dt);
  Sample s = makeSample();
  ring[sampleNo % RING] = s;
  if (!sensorError) {
    duringFeedback(s);
    detectSwing(s);
  }
  sendLive(s);
  sampleNo++;

  if (!pending && txIndex == -2 && s.v[4] < 60 && millis() - lastDraw > 250) {
    lastDraw = millis();
    drawScreen(s);
  }
}
