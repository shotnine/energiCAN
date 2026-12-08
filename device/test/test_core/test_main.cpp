// Native tests for the tracker core: pio test -e native
#include <unity.h>
#include <vector>
#include "bike.h"
#include "charge.h"
#include "planner.h"
#include "settings.h"

using namespace ec;

// A stand-in for the bike's VCU, answering 0x120 like energiCAN's DemoBus.handle.
struct FakeVCU : Bus {
    bool ac = true, plugged = true, acks = true;
    int acAmps = 10, acCeiling = 15, dcAmps = 50, dcMax = 100, socLimit = 90;
    std::vector<Frame> sent;
    bool transmit(const Frame* frames, int count, uint32_t, int, Frame* replies, int maxReplies, int& n) override {
        n = 0;
        for (int i = 0; i < count; i++) {
            const Frame& f = frames[i];
            sent.push_back(f);
            if (f.id != 0x120 || !acks) continue;
            const uint8_t* d = f.d;
            auto reply = [&](std::initializer_list<uint8_t> b) { if (n < maxReplies) replies[n++] = Frame(0x121, b); };
            if (d[0] == 0x9A && plugged && ac) { acAmps = d[2] < acCeiling ? d[2] : acCeiling; reply({0x1A, 0xFF, uint8_t(acAmps), 1, uint8_t(acCeiling), 0, 0, 0}); }
            else if (d[0] == 0x98 && plugged && !ac) { dcAmps = d[2] < dcMax ? d[2] : dcMax; reply({0x18, 0xFF, uint8_t(dcAmps), 1, uint8_t(dcMax), 0, 0, 0}); }
            else if (d[0] == 0x96) plugged = false;
            else if (d[0] == 0xAC) { socLimit = d[2] > 100 ? 100 : d[2]; reply({0x2C, 0xFF, uint8_t(socLimit), 0, 0, 0, 0, 0}); }
            else if (d[0] == 0x2C) reply({0x2C, 0xFF, uint8_t(socLimit), 0, 0, 0, 0, 0});
        }
        return true;
    }
    int count120(uint8_t b0) const { int c = 0; for (auto& f : sent) if (f.id == 0x120 && f.d[0] == b0) c++; return c; }
};

static Frame session610(uint8_t kind, bool present = true, bool locked = true) {
    return Frame(0x610, {uint8_t((present ? 0x08 : 0) | (locked ? 0x10 : 0)), 0, 0, 0, 0xF1, 0, 0, kind});
}
static Frame battery(int soc, double volts, double ampsIn) {
    uint16_t v = uint16_t(volts * 10);
    int16_t a = int16_t(-ampsIn * 10);   // scale is -0.1
    return Frame(0x200, {20, uint8_t(soc), 0, 25, uint8_t(v >> 8), uint8_t(v), uint8_t(uint16_t(a) >> 8), uint8_t(a)});
}
static Frame cells(int minMv, int maxMv) {
    return Frame(0x203, {0x0F, 0xA0, 3, 7, uint8_t(minMv >> 8), uint8_t(minMv), uint8_t(maxMv >> 8), uint8_t(maxMv)});
}

struct Rig {
    FakeVCU vcu;
    ChargeController cc{vcu, true};
    BikeState bike;
    Settings s;
    uint32_t now = 1000;
    Rig() { s.chargeControl = true; }
    void feed(const Frame& f) { decodeBike(bike, f, now); cc.ingest(f, now); }
    void step(uint32_t ms = 1000, int64_t epoch = 0, int tz = 0) { now += ms; cc.publish(now, bike); cc.tick(now, epoch, tz, bike, s); }
    void acSession(int soc) { feed(session610(0x02)); feed(battery(soc, 330, 9)); step(); }
};

// MARK: decoding

void test_decode_battery_and_cells() {
    BikeState b;
    decodeBike(b, battery(80, 330.0, 10.0), 1);
    TEST_ASSERT_EQUAL_FLOAT(80, b.soc);
    TEST_ASSERT_FLOAT_WITHIN(0.01, 330.0, b.packV);
    TEST_ASSERT_FLOAT_WITHIN(0.01, 10.0, b.packA);
    TEST_ASSERT_EQUAL_FLOAT(25, b.battTemp);
    decodeBike(b, cells(3980, 4000), 1);
    TEST_ASSERT_FLOAT_WITHIN(0.0001, 3.980, b.cellMin);
    TEST_ASSERT_FLOAT_WITHIN(0.0001, 4.000, b.cellMax);
    TEST_ASSERT_FLOAT_WITHIN(0.01, 20, b.spreadMv());
    TEST_ASSERT_EQUAL(3, b.cellMinIndex);
}

void test_decode_energy_masks_bit15() {
    BikeState b;
    // 5000 = 0x1388 little-endian in b3-4, with bit 15 set: only the low 15 bits count.
    decodeBike(b, Frame(0x10A, {0, 0, 0, 0x88, 0x93, 0, 0, 70}), 1);
    TEST_ASSERT_FLOAT_WITHIN(0.001, 10.0, b.energyKWh);
}

void test_decode_signed_negative_current() {
    BikeState b;
    decodeBike(b, battery(50, 330, -25.0), 1);   // discharging
    TEST_ASSERT_FLOAT_WITHIN(0.01, -25.0, b.packA);
}

void test_session_ac_dc_and_stale() {
    Rig r;
    TEST_ASSERT_TRUE(r.cc.state().session == Session::Unknown);
    r.acSession(40);
    TEST_ASSERT_TRUE(r.cc.state().session == Session::AC);
    TEST_ASSERT_EQUAL(1, r.cc.state().inletPresent);
    TEST_ASSERT_EQUAL(1, r.cc.state().inletLocked);
    Event e;
    TEST_ASSERT_TRUE(r.cc.popEvent(e));
    TEST_ASSERT_TRUE(e.kind == EventKind::ChargeStarted);
    r.step(18000);
    TEST_ASSERT_TRUE(r.cc.state().session == Session::AC);
    r.step(2000);   // 21 s without 0x610
    TEST_ASSERT_TRUE(r.cc.state().session == Session::None);
    TEST_ASSERT_TRUE(r.cc.popEvent(e));
    TEST_ASSERT_TRUE(e.kind == EventKind::ChargeEnded);

    r.feed(session610(0x23));
    r.step();
    TEST_ASSERT_TRUE(r.cc.state().session == Session::DC);
}

void test_cable_unplugged_event() {
    Rig r;
    r.acSession(40);
    Event e;
    while (r.cc.popEvent(e)) {}
    r.feed(session610(0x00, false, false));
    r.step();
    bool unplugged = false;
    while (r.cc.popEvent(e)) unplugged |= e.kind == EventKind::CableUnplugged;
    TEST_ASSERT_TRUE(unplugged);
}

// MARK: commands and safety

void test_no_transmit_without_session() {
    Rig r;
    r.feed(battery(50, 330, -20));   // riding: no 0x610 charge session
    r.step();
    TEST_ASSERT_FALSE(r.cc.setCurrent(false, 6, r.s).sent);
    TEST_ASSERT_FALSE(r.cc.stopCharging(r.s).sent);
    TEST_ASSERT_FALSE(r.cc.setSocLimit(90, r.s).sent);
    TEST_ASSERT_FALSE(r.cc.run(parseCommand("set 6"), r.s, r.bike).sent);
    TEST_ASSERT_EQUAL(0, (int)r.vcu.sent.size());
}

void test_master_switches() {
    Rig r;
    r.acSession(40);
    r.s.chargeControl = false;
    TEST_ASSERT_FALSE(r.cc.setCurrent(false, 6, r.s).sent);
    FakeVCU v;
    ChargeController locked(v, false);   // built without ALLOW_CHARGE_CONTROL
    locked.ingest(session610(0x02), 0);
    locked.publish(1, r.bike);
    Settings on; on.chargeControl = true;
    TEST_ASSERT_FALSE(locked.setCurrent(false, 6, on).sent);
    TEST_ASSERT_EQUAL(0, (int)r.vcu.sent.size() + (int)v.sent.size());
}

void test_set_current_frames_and_ack() {
    Rig r;
    r.acSession(40);
    CmdResult c = r.cc.setCurrent(false, 8, r.s);
    TEST_ASSERT_TRUE(c.ok);
    TEST_ASSERT_EQUAL(2, (int)r.vcu.sent.size());
    const Frame& commit = r.vcu.sent[0];
    const Frame& cmd = r.vcu.sent[1];
    TEST_ASSERT_EQUAL_HEX32(0x120, commit.id);
    uint8_t expCommit[8] = {0x9A, 0xFF, 8, 0, 0, 0, 0, 0};
    TEST_ASSERT_EQUAL_HEX8_ARRAY(expCommit, commit.d, 8);
    uint8_t expCmd[8] = {0x1A, 0xFF, 8, 1, 15, 0, 0, 0};   // fallback ceiling 15
    TEST_ASSERT_EQUAL_HEX32(0x121, cmd.id);
    TEST_ASSERT_EQUAL_HEX8_ARRAY(expCmd, cmd.d, 8);
    TEST_ASSERT_EQUAL(8, r.cc.state().acSelectedA);
    TEST_ASSERT_EQUAL(15, r.cc.state().acCeilingA);
    TEST_ASSERT_EQUAL(8, r.cc.currentSetpoint());
}

void test_set_current_range_checks() {
    Rig r;
    r.acSession(40);
    TEST_ASSERT_FALSE(r.cc.setCurrent(false, 16, r.s).sent);
    TEST_ASSERT_FALSE(r.cc.setCurrent(false, 0, r.s).sent);
    TEST_ASSERT_FALSE(r.cc.setCurrent(true, 20, r.s).sent);   // DC while AC charging
    r.vcu.ac = false;
    r.feed(session610(0x23));
    r.step();
    TEST_ASSERT_FALSE(r.cc.setCurrent(true, 20, r.s).sent);   // DC ceiling unknown
    r.feed(Frame(0x625, {0, 0x01, 100, 0xFF, 0, 0, 0, 0}));
    r.step();
    TEST_ASSERT_TRUE(r.cc.setCurrent(true, 20, r.s).ok);
    TEST_ASSERT_FALSE(r.cc.setCurrent(true, 101, r.s).sent);
}

void test_limit_and_stop() {
    Rig r;
    r.acSession(40);
    TEST_ASSERT_FALSE(r.cc.setSocLimit(40, r.s).sent);
    TEST_ASSERT_TRUE(r.cc.setSocLimit(95, r.s).ok);
    TEST_ASSERT_EQUAL(95, r.cc.state().socLimitPct);
    TEST_ASSERT_TRUE(r.cc.stopCharging(r.s).sent);
    TEST_ASSERT_EQUAL(1, r.vcu.count120(0x96));
    TEST_ASSERT_FALSE(r.vcu.plugged);
}

// MARK: balance assist

void test_assist_lowers_at_trigger_once() {
    Rig r;
    r.s.assistEnabled = true;
    r.acSession(79);
    TEST_ASSERT_EQUAL(0, (int)r.vcu.sent.size());
    r.feed(battery(80, 330, 9));
    r.step();
    TEST_ASSERT_EQUAL(1, r.vcu.count120(0x9A));
    TEST_ASSERT_EQUAL(4, r.vcu.acAmps);
    r.feed(battery(81, 330, 1.2));
    r.step(60000);
    TEST_ASSERT_EQUAL(1, r.vcu.count120(0x9A));   // once per session
    bool applied = false;
    Event e;
    while (r.cc.popEvent(e)) applied |= e.kind == EventKind::AssistApplied;
    TEST_ASSERT_TRUE(applied);
}

void test_assist_skips_when_already_low() {
    Rig r;
    r.s.assistEnabled = true;
    r.acSession(40);
    r.cc.setCurrent(false, 3, r.s);
    r.feed(battery(85, 330, 1));
    r.step();
    TEST_ASSERT_EQUAL(1, r.vcu.count120(0x9A));
    TEST_ASSERT_EQUAL_STRING("At 80 %: already at 3 A.", r.cc.assistStatus());
}

void test_assist_retries_three_times() {
    Rig r;
    r.s.assistEnabled = true;
    r.vcu.acks = false;
    r.acSession(85);
    TEST_ASSERT_EQUAL(1, r.vcu.count120(0x9A));
    r.step(10000);
    TEST_ASSERT_EQUAL(1, r.vcu.count120(0x9A));   // waits 30 s
    for (int i = 0; i < 300; i++) { r.feed(session610(0x02)); r.step(1000); }
    TEST_ASSERT_EQUAL(3, r.vcu.count120(0x9A));
    bool failed = false;
    Event e;
    while (r.cc.popEvent(e)) failed |= e.kind == EventKind::AssistFailed;
    TEST_ASSERT_TRUE(failed);
}

// MARK: balance goal

void test_goal_holds_two_minutes_then_stops() {
    Rig r;
    r.s.goalEnabled = true;
    r.s.goalMv = 20;
    r.s.stopAtGoal = true;
    r.acSession(85);
    r.feed(cells(3990, 4005));   // 15 mV
    for (int t = 0; t < 119; t++) { r.feed(session610(0x02)); r.step(1000); }
    TEST_ASSERT_EQUAL(0, r.vcu.count120(0x96));
    r.feed(session610(0x02));
    r.step(2000);
    TEST_ASSERT_EQUAL(1, r.vcu.count120(0x96));
    bool reached = false;
    Event e;
    while (r.cc.popEvent(e)) reached |= e.kind == EventKind::GoalReached;
    TEST_ASSERT_TRUE(reached);
}

void test_goal_resets_when_spread_grows() {
    Rig r;
    r.s.goalEnabled = true;
    r.acSession(85);
    r.feed(cells(3990, 4005));
    for (int t = 0; t < 100; t++) { r.feed(session610(0x02)); r.step(1000); }
    r.feed(cells(3970, 4005));   // 35 mV
    r.feed(session610(0x02)); r.step(1000);
    r.feed(cells(3990, 4005));
    for (int t = 0; t < 100; t++) { r.feed(session610(0x02)); r.step(1000); }
    Event e;
    bool reached = false;
    while (r.cc.popEvent(e)) reached |= e.kind == EventKind::GoalReached;
    TEST_ASSERT_FALSE(reached);
}

// MARK: planner

void test_planner_feasible() {
    PlanInput in;
    in.socPct = 20; in.capacityKWh = 21.5; in.slowAmps = 4; in.maxAmps = 15; in.availableHours = 10;
    PlanResult r = plan(in);
    TEST_ASSERT_EQUAL(13, r.fastAmps);
    TEST_ASSERT_TRUE(r.feasible);
    TEST_ASSERT_FLOAT_WITHIN(0.001, 0.828, r.slowKW);
    TEST_ASSERT_FLOAT_WITHIN(0.01, 5.193, r.slowHours);
    TEST_ASSERT_FLOAT_WITHIN(0.01, 9.987, r.totalHours());
    TEST_ASSERT_FLOAT_WITHIN(0.01, 9.348, r.earliestHours);
}

void test_planner_infeasible_uses_max() {
    PlanInput in;
    in.socPct = 20; in.slowAmps = 4; in.maxAmps = 15; in.availableHours = 8;
    PlanResult r = plan(in);
    TEST_ASSERT_EQUAL(15, r.fastAmps);
    TEST_ASSERT_FALSE(r.feasible);
}

void test_planner_past_slow_point() {
    PlanInput in;
    in.socPct = 90; in.slowAmps = 4; in.maxAmps = 15; in.availableHours = 8;
    PlanResult r = plan(in);
    TEST_ASSERT_EQUAL(-1, r.fastAmps);
    TEST_ASSERT_FLOAT_WITHIN(0.01, 2.597, r.slowHours);
    TEST_ASSERT_TRUE(r.feasible);
}

void test_planner_never_below_slow_amps() {
    PlanInput in;
    in.socPct = 70; in.slowAmps = 4; in.maxAmps = 15; in.availableHours = 30;
    TEST_ASSERT_EQUAL(4, plan(in).fastAmps);
}

// 2026-12-07 22:00 UTC (tz 0)
static const int64_t kEvening = 1796680800;

void test_plan_applies_on_device() {
    Rig r;
    r.s.planReadyBy = 8 * 60;   // 10 h away
    r.acSession(20);
    r.step(1000, kEvening);
    TEST_ASSERT_EQUAL(13, r.vcu.acAmps);
    TEST_ASSERT_EQUAL(100, r.vcu.socLimit);
    TEST_ASSERT_TRUE(r.cc.assistActive(r.s));
    // Later, at 80 %, assist takes over with the slow current.
    r.feed(battery(80, 330, 9)); r.feed(session610(0x02));
    r.step(1000, kEvening + 3600);
    TEST_ASSERT_EQUAL(4, r.vcu.acAmps);
}

void test_plan_skipped_for_daytime_charge() {
    Rig r;
    r.s.planReadyBy = 7 * 60;
    r.acSession(20);
    r.step(1000, kEvening - 12 * 3600);   // 10:00, 21 h before 07:00
    TEST_ASSERT_EQUAL(0, (int)r.vcu.sent.size());
    TEST_ASSERT_EQUAL_STRING("Plan skipped: 07:00 is more than 14 h away.", r.cc.planStatus());
}

void test_plan_override_command() {
    Rig r;
    CmdResult c = r.cc.run(parseCommand("plan 08:00"), r.s, r.bike);
    TEST_ASSERT_TRUE(c.ok);
    r.acSession(20);
    r.step(1000, kEvening);
    TEST_ASSERT_EQUAL(13, r.vcu.acAmps);
}

// MARK: ETA

void test_eta_constant_power() {
    Rig r;
    r.acSession(50);   // 330 V x 9 A = 2.97 kW, limit unknown -> 100 %
    r.feed(session610(0x02));
    r.step();
    TEST_ASSERT_TRUE(r.cc.eta().valid);
    TEST_ASSERT_EQUAL(100, r.cc.eta().targetPct);
    TEST_ASSERT_FLOAT_WITHIN(0.02, 10.75 / 2.97, r.cc.eta().hours);
}

void test_eta_includes_slow_stage() {
    Rig r;
    r.s.assistEnabled = true;
    r.acSession(50);
    r.feed(session610(0x02));
    r.step();
    // 6.45 kWh to 80 % at 2.97 kW, then 4.3 kWh at 0.828 kW.
    TEST_ASSERT_FLOAT_WITHIN(0.02, 6.45 / 2.97 + 4.3 / 0.828, r.cc.eta().hours);
}

// MARK: settings and commands

void test_parse_commands() {
    TEST_ASSERT_EQUAL(Command::SetAmps, parseCommand("set 6").kind);
    TEST_ASSERT_EQUAL(6, parseCommand("Set 6A").value);
    TEST_ASSERT_EQUAL(12, parseCommand(" 12a ").value);
    TEST_ASSERT_EQUAL(Command::Stop, parseCommand("STOP").kind);
    TEST_ASSERT_EQUAL(90, parseCommand("limit 90%").value);
    TEST_ASSERT_EQUAL(Command::Plan, parseCommand("plan 07:30").kind);
    TEST_ASSERT_EQUAL(450, parseCommand("plan 07:30").value);
    TEST_ASSERT_EQUAL(Command::PlanOff, parseCommand("plan off").kind);
    TEST_ASSERT_EQUAL(Command::Status, parseCommand("status").kind);
    TEST_ASSERT_EQUAL(Command::None, parseCommand("set six").kind);
    TEST_ASSERT_EQUAL(Command::None, parseCommand("set 6 now").kind);
    TEST_ASSERT_EQUAL(Command::None, parseCommand("plan 25:00").kind);
    TEST_ASSERT_EQUAL(Command::None, parseCommand("").kind);
    TEST_ASSERT_EQUAL(Command::None, parseCommand("6").kind);   // a bare number is ambiguous
    TEST_ASSERT_EQUAL(Command::None, parseCommand("limit 90 now").kind);
}

void test_parse_traccar_device() {
    const char* json = R"([{"id":1,"uniqueId":"energica","attributes":{
        "chargeControl":true,"assistEnabled":"true","assistPct":"85","assistAcA":5,
        "goalEnabled":1,"goalMv":"999","planReadyBy":"06:45","planFinal":"95",
        "capacityKWh":"18.9","parkedMin":"bogus"}}])";
    Settings s;
    TEST_ASSERT_TRUE(parseTraccarDevice(json, s));
    TEST_ASSERT_TRUE(s.chargeControl);
    TEST_ASSERT_TRUE(s.assistEnabled);
    TEST_ASSERT_EQUAL(85, s.assistPct);
    TEST_ASSERT_EQUAL(5, s.assistAcA);
    TEST_ASSERT_TRUE(s.goalEnabled);
    TEST_ASSERT_EQUAL(20, s.goalMv);          // out of range: kept
    TEST_ASSERT_EQUAL(405, s.planReadyBy);
    TEST_ASSERT_EQUAL(95, s.planFinal);
    TEST_ASSERT_FLOAT_WITHIN(0.001, 18.9, s.capacityKWh);
    TEST_ASSERT_EQUAL(360, s.parkedMin);      // malformed: kept
    TEST_ASSERT_FALSE(parseTraccarDevice("not json", s));
    TEST_ASSERT_TRUE(parseTraccarDevice(R"([{"attributes":{"planReadyBy":"off"}}])", s));
    TEST_ASSERT_EQUAL(-1, s.planReadyBy);
}

void test_seconds_until() {
    TEST_ASSERT_EQUAL(9 * 3600, (int)secondsUntil(kEvening, 0, 7 * 60));
    TEST_ASSERT_EQUAL(8 * 3600, (int)secondsUntil(kEvening, 60, 7 * 60));   // UTC+1: 23:00 local
    TEST_ASSERT_EQUAL(24 * 3600, (int)secondsUntil(kEvening, 0, 22 * 60));
}

void test_to_epoch() {
    TEST_ASSERT_EQUAL_INT64(kEvening, toEpoch(2026, 12, 7, 22, 0, 0));
    TEST_ASSERT_EQUAL_INT64(951782400, toEpoch(2000, 2, 29, 0, 0, 0));
}

void test_wanted_matches_ingest_conditions() {
    TEST_ASSERT_TRUE(ChargeController::wanted(session610(0x02)));
    TEST_ASSERT_FALSE(ChargeController::wanted(Frame(0x610, {0, 0, 0, 0, 0xF0, 0, 0, 2})));
    TEST_ASSERT_FALSE(ChargeController::wanted(Frame(0x615, {0, 1, 40, 0, 1, 0, 0, 0})));
    TEST_ASSERT_TRUE(ChargeController::wanted(Frame(0x615, {0, 1, 40, 0, 0, 0, 0, 0})));
    TEST_ASSERT_FALSE(ChargeController::wanted(Frame(0x200, {0, 0, 0, 0, 0, 0, 0, 0})));
}

int main(int, char**) {
    UNITY_BEGIN();
    RUN_TEST(test_decode_battery_and_cells);
    RUN_TEST(test_decode_energy_masks_bit15);
    RUN_TEST(test_decode_signed_negative_current);
    RUN_TEST(test_session_ac_dc_and_stale);
    RUN_TEST(test_cable_unplugged_event);
    RUN_TEST(test_no_transmit_without_session);
    RUN_TEST(test_master_switches);
    RUN_TEST(test_set_current_frames_and_ack);
    RUN_TEST(test_set_current_range_checks);
    RUN_TEST(test_limit_and_stop);
    RUN_TEST(test_assist_lowers_at_trigger_once);
    RUN_TEST(test_assist_skips_when_already_low);
    RUN_TEST(test_assist_retries_three_times);
    RUN_TEST(test_goal_holds_two_minutes_then_stops);
    RUN_TEST(test_goal_resets_when_spread_grows);
    RUN_TEST(test_planner_feasible);
    RUN_TEST(test_planner_infeasible_uses_max);
    RUN_TEST(test_planner_past_slow_point);
    RUN_TEST(test_planner_never_below_slow_amps);
    RUN_TEST(test_plan_applies_on_device);
    RUN_TEST(test_plan_skipped_for_daytime_charge);
    RUN_TEST(test_plan_override_command);
    RUN_TEST(test_eta_constant_power);
    RUN_TEST(test_eta_includes_slow_stage);
    RUN_TEST(test_parse_commands);
    RUN_TEST(test_parse_traccar_device);
    RUN_TEST(test_seconds_until);
    RUN_TEST(test_to_epoch);
    RUN_TEST(test_wanted_matches_ingest_conditions);
    return UNITY_END();
}
