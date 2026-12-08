// Tracker settings (from Traccar device attributes) and one-off commands (from an ntfy topic).
#pragma once
#include <stdint.h>

namespace ec {

struct Settings {
    // Charge control master switch (the firmware must also be built with ALLOW_CHARGE_CONTROL).
    bool chargeControl = false;
    // Balance assist: at assistPct, lower the current to assistAcA / assistDcA.
    bool assistEnabled = false;
    int assistPct = 80;
    int assistAcA = 4;
    int assistDcA = 20;
    // Balance goal: once the cell spread holds at or under goalMv for 2 min above assistPct.
    bool goalEnabled = false;
    int goalMv = 20;
    bool stopAtGoal = false;
    // Charge planner: be at planFinal % by planReadyBy (minutes after local midnight, -1 = off).
    int planReadyBy = -1;
    int planFinal = 100;
    bool planBalanceHour = false;
    /// Skip the plan when the ready time is further away than this (a daytime top-up).
    int planWindowH = 14;
    double capacityKWh = 21.5;
    // Reporting.
    int ridingSec = 30;
    int chargingSec = 120;   // commands arrive instantly either way; this is the map/history rate
    int parkedMin = 360;   // heartbeat while parked; motion wakes it sooner
    /// Changes whenever a plan-relevant setting changes, so a new plan is applied.
    uint32_t planHash() const;
};

/// Reads the attributes of the first device in a Traccar /api/devices reply into `out`.
/// Unknown or malformed attributes keep their current values. Returns false on bad JSON.
bool parseTraccarDevice(const char* json, Settings& out);

/// "HH:MM" -> minutes after midnight, or -1.
int parseClock(const char* s);

/// Seconds from `epochUtc` to the next local `minuteOfDay` (tzMin = local - UTC, minutes).
int64_t secondsUntil(int64_t epochUtc, int tzMin, int minuteOfDay);

struct Command {
    enum Kind { None, SetAmps, Stop, Limit, Plan, PlanOff, Status } kind = None;
    int value = 0;
};

/// Parses a command message: "set 6", "6a", "stop", "limit 90", "plan 07:00", "plan off", "status".
Command parseCommand(const char* text);

/// Days-from-civil: UTC calendar time -> Unix seconds.
int64_t toEpoch(int year, int month, int day, int hour, int minute, int second);

}  // namespace ec
