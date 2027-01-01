// Physical ESP32 PCN2 diagnostic receiver, low-voltage bench only.
// FPGA recognition is NOT actuation authorization. Default build never applies
// a speech result. Manual per-result confirmation is available only after a
// qualified separate bench build explicitly enables it.
static constexpr bool ENABLE_BENCH_OUTPUTS = false;
#include <Arduino.h>
#include <Wire.h>
#define USE_SSD1306 1
#if USE_SSD1306
  #include <Adafruit_GFX.h>
  #include <Adafruit_SSD1306.h>
  Adafruit_SSD1306 oled(128, 64, &Wire, -1);
  bool oledReady = false;
#endif

static const int LED1 = 18, LED2 = 19, LED3 = 23;
static const int M1_A = 25, M1_B = 26, M2_A = 32, M2_B = 33;
static const int MOTOR_SLEEP = 13;
static const int OLED_SDA = 21, OLED_SCL = 22;
static const int FPGA_RX = 16;          // FPGA PMOD C JC1_P / T6 -> ESP32 RX2
static const int ESP_TX_UNUSED = 17;   // Do NOT connect to FPGA in this build
static const uint8_t MOTOR_PWM_DUTY = 128; // 8-bit PWM: about 50% duty cycle
static const uint32_t UART_TIMEOUT_MS = 150;

HardwareSerial fpga(2);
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
  uint16_t c=0xffff;
  while(n--) { c ^= (uint16_t)(*p++) << 8; for(int i=0;i<8;++i) c=(c&0x8000)?(uint16_t)((c<<1)^0x1021):(uint16_t)(c<<1); }
  return c;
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
#if USE_SSD1306
void refreshDisplay() {
  if (!oledReady) return;
  oled.clearDisplay();
  if (tvOn) {
    oled.setTextSize(1);
    oled.setTextColor(SSD1306_WHITE);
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

// PCN2 = 44 bytes, CRC16-CCITT-FALSE over first 42 bytes, little endian.
static uint8_t packet[44];
static size_t used=0;
static uint32_t lastRxMs=0, pendingAt=0, motorAt=0;
static uint16_t lastSegment=0, pendingSegment=0;
static uint8_t pendingWinner=255;
static bool haveLast=false, locked=false;
static String console;
static bool consoleOverflow=false;

void allOff() {
  setLight(0,false);setLight(1,false);setLight(2,false);
  setFan(0,false);setFan(1,false);tvOn=false;refreshDisplay();
}
void lockOut(const char *why) {
  locked=true;pendingWinner=255;allOff();
  Serial.printf("LOCKOUT: %s; restart only after checking link\n",why);
}
void handleRecord() {
  if (crc16(packet,42)!=readU16LE(packet+42)) {lockOut("CRC");return;}
  uint8_t type=packet[4],reason=packet[5],winner=packet[6];
  uint16_t seg=readU16LE(packet+8);
  if(type<1 || type>3 || packet[7]) {lockOut("format");return;}
  if(type!=1) {
    bool scoresZero=true;
    for(size_t i=10;i<42;i++) if(packet[i]) scoresZero=false;
    if(winner!=255 || !scoresZero || (type==3 && seg!=65535)) {lockOut("invalid diagnostic record");return;}
    pendingWinner=255;
    if(type==3) lockOut("FPGA fault");
    else Serial.printf("REJECT segment=%u reason=%u\n",(unsigned)seg,(unsigned)reason);
    return;
  }
  if(reason!=0 || winner>=12) {lockOut("invalid DONE");return;}
  if(locked) return;
  uint16_t delta=(uint16_t)(seg-lastSegment);
  if(haveLast && (delta==0 || delta>=0x8000)) {Serial.println("duplicate/stale segment ignored");return;}
  haveLast=true;lastSegment=seg;
  pendingWinner=winner;pendingSegment=seg;pendingAt=millis();
  Serial.printf("DIAGNOSTIC %s segment=%u; no output applied\n",NAMES[winner],(unsigned)seg);
  if(ENABLE_BENCH_OUTPUTS) Serial.printf("Manual bench confirm: APPLY %u within 5 s\n",(unsigned)seg);
}
void receiveByte(uint8_t b) {
  static const uint8_t magic[]={'P','C','N','2'};
  lastRxMs=millis();
  if(used<4) {
    if(b==magic[used]) packet[used++]=b;
    else {used=0;if(b==magic[0]) packet[used++]=b;}
    return;
  }
  packet[used++]=b;
  if(used==sizeof(packet)) {handleRecord();used=0;}
}
void handleConsole() {
  if(console=="STOP") {pendingWinner=255;allOff();Serial.println("All bench outputs off");return;}
  if(ENABLE_BENCH_OUTPUTS && !locked && pendingWinner<12 &&
      (uint32_t)(millis()-pendingAt)<5000 && console==String("APPLY ")+String(pendingSegment)) {
    applyWinner(pendingWinner);pendingWinner=255;motorAt=millis();Serial.println("Manually confirmed bench command");
  } else Serial.println("No output applied");
}
void readConsole() {
  while(Serial.available()) {
    char c=(char)Serial.read();
    if(c=='\r'||c=='\n') {
      if(!consoleOverflow && console.length()) handleConsole();
      console="";consoleOverflow=false;
    } else if(!consoleOverflow && console.length()<32) console+=c;
    else consoleOverflow=true;
  }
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
#if USE_SSD1306
  Wire.beginTransmission(0x3C);
  uint8_t detected = Wire.endTransmission() == 0 ? 0x3C : 0;
  if (!detected) {
    Wire.beginTransmission(0x3D);
    if (Wire.endTransmission() == 0) detected = 0x3D;
  }
  if (detected && oled.begin(SSD1306_SWITCHCAPVCC, detected)) {
    oledReady = true;
    Serial.printf("SSD1306 OLED ready at 0x%02X\n", detected);
    refreshDisplay();
  } else Serial.println("WARNING: SSD1306 OLED not found; other devices still work");
#endif
  fpga.begin(115200, SERIAL_8N1, FPGA_RX, ESP_TX_UNUSED);
  Serial.println("READY PCN2 PERSONALIZED DIAGNOSTICS");
  Serial.println("FPGA: JC1_P/T6 -> RX2/GPIO16; common GND; 115200 8N1");
  Serial.println("No automatic actuation. STOP all outputs. Bench mode disabled by default.");
}
void loop() {
  while (fpga.available() > 0) receiveByte((uint8_t)fpga.read());
  if (used && (uint32_t)(millis()-lastRxMs)>UART_TIMEOUT_MS) {used=0;lockOut("partial packet timeout");}
  if (pendingWinner<12 && (uint32_t)(millis()-pendingAt)>=5000) pendingWinner=255;
  if ((fans[0]||fans[1]) && (uint32_t)(millis()-motorAt)>=5000) {
    setFan(0,false);setFan(1,false);Serial.println("Bench motor timeout");
  }
  readConsole();
}
