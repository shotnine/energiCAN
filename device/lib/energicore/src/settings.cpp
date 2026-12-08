#include "settings.h"
#include <ArduinoJson.h>
#include <ctype.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

namespace ec {

uint32_t Settings::planHash() const {
    uint32_t h = 2166136261u;
    auto mix = [&](int32_t v) { h = (h ^ uint32_t(v)) * 16777619u; };
    mix(planReadyBy); mix(planFinal); mix(planBalanceHour); mix(planWindowH); mix(int(capacityKWh * 10));
    mix(assistPct); mix(assistAcA); mix(assistDcA);
    return h;
}

static bool readBool(JsonVariantConst v, bool& out) {
    if (v.is<bool>()) { out = v.as<bool>(); return true; }
    if (v.is<int>()) { out = v.as<int>() != 0; return true; }
    if (v.is<const char*>()) {
        const char* s = v.as<const char*>();
        if (!strcasecmp(s, "true") || !strcmp(s, "1") || !strcasecmp(s, "on") || !strcasecmp(s, "yes")) { out = true; return true; }
        if (!strcasecmp(s, "false") || !strcmp(s, "0") || !strcasecmp(s, "off") || !strcasecmp(s, "no")) { out = false; return true; }
    }
    return false;
}

static bool readNum(JsonVariantConst v, double& out) {
    if (v.is<double>() || v.is<long>()) { out = v.as<double>(); return true; }
    if (v.is<const char*>()) {
        const char* s = v.as<const char*>();
        char* end;
        double d = strtod(s, &end);
        if (end != s && *end == 0) { out = d; return true; }
    }
    return false;
}

static void readInt(JsonVariantConst a, const char* key, int& out, int lo, int hi) {
    double d;
    if (readNum(a[key], d) && d >= lo && d <= hi) out = int(d);
}

int parseClock(const char* s) {
    if (!s) return -1;
    int h, m;
    char tail;
    if (sscanf(s, "%d:%d%c", &h, &m, &tail) != 2) return -1;
    if (h < 0 || h > 23 || m < 0 || m > 59) return -1;
    return h * 60 + m;
}

int64_t secondsUntil(int64_t epochUtc, int tzMin, int minuteOfDay) {
    int64_t local = epochUtc + int64_t(tzMin) * 60;
    int64_t sinceMidnight = ((local % 86400) + 86400) % 86400;
    int64_t target = int64_t(minuteOfDay) * 60;
    int64_t d = target - sinceMidnight;
    if (d <= 0) d += 86400;
    return d;
}

int64_t toEpoch(int y, int m, int d, int hh, int mm, int ss) {
    y -= m <= 2;
    int64_t era = (y >= 0 ? y : y - 399) / 400;
    int64_t yoe = y - era * 400;
    int64_t doy = (153 * (m + (m > 2 ? -3 : 9)) + 2) / 5 + d - 1;
    int64_t doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
    int64_t days = era * 146097 + doe - 719468;
    return days * 86400 + hh * 3600 + mm * 60 + ss;
}

bool parseTraccarDevice(const char* json, Settings& out) {
    JsonDocument doc;
    if (deserializeJson(doc, json)) return false;
    JsonVariantConst dev = doc.is<JsonArrayConst>() ? doc[0].as<JsonVariantConst>() : doc.as<JsonVariantConst>();
    if (dev.isNull()) return false;
    JsonVariantConst a = dev["attributes"];
    if (a.isNull()) return true;

    readBool(a["chargeControl"], out.chargeControl);
    readBool(a["assistEnabled"], out.assistEnabled);
    readInt(a, "assistPct", out.assistPct, 50, 100);
    readInt(a, "assistAcA", out.assistAcA, 1, 64);
    readInt(a, "assistDcA", out.assistDcA, 1, 255);
    readBool(a["goalEnabled"], out.goalEnabled);
    readInt(a, "goalMv", out.goalMv, 5, 50);
    readBool(a["stopAtGoal"], out.stopAtGoal);

    JsonVariantConst ready = a["planReadyBy"];
    if (ready.is<const char*>()) {
        const char* s = ready.as<const char*>();
        if (!*s || !strcasecmp(s, "off")) out.planReadyBy = -1;
        else { int m = parseClock(s); if (m >= 0) out.planReadyBy = m; }
    }
    readInt(a, "planFinal", out.planFinal, 50, 100);
    readBool(a["planBalanceHour"], out.planBalanceHour);
    readInt(a, "planWindowH", out.planWindowH, 1, 24);
    double cap;
    if (readNum(a["capacityKWh"], cap) && cap >= 5 && cap <= 40) out.capacityKWh = cap;
    readInt(a, "ridingSec", out.ridingSec, 10, 3600);
    readInt(a, "chargingSec", out.chargingSec, 15, 3600);
    readInt(a, "parkedMin", out.parkedMin, 15, 1440);
    return true;
}

Command parseCommand(const char* text) {
    Command c;
    if (!text) return c;
    char buf[48];
    size_t n = 0;
    while (*text && isspace((unsigned char)*text)) text++;
    for (; *text && n < sizeof(buf) - 1; text++) buf[n++] = char(tolower((unsigned char)*text));
    while (n && isspace((unsigned char)buf[n - 1])) n--;
    buf[n] = 0;

    if (!strcmp(buf, "stop")) { c.kind = Command::Stop; return c; }
    if (!strcmp(buf, "status")) { c.kind = Command::Status; return c; }
    if (!strcmp(buf, "plan off")) { c.kind = Command::PlanOff; return c; }
    if (!strncmp(buf, "plan ", 5)) {
        int m = parseClock(buf + 5);
        if (m >= 0) { c.kind = Command::Plan; c.value = m; }
        return c;
    }
    // A number with an optional unit, and nothing else after it.
    auto number = [](const char* p, const char* unit, int& v) {
        while (*p == ' ') p++;
        if (!isdigit((unsigned char)*p)) return false;
        char* end;
        long n = strtol(p, &end, 10);
        while (*end == ' ') end++;
        if (*end && strcmp(end, unit)) return false;
        v = int(n);
        return n >= 0 && n <= 1000;
    };
    int v;
    const char* rest = !strncmp(buf, "set ", 4) ? buf + 4 : buf;
    if (number(rest, "a", v)) {
        if (v >= 1 && v <= 255 && (rest != buf || strchr(buf, 'a'))) { c.kind = Command::SetAmps; c.value = v; }
        return c;
    }
    if (!strncmp(buf, "limit ", 6) && number(buf + 6, "%", v)) {
        c.kind = Command::Limit;   // range is checked when it is sent
        c.value = v;
    }
    return c;
}

}  // namespace ec
