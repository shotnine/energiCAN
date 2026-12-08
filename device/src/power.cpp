#include "power.h"
#include <Arduino.h>
#include <Wire.h>
#include <math.h>
#define XPOWERS_CHIP_AXP2101
#include <XPowersLib.h>
#include "board.h"

namespace power {

static XPowersPMU pmu;
static bool ok = false;
static bool chargeAllowed = true;

bool begin() {
    ok = pmu.begin(Wire, AXP2101_SLAVE_ADDRESS, BOARD_I2C_SDA, BOARD_I2C_SCL);
    if (!ok) return false;
    pmu.setVbusCurrentLimit(XPOWERS_AXP2101_VBUS_CUR_LIM_1500MA);
    pmu.setSysPowerDownVoltage(3000);
    pmu.setChargeTargetVoltage(XPOWERS_AXP2101_CHG_VOL_4V1);   // 4.1 V: kinder to a cell that lives in the sun
    pmu.setChargerConstantCurr(XPOWERS_AXP2101_CHG_CUR_500MA);
    pmu.setChargingLedMode(XPOWERS_CHG_LED_OFF);
    pmu.enableBattDetection();
    pmu.enableBattVoltageMeasure();
    pmu.enableVbusVoltageMeasure();
    pmu.enableSystemVoltageMeasure();
#if HAS_NTC
    pmu.enableTSPinMeasure();
#else
    pmu.disableTSPinMeasure();   // without an NTC the chip would refuse to charge
#endif
    pmu.disableIRQ(XPOWERS_AXP2101_ALL_IRQ);
    pmu.clearIrqStatus();
    pmu.enableIRQ(XPOWERS_AXP2101_VBUS_INSERT_IRQ);
    pinMode(BOARD_PMU_IRQ, INPUT_PULLUP);
    update();
    return true;
}

bool bikePower() { return ok && pmu.isVbusIn(); }
int cellPct() { return ok && pmu.isBatteryConnect() ? pmu.getBatteryPercent() : -1; }
float cellVolts() { return ok ? pmu.getBattVoltage() / 1000.0f : NAN; }
bool cellCharging() { return ok && pmu.isCharging(); }

float cellTempC() {
#if HAS_NTC
    if (!ok) return NAN;
    // The TS pin drives 50 uA through the NTC; the ADC reads 0.5 mV per step,
    // so ohms = raw * 0.5 mV / 50 uA = raw * 10.
    uint16_t raw = pmu.getTsTemperature();
    if (raw == 0 || raw > 0x3FFF) return NAN;
    double ohms = raw * 10.0;
    const double r0 = 10000, t0 = 298.15, beta = 3950;
    return float(1.0 / (1.0 / t0 + log(ohms / r0) / beta) - 273.15);
#else
    return NAN;
#endif
}

void update() {
    if (!ok) return;
#if HAS_NTC
    float t = cellTempC();
    // 2 degree hysteresis so it doesn't toggle at the edge.
    bool allow = chargeAllowed
        ? !isnan(t) && t >= CELL_CHARGE_MIN_C && t <= CELL_CHARGE_MAX_C
        : !isnan(t) && t >= CELL_CHARGE_MIN_C + 2 && t <= CELL_CHARGE_MAX_C - 2;
    if (allow != chargeAllowed) {
        chargeAllowed = allow;
        if (allow) pmu.enableCellbatteryCharge();
        else pmu.disableCellbatteryCharge();
    }
#endif
}

void modemRails(bool on) {
    if (!ok) return;
    if (on) {
        pmu.setDC3Voltage(3000);     // SIM7080G main supply
        pmu.enableDC3();
        pmu.setBLDO2Voltage(3300);   // GNSS antenna LNA
        pmu.enableBLDO2();
    } else {
        pmu.disableBLDO2();
        pmu.disableDC3();
    }
}

void armWake() {
    if (!ok) return;
    pmu.clearIrqStatus();
}

}  // namespace power
