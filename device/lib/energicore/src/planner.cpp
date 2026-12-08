#include "planner.h"
#include <math.h>

namespace ec {

static double dmin(double a, double b) { return a < b ? a : b; }
static double dmax(double a, double b) { return a > b ? a : b; }

double packKW(int amps, const PlanInput& i) {
    double a = amps > 0 ? amps : 0;
    return i.dc ? i.packVolts * a * i.dcEfficiency / 1000 : i.mainsVolts * a * i.acEfficiency / 1000;
}

double energyKWh(double a, double b, double capacity) {
    if (!(b > a)) return 0;
    return capacity * (dmin(b, 100) - dmax(a, 0)) / 100;
}

PlanResult plan(const PlanInput& i) {
    PlanResult r;
    double slowAt = dmin(dmax(i.slowAtPct, 0), i.finalPct);
    double slowKW = packKW(i.slowAmps, i);
    double maxKW = packKW(i.maxAmps, i);

    double slowEnergy = energyKWh(dmax(i.socPct, slowAt), i.finalPct, i.capacityKWh);
    double slowHours = slowKW > 0 ? slowEnergy / slowKW : (slowEnergy > 0 ? INFINITY : 0);
    double fastEnergy = energyKWh(i.socPct, slowAt, i.capacityKWh);
    double earliest = (maxKW > 0 ? fastEnergy / maxKW : INFINITY) + slowHours + i.balanceHours;

    r.slowHours = slowHours;
    r.balanceHours = i.balanceHours;
    r.earliestHours = earliest;
    r.slowKW = slowKW;

    if (!(fastEnergy > 0)) {
        r.fastAmps = -1;
        r.feasible = slowHours + i.balanceHours <= i.availableHours;
        return r;
    }

    double timeForFast = i.availableHours - slowHours - i.balanceHours;
    int amps = i.maxAmps;
    bool feasible = false;
    if (timeForFast > 0) {
        double neededKW = fastEnergy / timeForFast;
        double perAmp = packKW(1, i);
        int needed = perAmp > 0 ? int(ceil(neededKW / perAmp)) : i.maxAmps + 1;
        feasible = needed <= i.maxAmps;
        // Never plan stage 1 below the slow current: balance assist only ever lowers it.
        int lo = needed;
        if (i.slowAmps > lo) lo = i.slowAmps;
        if (1 > lo) lo = 1;
        amps = lo < i.maxAmps ? lo : i.maxAmps;
    }
    r.fastAmps = amps;
    r.fastKW = packKW(amps, i);
    r.fastHours = fastEnergy / r.fastKW;
    r.feasible = feasible;
    return r;
}

}  // namespace ec
