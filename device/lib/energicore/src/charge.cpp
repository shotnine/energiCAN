#include "charge.h"
#include <stdarg.h>
#include <stdio.h>
#include <string.h>

namespace ec {

const char* sessionName(Session s) {
    switch (s) {
    case Session::AC: return "ac";
    case Session::DC: return "dc";
    case Session::None: return "none";
    default: return "unknown";
    }
}

static bool zeros(const uint8_t* d, int from, int to) {
    for (int i = from; i <= to; i++) if (d[i]) return false;
    return true;
}

static void fmtHours(char* out, size_t n, double h) {
    if (!isfinite(h)) { snprintf(out, n, "-"); return; }
    int mins = int(lround(h * 60));
    if (mins >= 60) snprintf(out, n, "%d h %02d min", mins / 60, mins % 60);
    else snprintf(out, n, "%d min", mins);
}

static void fmtClock(char* out, size_t n, int64_t epochUtc, int tzMin) {
    int64_t local = epochUtc + int64_t(tzMin) * 60;
    int64_t m = (((local / 60) % 1440) + 1440) % 1440;
    snprintf(out, n, "%02d:%02d", int(m / 60), int(m % 60));
}

// MARK: - Decoding

bool ChargeController::wanted(const Frame& f) {
    if (f.len != 8) return false;
    const uint8_t* d = f.d;
    switch (f.id) {
    case 0x610: return d[4] == 0xF1;
    case 0x10A: return true;
    case 0x615: return d[1] == 0x01 && zeros(d, 4, 7);
    case 0x620: return d[3] != 0 && zeros(d, 4, 7);
    case 0x625: return d[1] == 0x01 && d[3] == 0xFF;
    case 0x121: return d[1] == 0xFF;
    default: return false;
    }
}

void ChargeController::ingest(const Frame& f, uint32_t nowMs) {
    if (f.len != 8) return;
    const uint8_t* d = f.d;
    switch (f.id) {
    case 0x610:
        if (d[4] == 0xF1) {
            sessionByte_ = d[7];
            sessionMs_ = nowMs;
            live_.inletPresent = (d[0] & 0x08) ? 1 : 0;
            live_.inletLocked = (d[0] & 0x10) ? 1 : 0;
        }
        break;
    case 0x10A:
        live_.acCommittedA = roundf(float(d[7]) / 7 * 10) / 10;
        break;
    case 0x615:
        if (d[1] == 0x01 && zeros(d, 4, 7)) live_.dcTargetA = d[2];
        break;
    case 0x620:
        if (d[3] != 0 && zeros(d, 4, 7)) { live_.dcStationA = d[0]; live_.acSupplyA = d[1]; }
        break;
    case 0x625:
        if (d[1] == 0x01 && d[3] == 0xFF && live_.dcCeilingA < 0) live_.dcCeilingA = d[2];
        break;
    case 0x121:
        if (d[1] == 0xFF) decodeCommand(d);
        break;
    default:
        break;
    }
}

void ChargeController::decodeCommand(const uint8_t* d) {
    if ((d[0] == 0x18 || d[0] == 0x1A) && d[3] == 1 && zeros(d, 5, 7) && d[2] >= 1 && d[2] <= d[4]) {
        if (d[0] == 0x1A) { live_.acSelectedA = d[2]; live_.acCeilingA = d[4]; }
        else { live_.dcSelectedA = d[2]; live_.dcCeilingA = d[4]; }
    } else if (d[0] == 0x2C && zeros(d, 3, 7) && d[2] <= 100) {
        live_.socLimitPct = d[2];
    }
}

void ChargeController::publish(uint32_t nowMs, const BikeState& bike) {
    ChargeState s = live_;
    if (sessionByte_ >= 0) {
        // The stream visits 0x610 every second or so while charging, and every ~15 s
        // otherwise; 20 s keeps the session from flickering off between visits.
        bool fresh = nowMs - sessionMs_ < kSessionFreshMs;
        s.session = !fresh ? Session::None
                  : sessionByte_ == 0x02 ? Session::AC
                  : sessionByte_ == 0x23 ? Session::DC : Session::None;
    } else {
        s.session = Session::Unknown;
    }
    bool charging = s.charging();
    bool was = state_.charging();
    bool wasPlugged = state_.inletPresent == 1;
    Session before = state_.session;
    state_ = s;

    if (charging && !was) {
        resetForNewSession();
        sessionStartSoc_ = bike.soc;
        if (isnan(bike.soc)) push(EventKind::ChargeStarted, false, "%s charging started.", s.session == Session::DC ? "DC" : "AC");
        else push(EventKind::ChargeStarted, false, "%s charging started at %.0f %%.", s.session == Session::DC ? "DC" : "AC", bike.soc);
    } else if (!charging && was) {
        char gained[32] = "";
        if (!isnan(bike.soc) && !isnan(sessionStartSoc_)) snprintf(gained, sizeof gained, " (+%.0f %%)", bike.soc - sessionStartSoc_);
        if (isnan(bike.soc)) push(EventKind::ChargeEnded, true, "%s charging ended.", before == Session::DC ? "DC" : "AC");
        else push(EventKind::ChargeEnded, true, "%s charging ended at %.0f %%%s.", before == Session::DC ? "DC" : "AC", bike.soc, gained);
        planOverride_ = -1;   // "plan 07:00" / "plan off" apply to one session
    }
    if (wasPlugged && s.inletPresent == 0) push(EventKind::CableUnplugged, true, "Charge cable unplugged.");
}

void ChargeController::resetForNewSession() {
    assistDone_ = false;
    assistAttempts_ = 0;
    assistLastMs_ = 0;
    assistStatus_[0] = 0;
    goalDone_ = false;
    goalHolding_ = false;
    goalStatus_[0] = 0;
    planApplied_ = false;
    planHash_ = 0;
    planAttempts_ = 0;
    planLastMs_ = 0;
    planStatus_[0] = 0;
    eta_ = Eta();
    etaLastMs_ = 0;
}

int ChargeController::currentSetpoint() const {
    if (state_.session == Session::DC) return state_.dcSelectedA > 0 ? state_.dcSelectedA : state_.dcTargetA;
    if (state_.session == Session::AC) {
        if (state_.acSelectedA > 0) return state_.acSelectedA;
        if (!isnan(state_.acCommittedA)) return int(lroundf(state_.acCommittedA));
    }
    return -1;
}

int ChargeController::effectivePlanReadyBy(const Settings& s) const {
    if (planOverride_ == -2) return -1;
    if (planOverride_ >= 0) return planOverride_;
    return s.planReadyBy;
}

// MARK: - Commands

CmdResult ChargeController::send(const char* title, const Frame* frames, int count, const Settings& s,
                                 bool (*ack)(const Frame&, const void*), const void* ctx) {
    CmdResult r;
    if (!controlsAllowed(s)) {
        snprintf(r.text, sizeof r.text, "%s: charge control is off.", title);
        return r;
    }
    // Never transmit outside a charge session: in particular, never while riding.
    if (!state_.charging()) {
        snprintf(r.text, sizeof r.text, "%s: no charge session.", title);
        return r;
    }
    Frame replies[16];
    int n = 0;
    if (!bus_.transmit(frames, count, 0x121, 200, replies, 16, n)) {
        snprintf(r.text, sizeof r.text, "%s failed: the CAN bus refused the frame.", title);
        if (onTransmit) onTransmit(frames, count, title, r.text);
        return r;
    }
    r.sent = true;
    for (int i = 0; i < n; i++) ingest(replies[i], 0);
    // Take the echoed setpoints now; the session itself is left to publish().
    Session keep = state_.session;
    int present = state_.inletPresent, locked = state_.inletLocked;
    state_ = live_;
    state_.session = keep;
    state_.inletPresent = present;
    state_.inletLocked = locked;
    r.ok = ack == nullptr;
    for (int i = 0; i < n && !r.ok; i++) r.ok = ack(replies[i], ctx);
    return r;
}

namespace {
struct CurrentAck { uint8_t op, a; };
bool currentAck(const Frame& f, const void* c) {
    auto* k = static_cast<const CurrentAck*>(c);
    return f.id == 0x121 && f.len == 8 && f.d[0] == k->op && f.d[2] == k->a;
}
bool limitAck(const Frame& f, const void* c) {
    return f.id == 0x121 && f.len == 8 && f.d[0] == 0x2C && f.d[2] == *static_cast<const uint8_t*>(c);
}
bool anyLimitReply(const Frame& f, const void*) {
    return f.id == 0x121 && f.len == 8 && f.d[0] == 0x2C;
}
}  // namespace

CmdResult ChargeController::setCurrent(bool dc, int amps, const Settings& s, bool automatic) {
    CmdResult r;
    uint8_t op = dc ? 0x18 : 0x1A;
    int ceiling;
    if (dc) {
        if (state_.session != Session::DC) { snprintf(r.text, sizeof r.text, "Start a DC charge first."); return r; }
        if (dcCeiling() <= 0) { snprintf(r.text, sizeof r.text, "The bike hasn't broadcast its DC limit yet."); return r; }
        ceiling = dcCeiling();
    } else {
        if (state_.session != Session::AC) { snprintf(r.text, sizeof r.text, "Start an AC charge first."); return r; }
        ceiling = acCeiling();
    }
    if (amps < 1 || amps > ceiling || ceiling > 255) {
        snprintf(r.text, sizeof r.text, "%d A is outside 1-%d A.", amps, ceiling);
        return r;
    }
    uint8_t a = uint8_t(amps);
    Frame frames[2] = {
        Frame(0x120, {uint8_t(op | 0x80), 0xFF, a, 0, 0, 0, 0, 0}),          // commit
        Frame(0x121, {op, 0xFF, a, 1, uint8_t(ceiling), 0, 0, 0}),           // command
    };
    char title[64];
    snprintf(title, sizeof title, "%s%s current to %d A", automatic ? "Balance assist: set " : "Set ", dc ? "DC" : "AC", amps);
    CurrentAck k{op, a};
    r = send(title, frames, 2, s, currentAck, &k);
    if (r.sent) {
        if (r.ok) snprintf(r.text, sizeof r.text, "The bike acknowledged %s %d A.", dc ? "DC" : "AC", amps);
        else snprintf(r.text, sizeof r.text, "Sent %d A, but no acknowledgement came back.", amps);
    }
    if (onTransmit && r.sent) onTransmit(frames, 2, title, r.text);
    return r;
}

CmdResult ChargeController::stopCharging(const Settings& s) {
    // The same pair the dash sends on the second Mode press.
    Frame frames[2] = {
        Frame(0x120, {0x96, 0xFF, 0x01, 0, 0, 0, 0, 0}),
        Frame(0x121, {0x16, 0xFF, 0x01, 0, 0, 0, 0, 0}),
    };
    CmdResult r = send("Stop charging", frames, 2, s, nullptr, nullptr);
    if (r.sent) snprintf(r.text, sizeof r.text, "Stop sent. The charge should wind down within about 10 seconds.");
    if (onTransmit && r.sent) onTransmit(frames, 2, "Stop charging", r.text);
    return r;
}

CmdResult ChargeController::setSocLimit(int pct, const Settings& s) {
    CmdResult r;
    if (pct < 50 || pct > 100) { snprintf(r.text, sizeof r.text, "Pick a limit from 50 to 100 %%."); return r; }
    uint8_t p = uint8_t(pct);
    Frame frames[1] = {Frame(0x120, {0xAC, 0xFF, p, 0, 0, 0, 0, 0})};
    char title[48];
    snprintf(title, sizeof title, "Set charge limit to %d %%", pct);
    r = send(title, frames, 1, s, limitAck, &p);
    if (r.sent) {
        if (r.ok) snprintf(r.text, sizeof r.text, "The bike confirmed a %d %% charge limit.", pct);
        else if (state_.socLimitPct >= 0) snprintf(r.text, sizeof r.text, "The bike replied with %d %%, not %d %%.", state_.socLimitPct, pct);
        else snprintf(r.text, sizeof r.text, "Sent %d %%, but no reply came back.", pct);
    }
    if (onTransmit && r.sent) onTransmit(frames, 1, title, r.text);
    return r;
}

CmdResult ChargeController::readSocLimit(const Settings& s) {
    // Bit 7 clear = read. Setting it would WRITE b2 (0 = no limit).
    Frame frames[1] = {Frame(0x120, {0x2C, 0xFF, 0, 0, 0, 0, 0, 0})};
    CmdResult r = send("Read charge limit", frames, 1, s, anyLimitReply, nullptr);
    if (r.sent) {
        if (r.ok) snprintf(r.text, sizeof r.text, "The bike's charge limit is %d %%.", state_.socLimitPct);
        else snprintf(r.text, sizeof r.text, "No reply to the read request.");
    }
    return r;
}

CmdResult ChargeController::run(const Command& c, const Settings& s, const BikeState& bike) {
    CmdResult r;
    switch (c.kind) {
    case Command::SetAmps:
        return setCurrent(state_.session == Session::DC, c.value, s);
    case Command::Stop:
        return stopCharging(s);
    case Command::Limit:
        return setSocLimit(c.value, s);
    case Command::Plan:
        planOverride_ = c.value;
        planApplied_ = false;
        planHash_ = 0;
        planAttempts_ = 0;
        r.ok = true;
        snprintf(r.text, sizeof r.text, "Plan: %d %% by %02d:%02d%s.", s.planFinal, c.value / 60, c.value % 60,
                 state_.charging() ? "" : " (applies when you plug in)");
        return r;
    case Command::PlanOff:
        planOverride_ = -2;
        r.ok = true;
        snprintf(r.text, sizeof r.text, "Plan off for this charge.");
        return r;
    case Command::Status: {
        r.ok = true;
        char eta[32] = "";
        if (eta_.valid) { char h[20]; fmtHours(h, sizeof h, eta_.hours); snprintf(eta, sizeof eta, ", %s to %d %%", h, eta_.targetPct); }
        int sp = currentSetpoint();
        if (state_.charging())
            snprintf(r.text, sizeof r.text, "%s charging: %.0f %%, %.1f kW, set %d A%s.", state_.session == Session::DC ? "DC" : "AC",
                     bike.soc, isnan(eta_.kw) ? 0.0 : eta_.kw, sp, eta);
        else if (!isnan(bike.soc))
            snprintf(r.text, sizeof r.text, "Not charging: %.0f %%.", bike.soc);
        else
            snprintf(r.text, sizeof r.text, "Not charging.");
        return r;
    }
    default:
        snprintf(r.text, sizeof r.text, "Unknown command. Try: set 6, stop, limit 90, plan 07:00, plan off, status.");
        return r;
    }
}

// MARK: - Automation

void ChargeController::tick(uint32_t nowMs, int64_t epochUtc, int tzMin, const BikeState& bike, const Settings& s) {
    if (!state_.charging()) return;
    evaluatePlan(nowMs, epochUtc, tzMin, bike, s);
    evaluateAssist(nowMs, bike, s);
    evaluateGoal(nowMs, bike, s);
    updateEta(nowMs, bike, s);
}

void ChargeController::evaluatePlan(uint32_t nowMs, int64_t epochUtc, int tzMin, const BikeState& bike, const Settings& s) {
    int readyBy = effectivePlanReadyBy(s);
    if (readyBy < 0 || !controlsAllowed(s)) return;
    uint32_t hash = s.planHash() ^ uint32_t(readyBy * 2654435761u);
    if (planApplied_ && hash == planHash_) return;
    if (hash != planHash_) { planHash_ = hash; planApplied_ = false; planAttempts_ = 0; planLastMs_ = 0; }
    if (epochUtc <= 0) { snprintf(planStatus_, sizeof planStatus_, "Plan waiting for the time."); return; }
    if (isnan(bike.soc)) { snprintf(planStatus_, sizeof planStatus_, "Plan waiting for the battery level."); return; }

    bool dc = state_.session == Session::DC;
    int maxAmps = dc ? dcCeiling() : acCeiling();
    if (maxAmps <= 0) { snprintf(planStatus_, sizeof planStatus_, "Plan waiting for the DC limit."); return; }

    int64_t secs = secondsUntil(epochUtc, tzMin, readyBy);
    char ready[16];
    snprintf(ready, sizeof ready, "%02d:%02d", readyBy / 60, readyBy % 60);
    if (secs > int64_t(s.planWindowH) * 3600 && planOverride_ < 0) {
        planApplied_ = true;
        snprintf(planStatus_, sizeof planStatus_, "Plan skipped: %s is more than %d h away.", ready, s.planWindowH);
        return;
    }

    PlanInput in;
    in.dc = dc;
    in.socPct = bike.soc;
    in.slowAtPct = s.assistPct;
    in.finalPct = s.planFinal;
    in.capacityKWh = s.capacityKWh;
    if (!isnan(bike.mainsV) && bike.mainsV > 90) in.mainsVolts = bike.mainsV;
    if (!isnan(bike.packV) && bike.packV > 100) in.packVolts = bike.packV;
    in.maxAmps = maxAmps;
    in.slowAmps = dc ? s.assistDcA : s.assistAcA;
    if (in.slowAmps > maxAmps) in.slowAmps = maxAmps;
    in.balanceHours = s.planBalanceHour ? 1 : 0;
    in.availableHours = double(secs) / 3600;
    PlanResult r = plan(in);

    if (r.fastAmps > 0 && currentSetpoint() != r.fastAmps) {
        if (planAttempts_ >= 3 || (planAttempts_ > 0 && nowMs - planLastMs_ < 30000)) return;
        planAttempts_++;
        planLastMs_ = nowMs;
        CmdResult c = setCurrent(dc, r.fastAmps, s, true);
        if (!c.ok) {
            snprintf(planStatus_, sizeof planStatus_, "Plan couldn't set %d A: %.120s", r.fastAmps, c.text);
            if (planAttempts_ >= 3) {
                planApplied_ = true;
                push(EventKind::PlanFailed, true, "Plan couldn't set %d A.", r.fastAmps);
            }
            return;
        }
    }
    if (state_.socLimitPct != s.planFinal) setSocLimit(s.planFinal, s);
    planApplied_ = true;

    char finish[16], earliest[24];
    fmtClock(finish, sizeof finish, epochUtc + int64_t(r.totalHours() * 3600), tzMin);
    fmtHours(earliest, sizeof earliest, r.earliestHours);
    if (r.fastAmps > 0 && r.feasible)
        snprintf(planStatus_, sizeof planStatus_, "Plan for %s: %d A to %d %%, then %d A to %d %%; done about %s.",
                 ready, r.fastAmps, s.assistPct, in.slowAmps, s.planFinal, finish);
    else if (r.fastAmps > 0)
        snprintf(planStatus_, sizeof planStatus_, "Can't reach %d %% by %s; charging at %d A, done about %s.",
                 s.planFinal, ready, r.fastAmps, finish);
    else
        snprintf(planStatus_, sizeof planStatus_, "Past %d %%: %d A to %d %%, done about %s%s.",
                 s.assistPct, in.slowAmps, s.planFinal, finish, r.feasible ? "" : " (after the ready time)");
    push(EventKind::PlanApplied, !r.feasible, "%s", planStatus_);
}

void ChargeController::evaluateAssist(uint32_t nowMs, const BikeState& bike, const Settings& s) {
    if (!assistActive(s) || !controlsAllowed(s) || assistDone_ || isnan(bike.soc)) return;
    if (bike.soc < s.assistPct) {
        snprintf(assistStatus_, sizeof assistStatus_, "Waiting for %d %% (now %.0f %%).", s.assistPct, bike.soc);
        return;
    }
    bool dc = state_.session == Session::DC;
    int target = dc ? s.assistDcA : s.assistAcA;
    if (!dc && target > acCeiling()) target = acCeiling();
    if (dc && dcCeiling() > 0 && target > dcCeiling()) target = dcCeiling();

    // Already at or below the target (the rider or an earlier send got there): done.
    int current = currentSetpoint();
    if (current > 0 && current <= target) {
        assistDone_ = true;
        snprintf(assistStatus_, sizeof assistStatus_, "At %d %%: already at %d A.", s.assistPct, current);
        return;
    }
    // Retry an unacknowledged send at most twice, 30 s apart.
    if (assistAttempts_ >= 3 || (assistAttempts_ > 0 && nowMs - assistLastMs_ <= 30000)) return;
    assistAttempts_++;
    assistLastMs_ = nowMs;
    CmdResult r = setCurrent(dc, target, s, true);
    if (r.ok) {
        assistDone_ = true;
        snprintf(assistStatus_, sizeof assistStatus_, "At %d %%: lowered %s to %d A.", s.assistPct, dc ? "DC" : "AC", target);
        push(EventKind::AssistApplied, false, "Balance assist: at %.0f %%, lowered %s to %d A.", bike.soc, dc ? "DC" : "AC", target);
    } else if (assistAttempts_ < 3) {
        snprintf(assistStatus_, sizeof assistStatus_, "No acknowledgement for %d A yet; will retry.", target);
    } else {
        assistDone_ = true;
        snprintf(assistStatus_, sizeof assistStatus_, "Couldn't confirm %d A after 3 tries.", target);
        push(EventKind::AssistFailed, true, "Balance assist couldn't confirm %d A after 3 tries. Check the dash.", target);
    }
}

void ChargeController::evaluateGoal(uint32_t nowMs, const BikeState& bike, const Settings& s) {
    if (!s.goalEnabled || goalDone_) return;
    int goalMv = s.goalMv < 5 ? 5 : (s.goalMv > 50 ? 50 : s.goalMv);
    float spread = bike.spreadMv();
    if (isnan(bike.soc) || isnan(spread)) { snprintf(goalStatus_, sizeof goalStatus_, "Waiting for cell readings."); return; }
    if (bike.soc < s.assistPct) {
        snprintf(goalStatus_, sizeof goalStatus_, "Watching from %d %% (now %.0f %%, spread %.0f mV).", s.assistPct, bike.soc, spread);
        goalHolding_ = false;
        return;
    }
    if (spread > goalMv) {
        goalHolding_ = false;
        snprintf(goalStatus_, sizeof goalStatus_, "Spread %.0f mV, goal %d mV.", spread, goalMv);
        return;
    }
    if (!goalHolding_) { goalHolding_ = true; goalSinceMs_ = nowMs; }
    uint32_t held = nowMs - goalSinceMs_;
    if (held < 120000) {
        snprintf(goalStatus_, sizeof goalStatus_, "Spread %.0f mV: at goal, confirming (%u s).", spread, unsigned((120000 - held) / 1000));
        return;
    }
    goalDone_ = true;
    snprintf(goalStatus_, sizeof goalStatus_, "Cells balanced to %.0f mV at %.0f %%.", spread, bike.soc);
    bool stopped = false;
    if (s.stopAtGoal && controlsAllowed(s)) stopped = stopCharging(s).sent;
    push(EventKind::GoalReached, true, "%s%s", goalStatus_, stopped ? " Charging stopped." : "");
}

void ChargeController::updateEta(uint32_t nowMs, const BikeState& bike, const Settings& s) {
    float kw = bike.packKW();
    if (!isnan(kw)) {
        kw = fabsf(kw);
        if (isnan(eta_.kw) || etaLastMs_ == 0) eta_.kw = kw;
        else {
            double dt = double(nowMs - etaLastMs_) / 1000;
            double alpha = dt / (60 + dt);   // ~1 minute smoothing
            eta_.kw += alpha * (kw - eta_.kw);
        }
        etaLastMs_ = nowMs;
    }
    eta_.targetPct = state_.socLimitPct >= 50 ? state_.socLimitPct : 100;
    if (isnan(bike.soc) || isnan(eta_.kw)) { eta_.valid = false; return; }
    if (bike.soc >= eta_.targetPct) { eta_.valid = true; eta_.hours = 0; return; }
    if (eta_.kw < 0.05) { eta_.valid = false; return; }

    double hours;
    if (assistActive(s) && !assistDone_ && bike.soc < s.assistPct && s.assistPct < eta_.targetPct) {
        PlanInput in;
        in.dc = state_.session == Session::DC;
        if (!isnan(bike.mainsV) && bike.mainsV > 90) in.mainsVolts = bike.mainsV;
        if (!isnan(bike.packV) && bike.packV > 100) in.packVolts = bike.packV;
        double slowKW = packKW(in.dc ? s.assistDcA : s.assistAcA, in);
        double fastE = energyKWh(bike.soc, s.assistPct, s.capacityKWh);
        double slowE = energyKWh(s.assistPct, eta_.targetPct, s.capacityKWh);
        hours = fastE / eta_.kw + (slowKW > 0 ? slowE / slowKW : INFINITY);
    } else {
        hours = energyKWh(bike.soc, eta_.targetPct, s.capacityKWh) / eta_.kw;
    }
    if (planApplied_ && s.planBalanceHour && effectivePlanReadyBy(s) >= 0) hours += 1;
    eta_.hours = hours;
    eta_.valid = isfinite(hours);
}

// MARK: - Events

void ChargeController::push(EventKind k, bool important, const char* fmt, ...) {
    Event& e = events_[(evHead_ + evCount_) % kEvents];
    if (evCount_ == kEvents) evHead_ = (evHead_ + 1) % kEvents;   // drop the oldest
    else evCount_++;
    e.kind = k;
    e.important = important;
    va_list ap;
    va_start(ap, fmt);
    vsnprintf(e.text, sizeof e.text, fmt, ap);
    va_end(ap);
}

bool ChargeController::popEvent(Event& out) {
    if (!evCount_) return false;
    out = events_[evHead_];
    evHead_ = (evHead_ + 1) % kEvents;
    evCount_--;
    return true;
}

}  // namespace ec
