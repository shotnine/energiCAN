// energiCAN Tracker: battery-powered CAN + GPS over LTE-M with remote charge control.
// GPL-3.0, part of energiCAN (github.com/shotnine/energiCAN).
//
//   Bike power present  -> awake: read CAN, run charge automation, report every
//                          ridingSec / chargingSec, accept ntfy commands while charging.
//   Bike power gone     -> deep sleep (cell recharges only while bike power is present).
//   Timer wake          -> heartbeat report every parkedMin, back to sleep.
//   Motion wake         -> unless the key comes on within 30 s: movement alarm, then
//                          report every MOVING_REPORT_S until still.
#include <Arduino.h>
#include <ArduinoJson.h>
#include <Preferences.h>
#include <Wire.h>
#include <driver/rtc_io.h>
#include <esp_sleep.h>
#include "board.h"
#include "bike.h"
#include "can_task.h"
#include "charge.h"
#include "modem.h"
#include "motion.h"
#include "net.h"
#include "power.h"
#include "settings.h"

using namespace ec;

static can::TwaiBus bus;
static ChargeController charge(bus, ALLOW_CHARGE_CONTROL != 0);
static BikeState bike;
static Settings settings;
static Preferences prefs;
static net::Stream cmdStream;
static char lastCmd[160] = "";

// Kept through deep sleep.
RTC_DATA_ATTR static float lastLat = 0, lastLon = 0;
RTC_DATA_ATTR static bool haveFix = false;
RTC_DATA_ATTR static bool lowCellSent = false;
RTC_DATA_ATTR static char queue[6][640];   // reports that couldn't be sent yet
RTC_DATA_ATTR static int qHead = 0, qCount = 0;

static const uint32_t kSettingsVersion = 2;
static const int64_t kCmdMaxAge = 10 * 60;        // seconds
static const int64_t kPlanCmdMaxAge = 12 * 3600;  // "plan 07:00" can be sent hours ahead

static void log(const char* fmt, ...) {
    char b[256];
    va_list ap;
    va_start(ap, fmt);
    vsnprintf(b, sizeof b, fmt, ap);
    va_end(ap);
    Serial.printf("[%7lu] %s\n", (unsigned long)(millis() / 1000), b);
}

// MARK: - Settings

static void loadSettings() {
    if (prefs.getUInt("setv", 0) == kSettingsVersion && prefs.getBytesLength("set") == sizeof(Settings))
        prefs.getBytes("set", &settings, sizeof(Settings));
    prefs.getString("lastCmd", lastCmd, sizeof lastCmd);
}

static void fetchSettings() {
    if (!*TRACCAR_TOKEN) return;
    String url = String(TRACCAR_API_URL) + "/api/devices?uniqueId=" + net::encode(DEVICE_ID);
    String auth = String("Bearer ") + TRACCAR_TOKEN;
    String body;
    int st = net::request("GET", url.c_str(), nullptr, nullptr, auth.c_str(), &body);
    if (st != 200) { log("settings: HTTP %d", st); return; }
    Settings next = settings;
    if (!parseTraccarDevice(body.c_str(), next)) { log("settings: bad reply"); return; }
    if (memcmp(&next, &settings, sizeof(Settings)) != 0) {
        settings = next;
        prefs.putUInt("setv", kSettingsVersion);
        prefs.putBytes("set", &settings, sizeof(Settings));
        log("settings updated (chargeControl=%d assist=%d@%d%% goal=%d plan=%d)", settings.chargeControl,
            settings.assistEnabled, settings.assistPct, settings.goalEnabled, settings.planReadyBy);
    }
}

// MARK: - Notifications (ntfy)

struct Note { char text[200]; bool important; };
static Note notes[6];
static int nHead = 0, nCount = 0;

static void notify(const char* text, bool important) {
    log("notify: %s", text);
    Note& n = notes[(nHead + nCount) % 6];
    if (nCount == 6) nHead = (nHead + 1) % 6; else nCount++;
    snprintf(n.text, sizeof n.text, "%s", text);
    n.important = important;
}

static void flushNotifications() {
    while (nCount && modem::attached()) {
        Note& n = notes[nHead];
        String url = String(NTFY_URL) + "/" + NTFY_TOPIC;
        const char* hdr[3][2] = {{"Title", "energiCAN"}, {"Priority", n.important ? "high" : "default"},
                                 {"Tags", n.important ? "motorcycle,warning" : "motorcycle"}};
        String auth = *NTFY_TOKEN ? String("Bearer ") + NTFY_TOKEN : String();
        int st = net::request("POST", url.c_str(), n.text, "text/plain", auth.c_str(), nullptr, hdr, 3);
        if (st < 200 || st >= 300) { log("ntfy: HTTP %d", st); return; }
        nHead = (nHead + 1) % 6;
        nCount--;
    }
}

// MARK: - Commands (ntfy command topic)

static void onCommandLine(const char* line, void*) {
    JsonDocument doc;
    if (deserializeJson(doc, line)) return;
    if (strcmp(doc["event"] | "", "message") != 0) return;
    const char* id = doc["id"] | "";
    int64_t sent = doc["time"] | (int64_t)0;
    const char* msg = doc["message"] | "";
    prefs.putString("cmdId", id);   // never run the same message twice
    Command c = parseCommand(msg);
    int64_t now = modem::epoch();
    int64_t maxAge = c.kind == Command::Plan || c.kind == Command::PlanOff ? kPlanCmdMaxAge : kCmdMaxAge;
    char out[220];
    if (now == 0) {
        snprintf(out, sizeof out, "Ignored \"%s\": the tracker's clock isn't set yet.", msg);
    } else if (now - sent > maxAge) {
        snprintf(out, sizeof out, "Ignored \"%s\": sent %lld min ago.", msg, (long long)((now - sent) / 60));
    } else {
        CmdResult r = charge.run(c, settings, bike);
        snprintf(out, sizeof out, "%s", r.text);
        snprintf(lastCmd, sizeof lastCmd, "%s: %s", msg, r.text);
        prefs.putString("lastCmd", lastCmd);
    }
    notify(out, false);
}

static void serviceCommands(bool wanted) {
    static uint32_t lastTry = 0;
    if (!wanted || !modem::attached()) {
        if (cmdStream.isOpen()) cmdStream.close();
        return;
    }
    if (!cmdStream.isOpen()) {
        if (lastTry && millis() - lastTry < 30000) return;
        lastTry = millis();
        String since = prefs.getString("cmdId", "");
        if (!since.length()) since = "10m";
        String url = String(NTFY_URL) + "/" + NTFY_CMD_TOPIC + "/json";
        String auth = *NTFY_TOKEN ? String("Bearer ") + NTFY_TOKEN : String();
        if (!cmdStream.open(url.c_str(), since.c_str(), auth.c_str())) { log("commands: can't connect"); return; }
        log("commands: listening");
    }
    cmdStream.poll(onCommandLine, nullptr);
}

// MARK: - Reports (Traccar OsmAnd)

static void add(String& q, const char* key, const char* value) {
    q += '&'; q += key; q += '='; q += net::encode(value);
}
static void add(String& q, const char* key, double v, int decimals) {
    if (isnan(v)) return;
    char b[24];
    snprintf(b, sizeof b, "%.*f", decimals, v);
    add(q, key, b);
}

static String buildReport(const modem::Fix* fix, const char* alarm) {
    String q = String("id=") + net::encode(DEVICE_ID);
    int64_t t = modem::epoch();
    if (t) add(q, "timestamp", double(t), 0);
    if (fix && fix->valid) {
        add(q, "lat", fix->lat, 6); add(q, "lon", fix->lon, 6);
        add(q, "speed", fix->speedKn, 1); add(q, "altitude", fix->alt, 0);
        add(q, "hdop", fix->hdop, 1); add(q, "sat", fix->sats, 0);
    } else {
        add(q, "lat", lastLat, 6); add(q, "lon", lastLon, 6);
        add(q, "valid", "false");
    }
    add(q, "batt", power::cellPct(), 0);
    add(q, "cellTemp", power::cellTempC(), 0);
    bool on = power::bikePower();
    add(q, "ignition", on ? "true" : "false");
    if (alarm) add(q, "alarm", alarm);
    if (on && can::lastFrameMs() && millis() - can::lastFrameMs() < 10000) {
        const ChargeState& cs = charge.state();
        add(q, "soc", bike.soc, 0);
        add(q, "range", bike.rangeKm, 0);
        add(q, "energy", bike.energyKWh, 2);
        add(q, "packV", bike.packV, 1);
        add(q, "packA", bike.packA, 1);
        add(q, "bikeSpeed", bike.speedKmh, 0);
        if (!isnan(bike.odometerKm)) add(q, "odometer", bike.odometerKm * 1000, 0);   // Traccar wants metres
        add(q, "battTemp", bike.battTemp, 0);
        add(q, "cellMin", bike.cellMin, 3);
        add(q, "cellMax", bike.cellMax, 3);
        add(q, "spreadMv", bike.spreadMv(), 0);
        add(q, "chargeSession", sessionName(cs.session));
        if (cs.charging()) {
            add(q, "kW", charge.eta().kw, 2);
            add(q, "setA", charge.currentSetpoint(), 0);
            if (cs.inletLocked >= 0) add(q, "cableLocked", cs.inletLocked ? "true" : "false");
            if (cs.socLimitPct >= 0) add(q, "limit", cs.socLimitPct, 0);
            if (charge.eta().valid) {
                add(q, "etaMin", charge.eta().hours * 60, 0);
                if (t) {
                    int64_t at = t + int64_t(charge.eta().hours * 3600) + modem::tzMinutes() * 60;
                    char hm[8];
                    snprintf(hm, sizeof hm, "%02d:%02d", int((at / 3600) % 24), int((at / 60) % 60));
                    add(q, "etaAt", hm);
                }
            }
            if (*charge.assistStatus()) add(q, "assist", charge.assistStatus());
            if (*charge.goalStatus()) add(q, "goal", charge.goalStatus());
            if (*charge.planStatus()) add(q, "plan", charge.planStatus());
        }
    }
    if (*lastCmd) add(q, "lastCmd", lastCmd);
    return q;
}

static bool sendQuery(const String& q) {
    String url = String(TRACCAR_REPORT_URL) + (strchr(TRACCAR_REPORT_URL, '?') ? "&" : "?") + q;
    int st = net::request("GET", url.c_str(), nullptr, nullptr, nullptr, nullptr);
    return st >= 200 && st < 300;
}

static void report(const modem::Fix* fix, const char* alarm = nullptr) {
    // Older reports first, so Traccar's history stays in order.
    while (qCount && modem::attached()) {
        if (!sendQuery(String(queue[qHead]))) break;
        qHead = (qHead + 1) % 6;
        qCount--;
    }
    String q = buildReport(fix, alarm);
    if (qCount == 0 && modem::attached() && sendQuery(q)) { log("report sent"); return; }
    if (q.length() >= sizeof queue[0]) return;   // too long to keep; the next one will do
    if (qCount == 6) { qHead = (qHead + 1) % 6; qCount--; }
    strcpy(queue[(qHead + qCount) % 6], q.c_str());
    qCount++;
    log("report queued (%d waiting)", qCount);
}

static modem::Fix locate(uint32_t timeoutMs) {
    modem::Fix f;
    if (modem::gnssFix(f, timeoutMs)) {
        lastLat = f.lat; lastLon = f.lon; haveFix = true;
        log("fix %.5f,%.5f (%d sats)", f.lat, f.lon, f.sats);
    } else {
        log("no fix");
    }
    // GNSS may have paused the data connection; make sure it's back.
    modem::attach(30000);
    return f;
}

// MARK: - Sleep

[[noreturn]] static void goSleep(uint32_t seconds) {
    log("sleep %lu s", (unsigned long)seconds);
    can::end();
    net::closeAll();
    modem::powerOff();
    power::modemRails(false);
    motion::arm();
    power::armWake();
    Serial.flush();
    rtc_gpio_pullup_en((gpio_num_t)BOARD_PMU_IRQ);
    esp_sleep_enable_ext0_wakeup((gpio_num_t)BOARD_PMU_IRQ, 0);   // bike power came on
#if HAS_ACCEL
    rtc_gpio_pulldown_en((gpio_num_t)PIN_ACCEL_INT);
    esp_sleep_enable_ext1_wakeup(1ULL << PIN_ACCEL_INT, ESP_EXT1_WAKEUP_ANY_HIGH);   // moved
#endif
    if (seconds) esp_sleep_enable_timer_wakeup(uint64_t(seconds) * 1000000ULL);
    esp_deep_sleep_start();
}

static uint32_t parkedSleepSeconds() {
    int pct = power::cellPct();
    if (pct >= 0 && pct < 5) return 0;   // only bike power wakes it now
    uint32_t s = uint32_t(settings.parkedMin) * 60;
    return pct >= 0 && pct < LOW_CELL_PCT ? s * 4 : s;
}

static void checkLowCell() {
    int pct = power::cellPct();
    if (pct >= 0 && pct < LOW_CELL_PCT && !lowCellSent) {
        char b[96];
        snprintf(b, sizeof b, "Tracker cell low (%d %%). It recharges when the bike is on.", pct);
        notify(b, true);
        report(nullptr, "lowBattery");
        lowCellSent = true;
    } else if (pct >= LOW_CELL_PCT + 10) {
        lowCellSent = false;
    }
}

// MARK: - Modes

static void ingestFrame(const Frame& f, uint32_t ms, void*) {
    decodeBike(bike, f, ms);
    charge.ingest(f, ms);
}

[[noreturn]] static void runAwake() {
    log("awake: bike power");
    power::modemRails(true);
    if (!can::begin()) log("CAN failed to start");
    modem::powerOn();
    uint32_t lastReport = 0, lastSettings = 0, lastFixMs = 0, lastTick = 0, lastAttach = 0, lastPower = 0, offSince = 0;
    bool wasCharging = false;
    for (;;) {
        uint32_t now = millis();
        can::drain(ingestFrame, nullptr);
        charge.publish(now, bike);
        if (now - lastTick >= 1000) {
            lastTick = now;
            charge.tick(now, modem::epoch(), modem::tzMinutes(), bike, settings);
        }
        Event e;
        bool urgent = false;
        while (charge.popEvent(e)) { notify(e.text, e.important); urgent = true; }

        bool charging = charge.state().charging();
        if (charging != wasCharging) { urgent = true; wasCharging = charging; }

        if (!modem::attached() && (!lastAttach || now - lastAttach > 60000)) {
            lastAttach = now;
            if (modem::attach(60000)) { log("attached"); fetchSettings(); lastSettings = millis(); }
            else log("attach failed");
        }
        if (modem::attached()) {
            flushNotifications();
            uint32_t interval = uint32_t(charging ? settings.chargingSec : settings.ridingSec) * 1000;
            if (!lastReport || urgent || now - lastReport >= interval) {
                modem::Fix fix;
                bool riding = !charging && !isnan(bike.speedKmh) && bike.speedKmh > 3;
                if (riding || !haveFix || now - lastFixMs > 30 * 60000 || !lastFixMs) {
                    fix = locate(haveFix ? 10000 : 60000);
                    lastFixMs = millis();
                }
                report(&fix);
                lastReport = millis();
                if (millis() - lastSettings > 5 * 60000) { fetchSettings(); lastSettings = millis(); }
            }
            serviceCommands(charging);   // set/stop/limit are refused inside unless charge control is on
        }
        if (now - lastPower > 5000) { lastPower = now; power::update(); }

        if (power::bikePower()) offSince = 0;
        else if (!offSince) offSince = now;
        else if (now - offSince > POWER_OFF_GRACE_S * 1000UL) break;
        delay(20);
    }
    log("bike power gone");
    can::end();
    if (modem::attached()) {
        modem::Fix fix = locate(30000);
        report(&fix);   // ignition=false
        flushNotifications();
    }
    goSleep(parkedSleepSeconds());
}

[[noreturn]] static void runMoving() {
    // Getting on the bike moves it too: give the key 30 s before calling it a theft.
    for (int i = 0; i < 30; i++) {
        if (power::bikePower()) runAwake();
        delay(1000);
    }
    log("moved while parked");
    power::modemRails(true);
    modem::attach(90000);
    modem::Fix fix = locate(90000);
    notify("Bike moved while parked!", true);
    report(&fix, "movement");
    flushNotifications();
    uint32_t lastReport = millis(), stillSince = millis();
    for (;;) {
        if (power::bikePower()) runAwake();
        if (motion::moved()) stillSince = millis();
        if (millis() - stillSince > MOVING_STILL_S * 1000UL) break;
        int pct = power::cellPct();
        if (pct >= 0 && pct < 5) break;
        if (millis() - lastReport > MOVING_REPORT_S * 1000UL) {
            modem::attach(60000);
            modem::Fix f = locate(30000);
            report(&f);
            flushNotifications();
            lastReport = millis();
        }
        delay(1000);
    }
    log("still again");
    goSleep(parkedSleepSeconds());
}

[[noreturn]] static void runParked() {
    log("parked heartbeat");
    int pct = power::cellPct();
    if (pct >= 0 && pct < 5) goSleep(0);
    power::modemRails(true);
    if (modem::attach(90000)) {
        fetchSettings();
        modem::Fix fix = locate(haveFix ? 30000 : 90000);
        report(&fix);
        checkLowCell();
        flushNotifications();
    }
    goSleep(parkedSleepSeconds());
}

void setup() {
    Serial.begin(115200);
    delay(200);
    Wire.begin(BOARD_I2C_SDA, BOARD_I2C_SCL);
    prefs.begin("tracker");
    loadSettings();
    if (!power::begin()) log("AXP2101 not found");
    motion::begin();
    esp_sleep_wakeup_cause_t cause = esp_sleep_get_wakeup_cause();
    log("boot: wake cause %d, cell %d %%, bike power %d, charge control %s", cause, power::cellPct(),
        power::bikePower(), ALLOW_CHARGE_CONTROL ? "built in" : "off");
    if (power::bikePower()) runAwake();
    if (cause == ESP_SLEEP_WAKEUP_EXT1) runMoving();
    runParked();
}

void loop() {}
