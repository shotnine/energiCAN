// Port of energiCAN's Model/ChargePlanner.swift. Pure arithmetic, no I/O.
//   stage 1  now -> slowAtPct at a current the planner picks,
//   stage 2  slowAtPct -> finalPct at the slow (balance-assist) current,
//   optional extra time at the end for the BMS to balance.
#pragma once

namespace ec {

struct PlanInput {
    bool dc = false;
    double socPct = 0;
    double slowAtPct = 80;
    double finalPct = 100;
    double capacityKWh = 21.5;   // energy from 0 to 100 %
    double mainsVolts = 230;     // AC: volts at the plug
    double packVolts = 330;      // DC current is pack-side
    double acEfficiency = 0.90;
    double dcEfficiency = 0.95;
    int slowAmps = 4;
    int maxAmps = 15;
    double balanceHours = 0;
    double availableHours = 0;
};

struct PlanResult {
    int fastAmps = -1;           // -1: already past slowAtPct
    double fastHours = 0;
    double slowHours = 0;
    double balanceHours = 0;
    double earliestHours = 0;
    bool feasible = false;
    double fastKW = 0;
    double slowKW = 0;
    double totalHours() const { return fastHours + slowHours + balanceHours; }
};

double packKW(int amps, const PlanInput& i);
double energyKWh(double from, double to, double capacity);
PlanResult plan(const PlanInput& i);

}  // namespace ec
