// Cirkit simulation only: encrypted CMD1 results from FPGA TRC1 bridge.
// Never upload this sketch to physical actuators. No PCM or scores sent.
#include <Arduino.h>
#include <Wire.h>
#include <WiFi.h>
#include <WebSocketsClient.h>
#include <ArduinoJson.h>
#include <mbedtls/md.h>
#include <mbedtls/gcm.h>
#define USE_SH1106 1
#if USE_SH1106
  #include <Adafruit_GFX.h>
  #include <Adafruit_SH110X.h>
  Adafruit_SH1106G oled(128, 64, &Wire, -1);
  bool oledReady = false;
#endif

static const int LED1 = 18, LED2 = 19, LED3 = 23;
static const int M1_A = 25, M1_B = 26, M2_A = 32, M2_B = 33;
static const int MOTOR_SLEEP = 13;
static const int OLED_SDA = 21, OLED_SCL = 22;
static const uint8_t MOTOR_PWM_DUTY = 128; // 8-bit PWM: about 50% duty cycle

WebSocketsClient webSocket;
static const char *WS_HOST = "ntfy.sh";
static String relayKey, sessionSeed, inputLine, relayPath;
static uint32_t lastSeq = 0;
static uint8_t sessionKey[32] = {};
static bool relayStarted = false, inputOverflow = false;
bool lights[3] = {false, false, false};
bool fans[2] = {false, false};
bool tvOn = false;
uint8_t lastWinner = 255;

const char *NAMES[12] = {
  "LIGHT1_ON", "LIGHT1_OFF", "LIGHT2_ON", "LIGHT2_OFF",
  "LIGHT3_ON", "LIGHT3_OFF", "FAN1_ON", "FAN1_OFF",
  "FAN2_ON", "FAN2_OFF", "TV_ON", "TV_OFF"
};

uint16_t readU16LE(const uint8_t *p) {
  return (uint16_t)p[0] | ((uint16_t)p[1] << 8);
}
uint16_t crc16(const uint8_t *p, size_t n) {
  uint16_t c = 0xffff;
  while (n--) { c ^= (uint16_t)(*p++) << 8; for (int i=0;i<8;i++) c = (c & 0x8000) ? (uint16_t)((c<<1)^0x1021) : (uint16_t)(c<<1); }
  return c;
}
bool validCommand(const uint8_t *p) {
  return memcmp(p, "CMD1", 4)==0 && p[4]==1 && p[5]<12 &&
    p[8]<=1 && p[9]==0 && crc16(p,10)==readU16LE(p+10);
}
void updateMotorSleep() {
  digitalWrite(MOTOR_SLEEP, (fans[0] || fans[1]) ? HIGH : LOW);
}
void setFan(uint8_t n, bool on) {
  if (n > 1) return;
  const int a = (n == 0) ? M1_A : M2_A;
  const int b = (n == 0) ? M1_B : M2_B;
  // DRV8833 forward drive: IN1 = 50%-PWM, IN2 = LOW.
  // Keep the other motor running when one motor receives OFF.
  digitalWrite(b, LOW);
  if (on) {
    digitalWrite(MOTOR_SLEEP, HIGH);
    analogWrite(a, MOTOR_PWM_DUTY);  // 128/255, approximately 50% duty
  } else {
    analogWrite(a, 0);               // Motor OFF (coast)
  }
  fans[n] = on;
  updateMotorSleep();
}
void setLight(uint8_t n, bool on) {
  if (n > 2) return;
  lights[n] = on;
  digitalWrite((n == 0) ? LED1 : (n == 1 ? LED2 : LED3), on ? HIGH : LOW);
}
#if USE_SH1106
void refreshDisplay() {
  if (!oledReady) return;
  oled.clearDisplay();
  if (tvOn) {
    oled.setTextSize(1);
    oled.setTextColor(SH110X_WHITE);
    oled.setCursor(0, 0);
    oled.println("SMART HOME - TV ON");
    oled.println("--------------------");
    oled.printf("L1:%s  L2:%s\n", lights[0]?"ON":"OFF", lights[1]?"ON":"OFF");
    oled.printf("L3:%s\n", lights[2]?"ON":"OFF");
    oled.printf("F1:%s  F2:%s\n", fans[0]?"ON":"OFF", fans[1]?"ON":"OFF");
    oled.printf("Class: %u\n", (unsigned)lastWinner);
  }
  // TV_OFF leaves the OLED blank while the controller remains running.
  oled.display();
}
#else
void refreshDisplay() {}
#endif
void applyWinner(uint8_t winner) {
  lastWinner = winner;
  switch (winner) {
    case 0: setLight(0, true);  break;
    case 1: setLight(0, false); break;
    case 2: setLight(1, true);  break;
    case 3: setLight(1, false); break;
    case 4: setLight(2, true);  break;
    case 5: setLight(2, false); break;
    case 6: setFan(0, true);   break;
    case 7: setFan(0, false);  break;
    case 8: setFan(1, true);   break;
    case 9: setFan(1, false);  break;
    case 10: tvOn = true;      break;
    case 11: tvOn = false;     break;
    default: return;
  }
  refreshDisplay();
}

void allOff() {
  setLight(0,false);setLight(1,false);setLight(2,false);
  setFan(0,false);setFan(1,false);tvOn=false;refreshDisplay();
}

int hexNibble(char ch) {
  if (ch >= '0' && ch <= '9') return ch - '0';
  if (ch >= 'a' && ch <= 'f') return ch - 'a' + 10;
  if (ch >= 'A' && ch <= 'F') return ch - 'A' + 10;
  return -1;
}

bool isUpperHex(const String &value, size_t count) {
  if (value.length() != count) return false;
  for (size_t i = 0; i < count; ++i) {
    char c = value[i];
    if (!((c >= '0' && c <= '9') || (c >= 'A' && c <= 'F'))) return false;
  }
  return true;
}

bool decodeHex(const char *hex, uint8_t *out, size_t count) {
  if (!hex || strlen(hex) != count * 2) return false;
  for (size_t i = 0; i < count; ++i) {
    int hi = hexNibble(hex[2*i]), lo = hexNibble(hex[2*i+1]);
    if (hi < 0 || lo < 0) return false;
    out[i] = (uint8_t)((hi << 4) | lo);
  }
  return true;
}

String encodeHex(const uint8_t *bytes, size_t count) {
  const char alphabet[] = "0123456789ABCDEF";
  String hex;
  hex.reserve(count * 2);
  for (size_t i = 0; i < count; ++i) {
    hex += alphabet[bytes[i] >> 4];
    hex += alphabet[bytes[i] & 15];
  }
  return hex;
}

bool deriveKey(const char *purpose, const String &challenge, const String &nonce, uint8_t out[32]) {
  String context = String("fpga-relay-v2/") + purpose + ":" + challenge + ":" + nonce;
  const mbedtls_md_info_t *md = mbedtls_md_info_from_type(MBEDTLS_MD_SHA256);
  return md && mbedtls_md_hmac(md,
      (const unsigned char *)relayKey.c_str(), relayKey.length(),
      (const unsigned char *)context.c_str(), context.length(), out) == 0;
}

void onWebSocketEvent(WStype_t type, uint8_t *payload, size_t length) {
  if (type == WStype_CONNECTED) {
    Serial.println("WebSocket connected; waiting for encrypted ntfy results.");
    return;
  }
  if (type == WStype_DISCONNECTED) {
    Serial.println("WebSocket disconnected; simulated outputs off.");
    allOff();
    return;
  }
  if (type != WStype_TEXT) return;
  JsonDocument outer;
  if (deserializeJson(outer, payload, length)) return;
  if (strcmp(outer["event"] | "", "message") != 0) return;

  JsonDocument doc;
  if (deserializeJson(doc, outer["message"] | "")) return;
  if (strcmp(doc["event"] | "", "sealed") != 0 || !doc["seq"].is<uint32_t>()) return;
  uint32_t seq = doc["seq"].as<uint32_t>();
  if (seq <= lastSeq || seq == 0) return;

  uint8_t ct[12], tag[16], plain[12], iv[12] = {};
  if (!decodeHex(doc["ct"] | "", ct, sizeof(ct)) ||
      !decodeHex(doc["tag"] | "", tag, sizeof(tag))) return;

  for (size_t i = 0; i < 4; ++i) iv[11-i] = (uint8_t)(seq >> (8*i));
  const char aad[] = "fpga-cmd-v2";
  mbedtls_gcm_context gcm;
  mbedtls_gcm_init(&gcm);
  int rc = mbedtls_gcm_setkey(&gcm, MBEDTLS_CIPHER_ID_AES, sessionKey, 256);
  if (rc == 0) {
    rc = mbedtls_gcm_auth_decrypt(&gcm, sizeof(ct), iv, sizeof(iv),
        (const unsigned char *)aad, strlen(aad), tag, sizeof(tag), ct, plain);
  }
  mbedtls_gcm_free(&gcm);
  if (rc != 0 || !validCommand(plain)) {
    Serial.println("Invalid encrypted CMD1 ignored.");
    memset(plain,0,sizeof(plain));
    return;
  }
  lastSeq = seq; // Only authenticated monotonic packets; retain across reconnect.
  Serial.printf("Authenticated CMD1 %s, segment=%u, %s\n", NAMES[plain[5]],
    (unsigned)readU16LE(plain+6), plain[8] ? "SYNTHETIC" : "LIVE FPGA");
  applyWinner(plain[5]); // Simulated peripherals only.
  memset(plain, 0, sizeof(plain));
}

void setup() {
  Serial.begin(115200);
  pinMode(LED1, OUTPUT); pinMode(LED2, OUTPUT); pinMode(LED3, OUTPUT);
  pinMode(M1_A, OUTPUT); pinMode(M1_B, OUTPUT);
  pinMode(M2_A, OUTPUT); pinMode(M2_B, OUTPUT);
  pinMode(MOTOR_SLEEP, OUTPUT);
  setLight(0,false); setLight(1,false); setLight(2,false);
  setFan(0,false); setFan(1,false);
  tvOn = false;
  Wire.begin(OLED_SDA, OLED_SCL);
#if USE_SH1106
  Wire.beginTransmission(0x3C);
  uint8_t detected = Wire.endTransmission() == 0 ? 0x3C : 0;
  if (!detected) {
    Wire.beginTransmission(0x3D);
    if (Wire.endTransmission() == 0) detected = 0x3D;
  }
  if (detected && oled.begin(detected, true)) {
    oledReady = true;
    Serial.printf("SH1106 OLED ready at 0x%02X\n", detected);
    refreshDisplay();
  } else Serial.println("WARNING: SH1106 OLED not found; other devices still work");
#endif
  WiFi.begin("CirkitWifi", "");
  Serial.print("Connecting to WiFi");
  while (WiFi.status() != WL_CONNECTED) {
    delay(100);
    Serial.print(".");
  }
  Serial.println("\nWiFi connected");
  Serial.println("Waiting for encrypted ntfy session input (KEY SESSION).");
}

bool validKey(const String &key) {
  if (key.length() != 43) return false;
  for (size_t i = 0; i < key.length(); ++i) {
    char c = key[i];
    if (!((c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') ||
          (c >= '0' && c <= '9') || c == '-' || c == '_')) return false;
  }
  return true;
}

void readSessionInput() {
  while (Serial.available() && !relayStarted) {
    char c = (char)Serial.read();
    if (c == '\r' || c == '\n') {
      if (!inputLine.length() && !inputOverflow) continue;
      bool valid = !inputOverflow && inputLine.length() == 76 && inputLine[43] == ' ';
      String key = valid ? inputLine.substring(0, 43) : String();
      String seed = valid ? inputLine.substring(44) : String();
      inputLine = "";
      inputOverflow = false;
      if (!valid || !validKey(key) || !isUpperHex(seed, 32)) {
        Serial.println("Invalid session input.");
        continue;
      }
      relayKey = key;
      sessionSeed = seed;
      if (!deriveKey("ntfy", sessionSeed, "", sessionKey)) {
        Serial.println("Session key derivation failed.");
        continue;
      }
      relayKey = "";
      lastSeq = 0;
      String topic = sessionSeed;
      topic.toLowerCase();
      relayPath = "/fpga-cnn-" + topic + "/ws";
      // Outer TLS is not verified by this simulator. AES-GCM authenticates
      // and encrypts all packets; neither key nor plaintext is sent.
      webSocket.beginSSL(WS_HOST, 443, relayPath.c_str(), "", "");
      webSocket.onEvent(onWebSocketEvent);
      webSocket.setReconnectInterval(5000);
      relayStarted = true;
      Serial.println("Connecting to encrypted ntfy topic.");
    } else if (inputLine.length() < 76) {
      inputLine += c;
    } else {
      inputOverflow = true;
    }
  }
}

void loop() {
  if (!relayStarted) readSessionInput();
  else webSocket.loop();
  delay(1);
}
