#include "modem.h"
#include <Arduino.h>
#include "board.h"
#include "settings.h"

namespace modem {

static TinyGsm modemObj(Serial1);
static bool on = false;
static int64_t baseEpoch = 0;
static uint32_t baseMs = 0;
static int tz = 0;

TinyGsm& gsm() { return modemObj; }
bool isOn() { return on; }

static void pulsePower() {
    digitalWrite(BOARD_MODEM_PWR, LOW);
    delay(100);
    digitalWrite(BOARD_MODEM_PWR, HIGH);
    delay(1000);
    digitalWrite(BOARD_MODEM_PWR, LOW);
}

bool powerOn() {
    if (on) return true;
    Serial1.begin(115200, SERIAL_8N1, BOARD_MODEM_RXD, BOARD_MODEM_TXD);
    pinMode(BOARD_MODEM_PWR, OUTPUT);
    pinMode(BOARD_MODEM_DTR, OUTPUT);
    digitalWrite(BOARD_MODEM_DTR, LOW);   // keep the UART awake
    if (!modemObj.testAT(500)) pulsePower();
    for (int i = 0; i < 20; i++) {
        if (modemObj.testAT(1000)) { on = true; break; }
        if (i == 9) pulsePower();
    }
    if (!on) return false;
    modemObj.sendAT("E0");
    modemObj.waitResponse();
    modemObj.sendAT("+CLTS=1");   // take the time (and zone) from the network
    modemObj.waitResponse();
    modemObj.setNetworkMode(38);  // LTE only
    modemObj.setPreferredMode(1); // LTE-M (Cat-M1)
    return true;
}

void powerOff() {
    if (!on) return;
    modemObj.gprsDisconnect();
    modemObj.poweroff();
    on = false;
}

static void syncNetworkTime() {
    int y, mo, d, h, mi, s;
    float zone;
    if (!modemObj.getNetworkTime(&y, &mo, &d, &h, &mi, &s, &zone) || y < 2024) return;
    tz = int(zone * 60);
    baseEpoch = ec::toEpoch(y, mo, d, h, mi, s) - int64_t(tz) * 60;   // CCLK is local time
    baseMs = millis();
}

bool attach(uint32_t timeoutMs) {
    if (!on && !powerOn()) return false;
    if (modemObj.isGprsConnected()) return true;
    if (!modemObj.waitForNetwork(timeoutMs, true)) return false;
    if (!modemObj.gprsConnect(APN)) return false;
    syncNetworkTime();
    return true;
}

bool attached() { return on && modemObj.isGprsConnected(); }

bool gnssFix(Fix& out, uint32_t timeoutMs) {
    out = Fix();
    if (!on && !powerOn()) return false;
#if GNSS_PAUSE_RADIO
    modemObj.gprsDisconnect();
    modemObj.sendAT("+CFUN=0");
    modemObj.waitResponse(5000);
#endif
    modemObj.sendAT("+CGNSMOD=1,1,0,1,0");   // GPS + GLONASS + Galileo
    modemObj.waitResponse();
    modemObj.enableGPS();
    uint32_t t0 = millis();
    while (millis() - t0 < timeoutMs) {
        float lat, lon, spd, alt, acc;
        int vsat, usat, y, mo, d, h, mi, s;
        if (modemObj.getGPS(&lat, &lon, &spd, &alt, &vsat, &usat, &acc, &y, &mo, &d, &h, &mi, &s)) {
            out.valid = true;
            out.lat = lat; out.lon = lon; out.speedKn = spd; out.alt = alt; out.hdop = acc; out.sats = usat;
            out.epoch = ec::toEpoch(y, mo, d, h, mi, s);
            if (out.epoch > 1700000000) { baseEpoch = out.epoch; baseMs = millis(); }
            break;
        }
        delay(1000);
    }
    modemObj.disableGPS();
#if GNSS_PAUSE_RADIO
    modemObj.sendAT("+CFUN=1");
    modemObj.waitResponse(5000);
#endif
    return out.valid;
}

int64_t epoch() {
    if (!baseEpoch) return 0;
    return baseEpoch + int64_t((millis() - baseMs) / 1000);
}

int tzMinutes() { return tz; }

}  // namespace modem
