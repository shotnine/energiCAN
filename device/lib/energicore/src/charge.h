// Port of energiCAN's Model/Charging.swift (ChargeController): charge-manager decoding,
// the VCU command frames, balance assist, balance goal, the charge planner and ETA.
// Nothing here touches hardware; the device passes a Bus and the time in.
#pragma once
#include <math.h>
#include "bike.h"
#include "frame.h"
#include "planner.h"
#include "settings.h"

namespace ec {

enum class Session { Unknown, None, AC, DC };
const char* sessionName(Session s);

struct ChargeState {
    Session session = Session::Unknown;
    float acCommittedA = NAN;   // 0x10A b7 / 7
    int acSelectedA = -1;       // last AC value on 0x121
    int acCeilingA = -1;        // 0x121 0x1A b4
    int acSupplyA = -1;         // 0x620 b1
    int dcTargetA = -1;         // 0x615 b2
    int dcSelectedA = -1;       // last DC value on 0x121
    int dcCeilingA = -1;        // 0x121 0x18 b4, or 0x625 b2
    int dcStationA = -1;        // 0x620 b0
    int socLimitPct = -1;       // 0x121 0x2C b2
    int inletPresent = -1;      // 0x610 b0 bit 3
    int inletLocked = -1;       // 0x610 b0 bit 4
    bool charging() const { return session == Session::AC || session == Session::DC; }
};

enum class EventKind {
    ChargeStarted, ChargeEnded, CableUnplugged,
    AssistApplied, AssistFailed, GoalReached,
    PlanApplied, PlanFailed, CommandResult,
};

struct Event {
    EventKind kind;
    bool important;      // notify with high priority
    char text[200];
};

struct CmdResult {
    bool sent = false;    // frames went on the bus
    bool ok = false;      // the bike acknowledged (or no ack expected)
    char text[160] = {0};
};

struct Eta {
    bool valid = false;
    double hours = NAN;     // to targetPct
    int targetPct = 100;
    double kw = NAN;        // smoothed charge power
};

class ChargeController {
public:
    static constexpr int kAcFallbackCeiling = 15;   // the only AC ceiling captured on the reference bike
    static constexpr uint32_t kSessionFreshMs = 20000;

    ChargeController(Bus& bus, bool compiledAllowed) : bus_(bus), compiledAllowed_(compiledAllowed) {}

    // Decoding ---------------------------------------------------------------
    /// Whether a frame carries something ingest() uses (same conditions as ingest),
    /// so a receive task can keep just the latest useful frame per ID.
    static bool wanted(const Frame& f);
    void ingest(const Frame& f, uint32_t nowMs);
    /// Works out the session from the latest 0x610 and raises start/end events.
    void publish(uint32_t nowMs, const BikeState& bike);
    const ChargeState& state() const { return state_; }

    // Automation -------------------------------------------------------------
    /// Runs the planner, balance assist, balance goal and the ETA. Call about once a second.
    /// `epochUtc` is 0 when the time is unknown (the planner then waits).
    void tick(uint32_t nowMs, int64_t epochUtc, int tzMin, const BikeState& bike, const Settings& s);

    // Commands ---------------------------------------------------------------
    bool controlsAllowed(const Settings& s) const { return compiledAllowed_ && s.chargeControl; }
    CmdResult setCurrent(bool dc, int amps, const Settings& s, bool automatic = false);
    CmdResult stopCharging(const Settings& s);
    CmdResult setSocLimit(int pct, const Settings& s);
    CmdResult readSocLimit(const Settings& s);
    /// A one-off command from the phone. Plan / PlanOff change the plan override.
    CmdResult run(const Command& c, const Settings& s, const BikeState& bike);

    // Status -----------------------------------------------------------------
    int acCeiling() const { return state_.acCeilingA > 0 ? state_.acCeilingA : kAcFallbackCeiling; }
    int dcCeiling() const { return state_.dcCeilingA; }
    /// The current the bike is set to in this session, or -1.
    int currentSetpoint() const;
    const Eta& eta() const { return eta_; }
    const char* assistStatus() const { return assistStatus_; }
    const char* goalStatus() const { return goalStatus_; }
    const char* planStatus() const { return planStatus_; }
    /// Plan override from the "plan HH:MM" command: -1 none, -2 off, else minute of day.
    int planOverride() const { return planOverride_; }
    int effectivePlanReadyBy(const Settings& s) const;
    bool assistActive(const Settings& s) const { return s.assistEnabled || planApplied_; }

    // Events -----------------------------------------------------------------
    bool popEvent(Event& out);

    /// Every frame that goes on the bus, for the audit log. Optional.
    void (*onTransmit)(const Frame* frames, int count, const char* title, const char* result) = nullptr;

private:
    void decodeCommand(const uint8_t* d);
    void resetForNewSession();
    void push(EventKind k, bool important, const char* fmt, ...);
    CmdResult send(const char* title, const Frame* frames, int count, const Settings& s,
                   bool (*ack)(const Frame&, const void*), const void* ctx);
    void evaluatePlan(uint32_t nowMs, int64_t epochUtc, int tzMin, const BikeState& bike, const Settings& s);
    void evaluateAssist(uint32_t nowMs, const BikeState& bike, const Settings& s);
    void evaluateGoal(uint32_t nowMs, const BikeState& bike, const Settings& s);
    void updateEta(uint32_t nowMs, const BikeState& bike, const Settings& s);

    Bus& bus_;
    bool compiledAllowed_;
    ChargeState live_;
    ChargeState state_;
    int sessionByte_ = -1;
    uint32_t sessionMs_ = 0;
    float sessionStartSoc_ = NAN;

    bool assistDone_ = false;
    int assistAttempts_ = 0;
    uint32_t assistLastMs_ = 0;
    bool assistTried_ = false;
    char assistStatus_[96] = {0};

    bool goalDone_ = false;
    bool goalHolding_ = false;
    uint32_t goalSinceMs_ = 0;
    char goalStatus_[96] = {0};

    bool planApplied_ = false;
    uint32_t planHash_ = 0;
    int planAttempts_ = 0;
    uint32_t planLastMs_ = 0;
    int planOverride_ = -1;
    char planStatus_[160] = {0};

    Eta eta_;
    uint32_t etaLastMs_ = 0;

    static constexpr int kEvents = 8;
    Event events_[kEvents];
    int evHead_ = 0, evCount_ = 0;
};

}  // namespace ec
